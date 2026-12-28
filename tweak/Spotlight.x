#import "Common.h"

// All tracked views and style changes are confined to the main queue.
// Track the layout owners directly, even if the keyboard starts with
// Reduce Transparency on and no gradient is available yet.
static char AGStyleKey;
static NSUInteger AGEpoch = 1;
static NSHashTable<UIView *> *AGSurfaces;
static Class AGGaussianClass, AGGradientClass, AGSearchHeaderClass;
static Class AGHeaderBlurClass, AGFieldClass, AGSuggestionIconClass;

static BOOL AGEnabled(void) { return IOS18FeatOn(IOS18FeatHomeSearchLibrary); }

static BOOL AGNeedsUpdate(UIView *view, BOOL reduced) {
    NSUInteger style = (NSUInteger)view.traitCollection.userInterfaceStyle;
    NSUInteger stamp = (AGEpoch << 4) | (style << 1) | (NSUInteger)reduced;
    if ([objc_getAssociatedObject(view, &AGStyleKey) unsignedIntegerValue] == stamp) return NO;
    objc_setAssociatedObject(view, &AGStyleKey, @(stamp), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return YES;
}

@interface UIBlurEffect (AGSearchBlur)
+ (instancetype)_effectWithBlurRadius:(CGFloat)radius scale:(CGFloat)scale;
@end
@interface UIVisualEffectView (AGSearchEffects)
- (void)setBackgroundEffects:(NSArray *)effects;
@end
@protocol AGSearchColourEffects
+ (id)colorEffectSaturate:(CGFloat)value;
+ (id)colorEffectBrightness:(CGFloat)value;
+ (id)colorEffectLuminanceCurveMap:(NSArray *)points blendingAmount:(CGFloat)amount;
@end

// iPhone17,3 22F76, SpotlightUIInternal, bottomSearchFieldEnabled path.
// SPUITextField already measures 48 pt on 23G90 at default text size.
// Keep its dynamic sizing, cursor, accessories and keyboard transitions.
static void AGApplySearchEffects(UIVisualEffectView *header, BOOL reduced) {
    Class<AGSearchColourEffects> colour = (Class<AGSearchColourEffects>)NSClassFromString(@"UIColorEffect");
    if (!reduced && [header respondsToSelector:@selector(setBackgroundEffects:)] &&
        [UIBlurEffect respondsToSelector:@selector(_effectWithBlurRadius:scale:)] &&
        [(Class)colour respondsToSelector:@selector(colorEffectSaturate:)] &&
        [(Class)colour respondsToSelector:@selector(colorEffectBrightness:)] &&
        [(Class)colour respondsToSelector:@selector(colorEffectLuminanceCurveMap:blendingAmount:)]) {
        @try {
            id blur = [UIBlurEffect _effectWithBlurRadius:30.0 scale:0.1];
            id saturation = [colour colorEffectSaturate:1.6];
            id brightness = [colour colorEffectBrightness:0.15];
            id curve = [colour colorEffectLuminanceCurveMap:@[@0.3, @0.5, @1, @0.77] blendingAmount:0.5];
            if (blur && saturation && brightness && curve) {
                [header setBackgroundEffects:@[blur, saturation, brightness, curve]];
                IOS18DebugLog(@"Installed Spotlight bottom search field effects for build 22F76");
                return;
            }
        } @catch (__unused NSException *exception) {}
    }
    if (reduced) {
        header.effect = nil;
        header.contentView.backgroundColor = UIColor.darkGrayColor;
    } else {
        header.effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial];
    }
    IOS18DebugLog(@"Using the fallback Spotlight search field material");
}

static NSArray *AGGradientColors(CGFloat white) {
    return @[(id)[UIColor colorWithWhite:white alpha:0].CGColor,
             (id)[UIColor colorWithWhite:white alpha:0.4].CGColor,
             (id)[UIColor colorWithWhite:white alpha:0.39].CGColor,
             (id)[UIColor colorWithWhite:white alpha:0.27].CGColor];
}

static void AGTransition(UIView *host) {
    if (CGRectIsEmpty(host.bounds)) return;
    BOOL reduced = UIAccessibilityIsReduceTransparencyEnabled();
    if (AGNeedsUpdate(host, reduced)) [AGSurfaces addObject:host];
    if (reduced) return;

    BOOL dark = host.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    if (!AGGaussianClass) AGGaussianClass = NSClassFromString(@"SPUIKeyboardGaussianBlurView");
    if (!AGGradientClass) AGGradientClass = NSClassFromString(@"SPUIKeyboardGradientView");
    for (UIView *child in host.subviews) {
        if (AGGaussianClass && [child isKindOfClass:AGGaussianClass] && AGNeedsUpdate(child, NO)) {
            @try {
                for (id filter in child.layer.filters) {
                    if (![[filter valueForKey:@"type"] isEqual:@"gaussianBlur"]) continue;
                    [filter setValue:@27 forKey:@"inputRadius"];
                    [child.layer setValue:@0.125 forKey:@"scale"];
                    IOS18DebugLog(@"Applied Spotlight Gaussian blur (radius=27, scale=0.125)");
                }
            } @catch (__unused NSException *exception) {}
        }
        if (!AGGradientClass) continue;
        for (UIView *part in child.subviews) {
            if (![part isKindOfClass:AGGradientClass] || ![part.layer isKindOfClass:CAGradientLayer.class] ||
                !AGNeedsUpdate(part, NO)) continue;
            static NSArray *locations, *darkColors, *lightColors;
            static dispatch_once_t once;
            dispatch_once(&once, ^{
                locations = @[@0, @0.1, @0.25, @1];
                darkColors = AGGradientColors(44.0 / 255.0);
                lightColors = AGGradientColors(192.0 / 255.0);
            });
            CAGradientLayer *gradient = (CAGradientLayer *)part.layer;
            gradient.locations = locations;
            gradient.colors = dark ? darkColors : lightColors;
            if (IOS18FeatOn(IOS18FeatDebugLog)) {
                IOS18DebugLog([NSString stringWithFormat:@"Spotlight gradient %@ dark=%d",
                               NSStringFromCGRect(gradient.bounds), dark]);
            }
        }
    }
}

static void AGStyleHeader(UIVisualEffectView *header);

%group AGTransitionGroup
%hook SPUIDynamicKeyboardVisualEffectView
- (void)layoutSubviews {
    %orig;
    if (!AGEnabled()) return;
    UIView *host = (UIView *)self;
    AGTransition(host);
    // The header blur may inherit layout from UIKit. Reconcile the sibling
    // order from the keyboard transition too, including on cold launch.
    if (!AGSearchHeaderClass) AGSearchHeaderClass = NSClassFromString(@"SPUISearchHeader");
    if (!AGHeaderBlurClass) AGHeaderBlurClass = NSClassFromString(@"SPUIHeaderBlurView");
    if (!AGSearchHeaderClass || !AGHeaderBlurClass) return;
    for (UIView *sibling in host.superview.subviews) {
        if (![sibling isKindOfClass:AGSearchHeaderClass]) continue;
        for (UIView *container in sibling.subviews) {
            for (UIView *child in container.subviews) {
                if ([child isKindOfClass:AGHeaderBlurClass] &&
                    [child isKindOfClass:UIVisualEffectView.class]) {
                    AGStyleHeader((UIVisualEffectView *)child);
                    return;
                }
            }
        }
    }
}
%end
%end

static void AGKeepFieldVisible(UIVisualEffectView *header) {
    // Compatibility mode places the field in a separate sibling wrapper.
    if (!AGFieldClass) AGFieldClass = NSClassFromString(@"SPUITextField");
    if (!AGFieldClass) return;
    UIView *parent = header.superview;
    for (UIView *wrapper in parent.subviews) {
        // A field above the blur already has the correct stacking order.
        if (wrapper == header) return;
        for (UIView *child in wrapper.subviews) {
            if (![child isKindOfClass:AGFieldClass]) continue;
            [parent insertSubview:header belowSubview:wrapper];
            return;
        }
    }
}

// On the 393x852 vPhone the reported points/mm is ~0.984. UIKit builds
// an 11 pt dock button and subtracts 12.49 pt for its tap action region.
// Normalize the invalid metric so UIKit lays out and tracks both keys.
%group AGSpotlightMetrics
%hook UIScreen
- (CGFloat)_nativePointsPerMillimeter {
    CGFloat value = %orig;
    UIScreen *screen = (UIScreen *)self;
    if (value < 2 && AGEnabled() && screen.nativeScale == 3 &&
        CGSizeEqualToSize(screen.nativeBounds.size, CGSizeMake(1179,2556))) {
        return 460.0 / (3.0 * 25.4);
    }
    return value;
}
%end
%end
%group AGSpotlightSuggestions
%hook SearchUIMultiResultAppCollectionCell
- (void)layoutSubviews {
    %orig;
    UICollectionViewCell *cell = (UICollectionViewCell *)self;
    UIView *content = cell.contentView;
    // 23G90 compatibility cells start 16 pt into a 94 pt row. The 64 pt
    // image and its label occupy 87 pt. Center the artwork in that row
    // without changing collection layout attributes or cell hit targets.
    if (!AGEnabled() || fabs(content.bounds.size.width - 64) > 1 ||
        fabs(content.bounds.size.height - 78) > 1) return;
    if (!AGSuggestionIconClass) AGSuggestionIconClass = NSClassFromString(@"SearchUIHomeScreenAppIconView");
    if (!AGSuggestionIconClass) return;
    for (UIView *icon in content.subviews) {
        if (![icon isKindOfClass:AGSuggestionIconClass]) continue;
        CATransform3D fit = CATransform3DMakeScale(60.0/64.0,60.0/64.0,1);
        fit.m42 = -12;
        if (!CATransform3DEqualToTransform(icon.layer.sublayerTransform,fit))
            icon.layer.sublayerTransform = fit;
    }
}
%end
%end
static void AGStyleHeader(UIVisualEffectView *header) {
    if (!IOS18FeatOn(IOS18FeatHomeSearchLibrary) || CGRectIsEmpty(header.bounds)) return;
    UIView *content = header.contentView;
    if (!content) return;
    BOOL reduced = UIAccessibilityIsReduceTransparencyEnabled();
    if (AGNeedsUpdate(header, reduced) || IOS18ClassifyGlassEffect(header.effect)) {
        [AGSurfaces addObject:header];
        AGApplySearchEffects(header, reduced);
    }
    IOS18SetContinuousCornerRadius(header, 16.0);
    IOS18SetContinuousCornerRadius(content, 16.0);
    if (content.layer.borderWidth) content.layer.borderWidth = 0;
    if (!header.clipsToBounds) header.clipsToBounds = YES;
    if (!reduced) {
        BOOL dark = header.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
        static UIColor *lightTint, *darkTint;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            lightTint = [UIColor colorWithWhite:0.0 alpha:0.04];
            darkTint = [UIColor colorWithWhite:1.0 alpha:0.10];
        });
        UIColor *tint = dark ? darkTint : lightTint;
        if (![content.backgroundColor isEqual:tint]) content.backgroundColor = tint;
    }
    AGKeepFieldVisible(header);
}

%group AGSpotlightSearch
%hook SPUIHeaderBlurView
- (void)layoutSubviews {
    %orig;
    AGStyleHeader((UIVisualEffectView *)self);
}
%end
%end

void IOS18InitSpotlightSearch(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (IOS18FeatOn(IOS18FeatDebugLog)) IOS18DebugLog([NSString stringWithFormat:@"Spotlight compatibility=%d",
             [[[NSBundle mainBundle] objectForInfoDictionaryKey:@"UIDesignRequiresCompatibility"] boolValue]]);
#if DEBUG
        // Keep the compatibility-only experiment available to developers
        // without disabling normal Spotlight styling in release packages.
        if (IOS18PrefsFlagFileExists("spotlightcompat")) {
            IOS18DebugLog(@"Skipping custom Spotlight surfaces for the compatibility-only test");
            return;
        }
#endif
        AGSurfaces = [NSHashTable weakObjectsHashTable];
        Class transition = NSClassFromString(@"SPUIDynamicKeyboardVisualEffectView");
        if ([transition isSubclassOfClass:UIView.class]) {
            %init(AGTransitionGroup, SPUIDynamicKeyboardVisualEffectView=transition);
        }
        for (NSString *name in @[UIKeyboardWillChangeFrameNotification, UIKeyboardDidChangeFrameNotification,
                                 UIAccessibilityReduceTransparencyStatusDidChangeNotification]) {
            [[NSNotificationCenter defaultCenter] addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(__unused NSNotification *note) {
                    if (!AGEnabled()) return;
                    ++AGEpoch;
                    for (UIView *surface in AGSurfaces.allObjects) {
                        if (surface.window) [surface setNeedsLayout];
                    }
                }];
        }

        Class suggestion = NSClassFromString(@"SearchUIMultiResultAppCollectionCell");
        if ([suggestion isSubclassOfClass:UICollectionViewCell.class]) {
            %init(AGSpotlightSuggestions, SearchUIMultiResultAppCollectionCell=suggestion);
        }
        if ([UIScreen instancesRespondToSelector:NSSelectorFromString(@"_nativePointsPerMillimeter")]) {
            %init(AGSpotlightMetrics);
        }
        AGHeaderBlurClass = NSClassFromString(@"SPUIHeaderBlurView");
        if ([AGHeaderBlurClass isSubclassOfClass:UIVisualEffectView.class]) {
            %init(AGSpotlightSearch, SPUIHeaderBlurView=AGHeaderBlurClass);
        }
    });
}
