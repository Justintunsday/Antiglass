#import "Common.h"

// Spotlight.x — Spotlight search header, keyboard transition, metrics, and suggestion layout.
// All tracked views and style changes are confined to the main queue.
// Note: The vPhone dictionary-lookup crash was also reproduced before search-field modifications
// and remains unconfirmed pending a device/VM crash log. Never disable system search, dictionary
// lookup, or input methods to mask upstream failures.

static char AGStyleKey;
static char AGFieldOrderPendingKey;
static char AGSuggestionTransformAppliedKey;
static NSUInteger AGEpoch = 1;
static NSHashTable<UIView *> *AGSurfaces;
static Class AGGaussianClass, AGGradientClass, AGSearchHeaderClass;
static Class AGHeaderBlurClass, AGFieldClass, AGSuggestionIconClass;
static _Thread_local int tAGInSpotlightLayout = 0;

static BOOL AGEnabled(void) { return IOS18FeatOn(IOS18FeatHomeSearchLibrary); }

static BOOL AGNeedsUpdate(UIView *view, BOOL reduced) {
    if (!view) return NO;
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
// Keep dynamic sizing, cursor, accessories, input methods, and keyboard transitions intact.
static void AGApplySearchEffects(UIVisualEffectView *header, BOOL reduced) {
    if (!header) return;
    Class<AGSearchColourEffects> colour = (Class<AGSearchColourEffects>)NSClassFromString(@"UIColorEffect");
    if (!reduced &&
        [header respondsToSelector:@selector(setBackgroundEffects:)] &&
        [UIBlurEffect respondsToSelector:@selector(_effectWithBlurRadius:scale:)] &&
        colour &&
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
                AGLogInfo("Spotlight", @"Installed bottom search field effects.");
                return;
            }
        } @catch (__unused NSException *exception) {
            AGLogWarn("Spotlight", @"Private search field effects threw an exception; falling back to UIBlurEffect.");
        }
    }
    if (reduced) {
        header.effect = nil;
        header.contentView.backgroundColor = UIColor.darkGrayColor;
    } else {
        header.effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial];
    }
    AGLogInfo("Spotlight", @"Applied fallback search field material (reduceTransparency=%d).", (int)reduced);
}

static NSArray *AGGradientColors(CGFloat white) {
    return @[(id)[UIColor colorWithWhite:white alpha:0].CGColor,
             (id)[UIColor colorWithWhite:white alpha:0.4].CGColor,
             (id)[UIColor colorWithWhite:white alpha:0.39].CGColor,
             (id)[UIColor colorWithWhite:white alpha:0.27].CGColor];
}

static void AGTransition(UIView *host) {
    if (!host || !host.window || CGRectIsEmpty(host.bounds)) return;
    BOOL reduced = UIAccessibilityIsReduceTransparencyEnabled();
    if (AGNeedsUpdate(host, reduced)) [AGSurfaces addObject:host];
    if (reduced) return;

    BOOL dark = host.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    if (!AGGaussianClass) AGGaussianClass = NSClassFromString(@"SPUIKeyboardGaussianBlurView");
    if (!AGGradientClass) AGGradientClass = NSClassFromString(@"SPUIKeyboardGradientView");
    NSArray<UIView *> *children = [host.subviews copy];
    for (UIView *child in children) {
        if (AGGaussianClass && [child isKindOfClass:AGGaussianClass] && AGNeedsUpdate(child, NO)) {
            @try {
                NSArray *filters = [child.layer.filters copy];
                for (id filter in filters) {
                    if (!filter) continue;
                    id type = [filter valueForKey:@"type"];
                    if (![type isEqual:@"gaussianBlur"]) continue;
                    [filter setValue:@27 forKey:@"inputRadius"];
                    [child.layer setValue:@0.125 forKey:@"scale"];
                    AGLogInfo("Spotlight", @"Applied keyboard Gaussian blur (radius=27, scale=0.125).");
                }
            } @catch (__unused NSException *exception) {
                AGLogWarn("Spotlight", @"Skipped keyboard Gaussian blur filter update due to runtime exception.");
            }
        }
        if (!AGGradientClass) continue;
        NSArray<UIView *> *parts = [child.subviews copy];
        for (UIView *part in parts) {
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
            AGLogInfo("Spotlight", @"Updated keyboard gradient dark=%d.", (int)dark);
        }
    }
}

static void AGKeepFieldVisibleNow(UIVisualEffectView *header) {
    if (!header || !header.window || !AGEnabled()) return;
    if (!AGFieldClass) AGFieldClass = NSClassFromString(@"SPUITextField");
    if (!AGFieldClass) return;
    UIView *parent = header.superview;
    if (!parent) return;
    NSArray<UIView *> *siblings = [parent.subviews copy];
    for (UIView *wrapper in siblings) {
        // A field above the blur already has the correct stacking order.
        if (wrapper == header) return;
        for (UIView *child in wrapper.subviews) {
            if (![child isKindOfClass:AGFieldClass]) continue;
            if (header.superview == parent && wrapper.superview == parent) {
                [parent insertSubview:header belowSubview:wrapper];
            }
            return;
        }
    }
}

// Coalesce sibling z-order repair to the next main-queue turn so we never mutate
// a parent's subview array synchronously during a sibling's layoutSubviews pass.
static void AGScheduleKeepFieldVisible(UIVisualEffectView *header) {
    if (!header || !header.window) return;
    if (objc_getAssociatedObject(header, &AGFieldOrderPendingKey)) return;
    objc_setAssociatedObject(header, &AGFieldOrderPendingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIVisualEffectView *weakHeader = header;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIVisualEffectView *strongHeader = weakHeader;
        if (!strongHeader) return;
        objc_setAssociatedObject(strongHeader, &AGFieldOrderPendingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        AGKeepFieldVisibleNow(strongHeader);
    });
}

static void AGStyleHeader(UIVisualEffectView *header);

%group AGTransitionGroup
%hook SPUIDynamicKeyboardVisualEffectView
- (void)layoutSubviews {
    %orig;
    if (!AGEnabled() || tAGInSpotlightLayout > 0) return;
    tAGInSpotlightLayout++;
    UIView *host = (UIView *)self;
    AGTransition(host);
    // Reconcile sibling search header blur on cold launch without synchronous hierarchy mutation.
    if (!AGSearchHeaderClass) AGSearchHeaderClass = NSClassFromString(@"SPUISearchHeader");
    if (!AGHeaderBlurClass) AGHeaderBlurClass = NSClassFromString(@"SPUIHeaderBlurView");
    if (AGSearchHeaderClass && AGHeaderBlurClass && host.superview) {
        NSArray<UIView *> *siblings = [host.superview.subviews copy];
        BOOL found = NO;
        for (UIView *sibling in siblings) {
            if (![sibling isKindOfClass:AGSearchHeaderClass]) continue;
            for (UIView *container in [sibling.subviews copy]) {
                for (UIView *child in [container.subviews copy]) {
                    if ([child isKindOfClass:AGHeaderBlurClass] &&
                        [child isKindOfClass:UIVisualEffectView.class]) {
                        AGStyleHeader((UIVisualEffectView *)child);
                        found = YES;
                        break;
                    }
                }
                if (found) break;
            }
            if (found) break;
        }
    }
    tAGInSpotlightLayout--;
}
%end
%end

// On virtual display profiles reporting invalid points/mm (< 2.0), UIKit shrinks keyboard
// dock touch regions. Normalize generically across phone display scales instead of hardcoding 1179x2556.
%group AGSpotlightMetrics
%hook UIScreen
- (CGFloat)_nativePointsPerMillimeter {
    CGFloat value = %orig;
    if (!AGEnabled() || value >= 2.0) return value;
    UIScreen *screen = (UIScreen *)self;
    BOOL isPhone = (screen.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomPhone);
    if (!isPhone) return value;
    if (IOS18FeatOn(IOS18FeatAutoAdaptation)) {
        return (CGFloat)AGComputeNativePointsPerMillimeterFallback(value, screen.nativeScale, true);
    }
    if (screen.nativeScale == 3.0 &&
        CGSizeEqualToSize(screen.nativeBounds.size, CGSizeMake(1179.0, 2556.0))) {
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
    if (!content) return;
    if (!AGSuggestionIconClass) AGSuggestionIconClass = NSClassFromString(@"SearchUIHomeScreenAppIconView");
    if (!AGSuggestionIconClass) return;

    BOOL active = AGEnabled() &&
                  fabs(content.bounds.size.width - 64.0) <= 1.0 &&
                  fabs(content.bounds.size.height - 78.0) <= 1.0;

    for (UIView *icon in content.subviews) {
        if (![icon isKindOfClass:AGSuggestionIconClass]) continue;
        if (active) {
            CATransform3D fit = CATransform3DMakeScale(60.0 / 64.0, 60.0 / 64.0, 1.0);
            fit.m42 = -12.0;
            if (!CATransform3DEqualToTransform(icon.layer.sublayerTransform, fit)) {
                icon.layer.sublayerTransform = fit;
            }
            if (!objc_getAssociatedObject(icon, &AGSuggestionTransformAppliedKey)) {
                objc_setAssociatedObject(icon, &AGSuggestionTransformAppliedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        } else if (objc_getAssociatedObject(icon, &AGSuggestionTransformAppliedKey)) {
            // Cleanly restore native sublayerTransform if feature was disabled at runtime or size changed.
            icon.layer.sublayerTransform = CATransform3DIdentity;
            objc_setAssociatedObject(icon, &AGSuggestionTransformAppliedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
}
%end
%end

static void AGStyleHeader(UIVisualEffectView *header) {
    if (!header || !AGEnabled() || CGRectIsEmpty(header.bounds)) return;
    UIView *content = header.contentView;
    if (!content) return;
    BOOL reduced = UIAccessibilityIsReduceTransparencyEnabled();
    if (AGNeedsUpdate(header, reduced) || IOS18ClassifyGlassEffect(header.effect)) {
        [AGSurfaces addObject:header];
        AGApplySearchEffects(header, reduced);
    }
    IOS18SetContinuousCornerRadius(header, (CGFloat)kAGDesignSearchFieldCorner);
    IOS18SetContinuousCornerRadius(content, (CGFloat)kAGDesignSearchFieldCorner);
    if (content.layer.borderWidth != 0.0) content.layer.borderWidth = 0.0;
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
    AGScheduleKeepFieldVisible(header);
}

%group AGSpotlightSearch
%hook SPUIHeaderBlurView
- (void)layoutSubviews {
    %orig;
    if (tAGInSpotlightLayout > 0) return;
    tAGInSpotlightLayout++;
    AGStyleHeader((UIVisualEffectView *)self);
    tAGInSpotlightLayout--;
}
%end
%end

void IOS18InitSpotlightSearch(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            AGLogInfo("Spotlight", @"Initializing Spotlight hooks (compatKey=%d).",
                      [[[NSBundle mainBundle] objectForInfoDictionaryKey:@"UIDesignRequiresCompatibility"] boolValue]);
#if DEBUG
            // Keep the compatibility-only experiment available to developers
            // without disabling normal Spotlight styling in release packages.
            if (IOS18PrefsFlagFileExists("spotlightcompat")) {
                AGLogInfo("Spotlight", @"Skipping custom Spotlight surfaces for compatibility-only test.");
                AGFeatureRegistrySetStatus(AGModSpotlight, AGModStatusDegraded, "compatibility-only debug flag");
                return;
            }
#endif
            AGSurfaces = [NSHashTable weakObjectsHashTable];
            int installedCount = 0;

            Class transition = NSClassFromString(@"SPUIDynamicKeyboardVisualEffectView");
            if ([transition isSubclassOfClass:UIView.class]) {
                %init(AGTransitionGroup, SPUIDynamicKeyboardVisualEffectView=transition);
                installedCount++;
            } else {
                AGLogWarn("Spotlight", @"Required class SPUIDynamicKeyboardVisualEffectView unavailable.");
            }

            for (NSString *name in @[UIKeyboardWillChangeFrameNotification,
                                     UIKeyboardDidChangeFrameNotification,
                                     UIAccessibilityReduceTransparencyStatusDidChangeNotification]) {
                [[NSNotificationCenter defaultCenter] addObserverForName:name
                                                                  object:nil
                                                                   queue:NSOperationQueue.mainQueue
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
                installedCount++;
            } else {
                AGLogWarn("Spotlight", @"Optional class SearchUIMultiResultAppCollectionCell unavailable.");
            }

            if ([UIScreen instancesRespondToSelector:NSSelectorFromString(@"_nativePointsPerMillimeter")]) {
                %init(AGSpotlightMetrics);
                installedCount++;
            }

            AGHeaderBlurClass = NSClassFromString(@"SPUIHeaderBlurView");
            if ([AGHeaderBlurClass isSubclassOfClass:UIVisualEffectView.class]) {
                %init(AGSpotlightSearch, SPUIHeaderBlurView=AGHeaderBlurClass);
                installedCount++;
            } else {
                AGLogWarn("Spotlight", @"Required class SPUIHeaderBlurView unavailable.");
            }

            if (installedCount == 0) {
                AGFeatureRegistrySetStatus(AGModSpotlight, AGModStatusIncompatible, "Spotlight classes unavailable");
            } else if (installedCount < 3) {
                AGFeatureRegistrySetStatus(AGModSpotlight, AGModStatusDegraded, "Partial Spotlight hooks installed");
            } else {
                AGFeatureRegistrySetStatus(AGModSpotlight, AGModStatusActive, NULL);
            }
        });
    });
}
