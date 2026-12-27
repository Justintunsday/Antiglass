#import "Common.h"
static char AGGradientKey;
static NSUInteger AGEpoch = 1;
static NSHashTable<UIView *> *AGSurfaces;
static BOOL AGEnabled(void) { return IOS18FeatOn(IOS18FeatHomeSearchLibrary); }
static BOOL AGNeedsUpdate(UIView *view, const void *key) {
    NSUInteger stamp = (AGEpoch << 4) | (view.traitCollection.userInterfaceStyle << 1)
        | UIAccessibilityIsReduceTransparencyEnabled();
    if ([objc_getAssociatedObject(view,key) unsignedIntegerValue] == stamp) return NO;
    [AGSurfaces addObject:view];
    objc_setAssociatedObject(view,key,@(stamp),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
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
static void AGApplySearchEffects(UIVisualEffectView *header) {
    Class<AGSearchColourEffects> colour = (Class<AGSearchColourEffects>)NSClassFromString(@"UIColorEffect");
    BOOL reduced = UIAccessibilityIsReduceTransparencyEnabled();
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
                IOS18DebugLog(@"Spotlight: 22F76 bottom field effects installed");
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
    IOS18DebugLog(@"Spotlight: fallback search material");
}

static void AGTransition(UIView *host) {
    if (!AGEnabled() || CGRectIsEmpty(host.bounds) || UIAccessibilityIsReduceTransparencyEnabled()) return;
    BOOL dark = host.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    for (UIView *child in host.subviews) {
        if ([child isKindOfClass:NSClassFromString(@"SPUIKeyboardGaussianBlurView")]) {
            if (AGNeedsUpdate(child, &AGGradientKey)) {
                @try {
                    for (id filter in child.layer.filters) {
                        if ([[filter valueForKey:@"type"] isEqual:@"gaussianBlur"]) {
                            [filter setValue:@27 forKey:@"inputRadius"];
                            [child.layer setValue:@0.125 forKey:@"scale"];
                            if (kIOS18DebugLog) IOS18DebugLog(@"Spotlight Gaussian 27 scale 0.125");
                        }
                    }
                } @catch (__unused NSException *exception) {}
            }
        }
        for (UIView *part in child.subviews) {
            if (![part isKindOfClass:NSClassFromString(@"SPUIKeyboardGradientView")] ||
                ![part.layer isKindOfClass:CAGradientLayer.class] || !AGNeedsUpdate(part,&AGGradientKey)) continue;
            CAGradientLayer *g = (CAGradientLayer *)part.layer;
            CGFloat white = (dark ? 44.0 : 192.0)/255.0;
            g.locations = @[@0,@0.1,@0.25,@1];
            g.colors = @[(id)[UIColor colorWithWhite:white alpha:0].CGColor,
                         (id)[UIColor colorWithWhite:white alpha:.4].CGColor,
                         (id)[UIColor colorWithWhite:white alpha:.39].CGColor,
                         (id)[UIColor colorWithWhite:white alpha:.27].CGColor];
            if (kIOS18DebugLog) IOS18DebugLog([NSString stringWithFormat:@"Spotlight gradient %@ dark=%d",NSStringFromCGRect(g.bounds),dark]);
        }
    }
}

%group AGTransitionGroup
%hook SPUIDynamicKeyboardVisualEffectView
- (void)layoutSubviews {
    %orig;
    AGTransition((UIView *)self);
}
%end
%end

static char AGHeaderStyleKey;
static void AGKeepFieldVisible(UIVisualEffectView *header) {
    // Compatibility mode places the field in a separate sibling wrapper.
    UIView *parent = header.superview;
    NSArray<UIView *> *siblings = parent.subviews;
    for (UIView *wrapper in siblings) {
        if (wrapper == header) continue;
        for (UIView *child in wrapper.subviews) {
            if (![child isKindOfClass:NSClassFromString(@"SPUITextField")]) continue;
            if ([siblings indexOfObjectIdenticalTo:header] > [siblings indexOfObjectIdenticalTo:wrapper])
                [parent insertSubview:header belowSubview:wrapper];
            return;
        }
    }
}

static __weak UIView *AGEmojiButton;
%group AGSpotlightInput
%hook UIWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = %orig;
    UIView *button = AGEmojiButton;
    if (!button || !AGEnabled() || button.window != (UIWindow *)self || !event) return hit;
    CGPoint p = [button convertPoint:point fromView:(UIWindow *)self];
    if (fabs(p.x - CGRectGetMidX(button.bounds)) > 23 ||
        fabs(p.y - CGRectGetMidY(button.bounds)) > 23) return hit;
    if (kIOS18DebugLog) IOS18DebugLog([NSString stringWithFormat:@"AGDock hit %@ button %@ enabled %d",
        NSStringFromClass(hit.class),NSStringFromCGRect(button.bounds),button.userInteractionEnabled]);
    if ([hit isDescendantOfView:button]) return hit;
    for (UIView *v = button; v; v = v.superview) {
        if (v.hidden || v.alpha < .01 || !v.userInteractionEnabled) return hit;
        if (hit == v && v != (UIWindow *)self)
            return [button hitTest:p withEvent:event] ?: hit;
    }
    return hit;
}
%end
%end
%group AGSpotlightDock
%hook UIKeyboardDockView
- (void)layoutSubviews {
    %orig;
    UIView *dock = (UIView *)self;
    if (!AGEnabled() || dock.hidden || CGRectGetWidth(dock.bounds) < 300) return;
    CGFloat width = CGRectGetWidth(dock.bounds);
    for (UIView *button in dock.subviews) {
        if (![button isKindOfClass:NSClassFromString(@"UIKeyboardDockItemButton")]) continue;
        CGPoint p = button.center;
        if (p.x < width/2) AGEmojiButton = button;
        if (kIOS18DebugLog && dock.window && p.x < width/2)
            IOS18DebugLog([NSString stringWithFormat:@"AGDock %@ %@ %@ %@ %@",
                NSStringFromClass(dock.window.class), NSStringFromClass(dock.superview.class),
                NSStringFromCGRect(dock.frame), NSStringFromCGRect(button.frame),
                NSStringFromClass([button isKindOfClass:UIControl.class] ? [((UIControl *)button).allTargets.anyObject class] : Nil)]);
        if (p.x < 24 || p.x > width - 24)
            button.center = CGPointMake(p.x < width/2 ? 40 : width - 40, p.y);
    }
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
    for (UIView *icon in content.subviews) {
        if (![icon isKindOfClass:NSClassFromString(@"SearchUIHomeScreenAppIconView")]) continue;
        CATransform3D fit = CATransform3DMakeScale(60.0/64.0,60.0/64.0,1);
        fit.m42 = -12;
        if (!CATransform3DEqualToTransform(icon.layer.sublayerTransform,fit))
            icon.layer.sublayerTransform = fit;
    }
}
%end
%end
%group AGSpotlightSearch
%hook SPUIHeaderBlurView
- (void)layoutSubviews {
    %orig;
    UIVisualEffectView *header = (UIVisualEffectView *)self;
    if (!IOS18FeatOn(IOS18FeatHomeSearchLibrary) || CGRectIsEmpty(header.bounds)) return;
    UIView *content = header.contentView;
    if (!content) return;
    if (AGNeedsUpdate(header, &AGHeaderStyleKey) || IOS18ClassifyGlassEffect(header.effect)) {
        AGApplySearchEffects(header);
    }
    IOS18SetContinuousCornerRadius(header, 16.0);
    IOS18SetContinuousCornerRadius(content, 16.0);
    if (content.layer.borderWidth) content.layer.borderWidth = 0;
    if (!header.clipsToBounds) header.clipsToBounds = YES;
    if (!UIAccessibilityIsReduceTransparencyEnabled()) {
        BOOL dark = header.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
        UIColor *tint = [UIColor colorWithWhite:dark ? 1.0 : 0.0 alpha:dark ? 0.10 : 0.04];
        if (![content.backgroundColor isEqual:tint]) content.backgroundColor = tint;
    }
    AGKeepFieldVisible(header);


}
%end
%end

void IOS18InitSpotlightSearch(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (kIOS18DebugLog) IOS18DebugLog([NSString stringWithFormat:@"Spotlight compatibility=%d",
             [[[NSBundle mainBundle] objectForInfoDictionaryKey:@"UIDesignRequiresCompatibility"] boolValue]]);
        AGSurfaces = [NSHashTable weakObjectsHashTable];
        Class transition = NSClassFromString(@"SPUIDynamicKeyboardVisualEffectView");
        if ([transition isSubclassOfClass:UIView.class]) {
            %init(AGTransitionGroup, SPUIDynamicKeyboardVisualEffectView=transition);
        }
        for (NSString *name in @[UIKeyboardWillChangeFrameNotification, UIKeyboardDidChangeFrameNotification,
                                 UIAccessibilityReduceTransparencyStatusDidChangeNotification]) {
            [[NSNotificationCenter defaultCenter] addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(__unused NSNotification *note) {
                    ++AGEpoch;
                    for (UIView *surface in AGSurfaces.allObjects) {
                        if (!surface.window) continue;
                        UIView *target = surface;
                        if ([surface isKindOfClass:NSClassFromString(@"SPUIKeyboardGradientView")])
                            target = surface.superview.superview;
                        else if ([surface isKindOfClass:NSClassFromString(@"SPUIKeyboardGaussianBlurView")])
                            target = surface.superview;
                        [target setNeedsLayout];
                    }
                }];
        }

        Class suggestion = NSClassFromString(@"SearchUIMultiResultAppCollectionCell");
        if ([suggestion isSubclassOfClass:UICollectionViewCell.class]) {
            %init(AGSpotlightSuggestions, SearchUIMultiResultAppCollectionCell=suggestion);
        }
        Class dock = NSClassFromString(@"UIKeyboardDockView");
        if ([dock isSubclassOfClass:UIView.class]) {
            %init(AGSpotlightInput);
            %init(AGSpotlightDock, UIKeyboardDockView=dock);
        }
        Class header = NSClassFromString(@"SPUIHeaderBlurView");
        if ([header isSubclassOfClass:UIVisualEffectView.class]) {
            %init(AGSpotlightSearch, SPUIHeaderBlurView=header);
        }
    });
}
