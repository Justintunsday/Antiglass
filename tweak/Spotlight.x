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
        if (p.x < 24 || p.x > width - 24)
            button.center = CGPointMake(p.x < width/2 ? 40 : width - 40, p.y);
    }
}
%end
%end

static void AGMeasure(UIView *v, int d, NSMutableString *log) {
    if (v.hidden || v.alpha < .01 || d > 48 || log.length > 100000) return;
    CGRect r = [v convertRect:v.bounds toView:v.window];
    if (CGRectGetMinY(r) < 220 || CGRectGetMaxY(r) > 780)
        [log appendFormat:@"%d %@ %.0f %.0f %.0f %.0f c%d m%d\n",d,NSStringFromClass(v.class),r.origin.x,r.origin.y,r.size.width,r.size.height,v.clipsToBounds,v.layer.mask != nil];
    for (UIView *sub in v.subviews) AGMeasure(sub,d+1,log);
}
static void AGSample(void) {
    static BOOL pending;
    if (!kIOS18DebugLog || pending) return;
    pending = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2*NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        pending = NO;
        NSMutableString *log = [NSMutableString stringWithString:@"AGSample\n"];
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
            if ([s isKindOfClass:UIWindowScene.class])
                for (UIWindow *win in ((UIWindowScene *)s).windows) AGMeasure(win,0,log);
        IOS18DebugLog(log);
    });
}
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
    AGSample();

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

        Class dock = NSClassFromString(@"UIKeyboardDockView");
        if ([dock isSubclassOfClass:UIView.class]) {
            %init(AGSpotlightDock, UIKeyboardDockView=dock);
        }
        Class header = NSClassFromString(@"SPUIHeaderBlurView");
        if ([header isSubclassOfClass:UIVisualEffectView.class]) {
            %init(AGSpotlightSearch, SPUIHeaderBlurView=header);
        }
    });
}
