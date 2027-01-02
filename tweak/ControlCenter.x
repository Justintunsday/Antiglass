//
// ControlCenter.x — Control Center iOS 18.5 (22F76) Material & Geometry Restoration
// Cached runtime class/ivar lookups and guarded CALayer commits.
//

#import "Common.h"
#import <dlfcn.h>
#import <float.h>
#import <string.h>
#import <substrate.h>

@interface CCUIControlCenterMaterialView : UIView
+ (UIView *)_moduleBackgroundMaterialView;
+ (long long)_controlCenterBackgroundRecipe;
+ (UIView *)_darkMaterialView;
+ (UIView *)_lightFillView;
+ (UIView *)_tertiaryView;
+ (UIView *)_tertiaryMaterialView;
@end

@interface CCUIContentModuleContentContainerView : UIView
- (BOOL)moduleProvidesOwnPlatter;
@end

@interface CCUIOverlayBackgroundView : UIView
- (MTMaterialView *)materialView;
@end

@interface CCUIContinuousSliderView : UIControl
- (CGFloat)continuousSliderCornerRadius;
- (void)applyContinuousSliderCornerRadius:(CGFloat)radius;
- (UIView *)elasticContentView;
- (void)applyInoperativeAppearance:(BOOL)value;
@end

@interface UIView (IOS18CCGlass)
- (BOOL)ccui_hasGlass;
- (void)ccui_removeGlass;
@end

static NSString *const IOS18CCSessionClassName = @"MediaControls.MediaControlsModuleSessionView";
static Class sCCSessionCls = Nil;
static char ccMaterialKey;
static char ccFooterKey;

static inline Class IOS18CCMTMaterialClass(void) {
    static Class sCls = Nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ sCls = NSClassFromString(@"MTMaterialView"); });
    return sCls;
}

static inline Class IOS18CCMaterialFactoryClass(void) {
    static Class sCls = Nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ sCls = NSClassFromString(@"CCUIControlCenterMaterialView"); });
    return sCls;
}

static void IOS18RemoveCCGlass(UIView *v) {
    if ([v respondsToSelector:@selector(ccui_hasGlass)] && [v ccui_hasGlass] &&
        [v respondsToSelector:@selector(ccui_removeGlass)]) {
        [v ccui_removeGlass];
    }
}

static UIView *IOS18NewCCMaterial(void) {
    Class factory = IOS18CCMaterialFactoryClass();
    if (![factory respondsToSelector:@selector(_moduleBackgroundMaterialView)]) return nil;
    return [factory _moduleBackgroundMaterialView];
}

static void IOS18DetachCCMaterial(UIView *host, UIView *material) {
    [material removeFromSuperview];
    objc_setAssociatedObject(host, &ccMaterialKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static BOOL IOS18ModuleMaterial(UIView *host, BOOL enabled) {
    if (![host isKindOfClass:[UIView class]]) return NO;
    UIView *material = objc_getAssociatedObject(host, &ccMaterialKey);
    if (!enabled) {
        if (material) IOS18DetachCCMaterial(host, material);
        return YES;
    }

    static Class sTemplateCls = Nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ sTemplateCls = NSClassFromString(@"CCUIControlTemplateView"); });
    Class mtCls = IOS18CCMTMaterialClass();

    if (sTemplateCls && [host isKindOfClass:sTemplateCls]) {
        for (UIView *child in host.subviews) {
            if (child == material || !mtCls || ![child isKindOfClass:mtCls]) continue;
            if (child.hidden || child.alpha < 0.99 || !CGRectEqualToRect(child.frame, host.bounds)) continue;
            if (![child respondsToSelector:@selector(recipe)] || [(MTMaterialView *)child recipe] != 4) continue;
            IOS18RemoveCCGlass(host);
            if (material) IOS18DetachCCMaterial(host, material);
            return YES;
        }
    }
    if (!material) {
        material = IOS18NewCCMaterial();
        if (!mtCls || ![material isKindOfClass:mtCls]) return NO;
        material.userInteractionEnabled = NO;
        material.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        material.clipsToBounds = YES;
        objc_setAssociatedObject(host, &ccMaterialKey, material, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    IOS18RemoveCCGlass(host);
    if (sCCSessionCls && object_getClass(host) == sCCSessionCls &&
        host.backgroundColor && ![host.backgroundColor isEqual:UIColor.clearColor]) {
        host.backgroundColor = UIColor.clearColor;
    }

    if (!material.clipsToBounds) material.clipsToBounds = YES;
    if (!CGRectEqualToRect(material.frame, host.bounds)) material.frame = host.bounds;
    CALayer *ml = material.layer;
    CALayer *hl = host.layer;
    if (ml.maskedCorners != hl.maskedCorners) ml.maskedCorners = hl.maskedCorners;
    if (ml.cornerCurve != hl.cornerCurve) ml.cornerCurve = hl.cornerCurve;
    if (fabs(ml.cornerRadius - hl.cornerRadius) >= 0.01) ml.cornerRadius = hl.cornerRadius;
    if (host.subviews.firstObject != material) [host insertSubview:material atIndex:0];
    return YES;
}

static void IOS18CCSession(UIView *view) {
    if (!IOS18FeatOn(IOS18FeatControlCenter) || !IOS18InCC(view)) return;
    if (IOS18ModuleMaterial(view, YES) && !view.clipsToBounds) view.clipsToBounds = YES;
}

static void (*originalSessionLayout)(UIView *, SEL);
static void IOS18SessionLayout(UIView *view, SEL cmd) {
    originalSessionLayout(view, cmd);
    IOS18CCSession(view);
}

static void (*originalSessionColor)(UIView *, SEL, UIColor *);
static void IOS18SessionColor(UIView *view, SEL cmd, UIColor *color) {
    if (IOS18FeatOn(IOS18FeatControlCenter) && color && IOS18InCC(view)) color = UIColor.clearColor;
    originalSessionColor(view, cmd, color);
}

static void IOS18InstallMediaLayout(void) {
    if (originalSessionLayout) return;
    Class session = NSClassFromString(IOS18CCSessionClassName);
    if (!session) return;
    sCCSessionCls = session;
    MSHookMessageEx(session, @selector(layoutSubviews), (IMP)IOS18SessionLayout, (IMP *)&originalSessionLayout);
    MSHookMessageEx(session, @selector(setBackgroundColor:), (IMP)IOS18SessionColor, (IMP *)&originalSessionColor);
}

static BOOL IOS18DisplaySlider(UIResponder *slider) {
    static Class sDisplayCls = Nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ sDisplayCls = NSClassFromString(@"CCUIDisplayModuleViewController"); });
    for (UIResponder *r = slider; sDisplayCls && r; r = r.nextResponder) {
        if ([r isKindOfClass:sDisplayCls]) return YES;
    }
    return NO;
}

static CGFloat (*originalCCExpandedRadius)(void);
static CGFloat IOS18SliderRadius(void) {
    CGFloat radius = originalCCExpandedRadius();
    if (!IOS18FeatOn(IOS18FeatControlCenter) ||
        UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone) return radius;
    // Expanded: 23G90 0x1d47416fc multiplies track width by .5;
    // 22F76 0x1d85a6c5c uses .35. Retain the live device metric.
    return radius * (0.35 / 0.5);
}

// 22F76 0x1d85a6858: a one-cell-wide, multi-row module uses
// .35 of the cell width. Keep smaller intermediate animation radii.
static CGFloat AGSliderTrackRadius(UIView *track, CGFloat radius) {
    CGSize b = track.bounds.size;
    if (b.width <= 0 || b.height <= b.width ||
        UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone) return radius;
    return MIN(radius, b.width * 0.35);
}
static void AGSyncSliderMaterial(UIView *track, CGFloat radius) {
    UIView *material = objc_getAssociatedObject(track, &ccMaterialKey);
    if (!material || CGRectIsEmpty(track.bounds)) return;
    if (!CGRectEqualToRect(material.frame, track.bounds)) material.frame = track.bounds;
    if (material.layer.cornerCurve != kCACornerCurveContinuous) material.layer.cornerCurve = kCACornerCurveContinuous;
    if (fabs(material.layer.cornerRadius - radius) >= 0.01) material.layer.cornerRadius = radius;
    if (!material.clipsToBounds) material.clipsToBounds = YES;
}

static void IOS18SyncCCFooter(UIView *button) {
    UIView *material = objc_getAssociatedObject(button, &ccFooterKey);
    if (!material) return;
    if (material.hidden != button.hidden) material.hidden = button.hidden;
    if (fabs(material.alpha - button.alpha) >= 0.001) material.alpha = button.alpha;
    if (!CGRectEqualToRect(material.bounds, button.bounds)) material.bounds = button.bounds;
    if (!CGPointEqualToPoint(material.center, button.center)) material.center = button.center;
    if (!CGAffineTransformEqualToTransform(material.transform, button.transform)) material.transform = button.transform;
    CGFloat r = button.bounds.size.height * 0.5;
    if (fabs(material.layer.cornerRadius - r) >= 0.01) material.layer.cornerRadius = r;
}

#if DEBUG
// The CC58 probe is opt-in and runs once, after the overlay has laid out.
// Inspect only this window and avoid logging labels or user content.
static void IOS18DescribeCCView(UIView *view, NSUInteger depth, NSMutableString *output) {
    if (!view || depth > 36 || view.hidden || view.alpha < 0.01) return;
    CGRect rect = [view convertRect:view.bounds toView:view.window];
    BOOL glass = [view respondsToSelector:@selector(ccui_hasGlass)] && [view ccui_hasGlass];
    [output appendFormat:@"%*s%@ %@ radius=%.1f glass=%d alpha=%.2f\n",
            (int)depth, "", NSStringFromClass(view.class), NSStringFromCGRect(rect),
            view.layer.cornerRadius, glass, view.alpha];
    Class materialClass = IOS18CCMTMaterialClass();
    BOOL material = materialClass && [view isKindOfClass:materialClass];
    if (material && [view respondsToSelector:@selector(recipe)] && [view respondsToSelector:@selector(recipeName)]) {
        MTMaterialView *background = (MTMaterialView *)view;
        [output appendFormat:@"  recipe=%lld %@\n", background.recipe, background.recipeName];
    }
    NSString *name = NSStringFromClass(view.class);
    if (material || [name containsString:@"MediaControlsModule"] || [name containsString:@"AccessoryButton"]) {
        for (CALayer *layer in view.layer.sublayers) {
            [output appendFormat:@"  layer=%@ delegate=%@ frame=%@ background=%@\n",
                    NSStringFromClass(layer.class), NSStringFromClass([layer.delegate class]),
                    NSStringFromCGRect(layer.frame),
                    layer.backgroundColor ? [UIColor colorWithCGColor:layer.backgroundColor] : nil];
        }
    }
    for (UIView *child in view.subviews) IOS18DescribeCCView(child, depth + 1, output);
}

static void IOS18ProbeCCWindow(UIView *overlay) {
    static BOOL requested;
    if (requested || !IOS18FeatOn(IOS18FeatDebugLog) || !overlay.window ||
        overlay.hidden || overlay.alpha < 0.01 || CGRectIsEmpty(overlay.bounds)) return;
    requested = YES;
    __weak UIView *weakOverlay = overlay;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *window = weakOverlay.window;
        if (!window || !IOS18FeatOn(IOS18FeatDebugLog)) {
            requested = NO;
            return;
        }
        NSMutableString *output = [NSMutableString stringWithString:@"Control Center geometry\n"];
        IOS18DescribeCCView(window, 0, output);
        IOS18DebugLog(output);
    });
}
#endif

%group ControlCenterClassic

%hook CCUIOverlayBackgroundView
- (void)layoutSubviews {
    %orig;
    if (!IOS18FeatOn(IOS18FeatControlCenter)) return;
#if DEBUG
    IOS18ProbeCCWindow(self);
#endif
    MTMaterialView *backdrop = [self materialView];
    if ([backdrop.recipeName isEqualToString:@"overlayBackground"]) {
        Class factory = IOS18CCMaterialFactoryClass();
        if ([factory respondsToSelector:@selector(_controlCenterBackgroundRecipe)]) {
            backdrop.recipe = [factory _controlCenterBackgroundRecipe];
        }
    }
}
%end

%hook MTRecipeMaterialSettings
- (id)initWithRecipeName:(id)name andDescription:(id)desc descendantDescriptions:(id)children bundle:(id)bundle {
    if (IOS18FeatOn(IOS18FeatControlCenter) && [name isEqual:@"modulesBackground"] && [desc isKindOfClass:[NSDictionary class]]) {
        NSDictionary *base = ((NSDictionary *)desc)[@"baseMaterial"];
        NSDictionary *filter = [base isKindOfClass:[NSDictionary class]] ? base[@"materialFiltering"] : nil;
        if ([filter isKindOfClass:[NSDictionary class]] && [filter[@"blurRadius"] isEqual:@25] &&
            [filter[@"zoom"] isKindOfClass:[NSNumber class]] && fabs([filter[@"zoom"] doubleValue] - 0.04) < 0.00001) {
            NSMutableDictionary *settings = [filter mutableCopy];
            settings[@"blurRadius"] = @30;
            settings[@"zoom"] = @0.05;
            NSMutableDictionary *material = [base mutableCopy];
            material[@"materialFiltering"] = settings;
            NSMutableDictionary *recipe = [desc mutableCopy];
            recipe[@"baseMaterial"] = material;
            return %orig(name, recipe, children, bundle);
        }
    }
    return %orig;
}
%end

%hook MTVisualStyleSet
- (id)initWithName:(id)name visualStyleSetDescription:(id)desc andDescendantDescriptions:(id)children {
    if (IOS18FeatOn(IOS18FeatControlCenter) && [name isEqual:@"moduleFill"] && [desc isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *root = [desc mutableCopy];
        NSMutableDictionary *styles = [root[@"styles"] mutableCopy];
        NSMutableDictionary *highlight = [styles[@"moduleHighlight"] mutableCopy];
        NSMutableDictionary *off = [styles[@"moduleItemOff"] mutableCopy];
        NSMutableDictionary *filter = [highlight[@"filtering"] mutableCopy];
        NSMutableDictionary *props = [filter[@"filterProperties"] mutableCopy];
        if (props && off) {
            [props removeObjectForKey:@"inputBackdropAware"];
            filter[@"filterProperties"] = props;
            highlight[@"filtering"] = filter;
            off[@"filtering"] = @[
                @{@"filterType": @"colorSaturate", @"filterProperties": @{@"inputAmount": @1.5}},
                @{@"filterType": @"colorBrightness", @"filterProperties": @{@"inputAmount": @0.12}}
            ];
            styles[@"moduleHighlight"] = highlight;
            styles[@"moduleItemOff"] = off;
            root[@"styles"] = styles;
            desc = root;
        }
    }
    return %orig(name, desc, children);
}
%end

%hook CCUIContinuousSliderView
- (void)applyContinuousSliderCornerRadius:(CGFloat)radius {
    if (IOS18FeatOn(IOS18FeatControlCenter)) radius = AGSliderTrackRadius([self elasticContentView], radius);
    %orig(radius);
    if (!IOS18FeatOn(IOS18FeatControlCenter)) return;
    UIView *track = [self elasticContentView];
    AGSyncSliderMaterial(track, radius);
}
- (void)layoutSubviews {
    %orig;
    if (!IOS18FeatOn(IOS18FeatControlCenter)) return;
    UIView *track = [self elasticContentView];
    CGSize size = track.bounds.size;
    if (!(size.width > 0 && size.height > 0)) return;
    CGFloat r = AGSliderTrackRadius(track, [self continuousSliderCornerRadius]);
    // 23G90 0x1d473be54 clamps the stored radius before applying it.
    // During collapse the track can resize after that call. Repair only
    // oversize masks, leaving smaller in-flight radii under UIKit control.
    r = MIN(r, MIN(size.width, size.height) * 0.5);
    if (r > 0 && size.height > size.width && track.layer.cornerRadius > r + 0.01 &&
        UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone) {
        [self applyContinuousSliderCornerRadius:r];
    } else {
        AGSyncSliderMaterial(track, r);
    }
}
- (void)didMoveToWindow {
    %orig;
    if (IOS18FeatOn(IOS18FeatControlCenter) && self.window && IOS18DisplaySlider(self)) {
        [self applyInoperativeAppearance:NO];
    }
}
- (void)applyInoperativeAppearance:(BOOL)inactive {
    %orig(IOS18FeatOn(IOS18FeatControlCenter) && inactive && IOS18DisplaySlider(self) ? NO : inactive);
}
%end

%hook CCUIControlCenterMaterialView
+ (long long)_controlCenterModulesRecipe {
    if (IOS18FeatOn(IOS18FeatControlCenter) && UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone) return 4;
    return %orig;
}
+ (id)secondaryMaterialView { return IOS18FeatOn(IOS18FeatControlCenter) ? [self _tertiaryView] : %orig; }
+ (id)_blankMaterialView { return IOS18FeatOn(IOS18FeatControlCenter) ? [self _darkMaterialView] : %orig; }
+ (id)controlCenterModuleBackgroundMaterial { return IOS18FeatOn(IOS18FeatControlCenter) ? [self _moduleBackgroundMaterialView] : %orig; }
+ (id)controlCenterDarkMaterial { return IOS18FeatOn(IOS18FeatControlCenter) ? [self _darkMaterialView] : %orig; }
+ (id)controlCenterLightFill { return IOS18FeatOn(IOS18FeatControlCenter) ? [self _lightFillView] : %orig; }
+ (id)controlCenterTertiaryMaterial { return IOS18FeatOn(IOS18FeatControlCenter) ? [self _tertiaryView] : %orig; }
+ (id)controlCenterTertiaryCapturingMaterial { return IOS18FeatOn(IOS18FeatControlCenter) ? [self _tertiaryMaterialView] : %orig; }
%end

%hook CCUIContentModuleContentContainerView
- (void)_configureGlass {
    if (!IOS18FeatOn(IOS18FeatControlCenter) || !IOS18ModuleMaterial(self, ![self moduleProvidesOwnPlatter])) %orig;
}
- (void)layoutSubviews {
    %orig;
    if (IOS18FeatOn(IOS18FeatControlCenter)) {
        if (!originalSessionLayout) IOS18InstallMediaLayout();
        IOS18ModuleMaterial(self, ![self moduleProvidesOwnPlatter]);
    }
}
%end

%hook CCUIContentModuleContainerViewController
- (void)_applyTreatmentToContainerView:(UIView *)platter {
    if (!IOS18FeatOn(IOS18FeatControlCenter) || !IOS18ModuleMaterial(platter, YES)) %orig;
}
%end

%hook CCUIControlTemplateView
- (void)layoutSubviews {
    %orig;
    UIView *view = (UIView *)self;
    if (IOS18FeatOn(IOS18FeatControlCenter) && objc_getAssociatedObject(view, &ccMaterialKey)) {
        IOS18ModuleMaterial(view, YES);
    }
}
%end

%hook CCUIControlHostView
- (void)layoutSubviews {
    %orig;
    UIView *host = ((UIView *)self).superview;
    if (!IOS18FeatOn(IOS18FeatControlCenter) || !host || object_getClass(host) != [UIView class]) return;
    for (UIView *v = host.superview; v; v = v.superview) {
        const char *cname = class_getName(object_getClass(v));
        if (!cname) continue;
        size_t len = strlen(cname);
        if (len < 15 || strcmp(cname + len - 15, "GalleryIconView") != 0) continue;
        if (([host respondsToSelector:@selector(ccui_hasGlass)] && [host ccui_hasGlass]) ||
            objc_getAssociatedObject(host, &ccMaterialKey)) {
            if (IOS18ModuleMaterial(host, YES) && host.backgroundColor != UIColor.clearColor) {
                host.backgroundColor = UIColor.clearColor;
            }
        }
        break;
    }
}
%end

%hook CCUIAccessoryButton
- (void)layoutSubviews {
    %orig;
    UIView *button = (UIView *)self;
    static Class sHeaderPocketCls = Nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ sHeaderPocketCls = NSClassFromString(@"CCUIHeaderPocketView"); });
    if (!IOS18FeatOn(IOS18FeatControlCenter) || !button.superview || button.bounds.size.height <= 0.0 ||
        button.bounds.size.width <= 2.0 * button.bounds.size.height ||
        (sHeaderPocketCls && [button.superview isKindOfClass:sHeaderPocketCls])) return;
    UIView *material = objc_getAssociatedObject(button, &ccFooterKey);
    if (!material) {
        material = IOS18NewCCMaterial();
        if (!material) return;
        material.userInteractionEnabled = NO;
        material.clipsToBounds = YES;
        material.layer.cornerCurve = kCACornerCurveContinuous;
        objc_setAssociatedObject(button, &ccFooterKey, material, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (material.superview != button.superview) {
        [button.superview insertSubview:material belowSubview:button];
    }
    IOS18SyncCCFooter(button);
}
- (void)willMoveToSuperview:(UIView *)parent {
    UIView *material = objc_getAssociatedObject(self, &ccFooterKey);
    if (material.superview != parent) [material removeFromSuperview];
    %orig;
}
- (void)setHidden:(BOOL)hidden { %orig; IOS18SyncCCFooter((UIView *)self); }
- (void)setAlpha:(CGFloat)alpha { %orig; IOS18SyncCCFooter((UIView *)self); }
- (void)setCenter:(CGPoint)center { %orig; IOS18SyncCCFooter((UIView *)self); }
- (void)setFrame:(CGRect)frame { %orig; IOS18SyncCCFooter((UIView *)self); }
- (void)setTransform:(CGAffineTransform)transform { %orig; IOS18SyncCCFooter((UIView *)self); }
%end

%hook CCUIRoundButton
- (void)_updateHighlightColor {
    if (IOS18FeatOn(IOS18FeatControlCenter)) {
        static ptrdiff_t sTintedOffset = -1;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            Class cls = NSClassFromString(@"CCUIRoundButton");
            Ivar flag = cls ? class_getInstanceVariable(cls, "_useTintedGlassAppearance") : NULL;
            if (flag && !strcmp(ivar_getTypeEncoding(flag), @encode(BOOL))) {
                sTintedOffset = ivar_getOffset(flag);
            }
        });
        if (sTintedOffset >= 0) {
            *(BOOL *)((uint8_t *)(__bridge void *)self + sTintedOffset) = NO;
        }
    }
    %orig;
}
- (BOOL)useTintedGlassAppearance { return IOS18FeatOn(IOS18FeatControlCenter) ? NO : %orig; }
- (void)setUseTintedGlassAppearance:(BOOL)appearance { %orig(IOS18FeatOn(IOS18FeatControlCenter) ? NO : appearance); }
%end

%hook CCUILabeledRoundButton
- (BOOL)useTintedGlassAppearance { return IOS18FeatOn(IOS18FeatControlCenter) ? NO : %orig; }
- (void)setUseTintedGlassAppearance:(BOOL)appearance { %orig(IOS18FeatOn(IOS18FeatControlCenter) ? NO : appearance); }
%end

%hook CCUILabeledRoundButtonViewController
- (BOOL)useTintedGlassAppearance { return IOS18FeatOn(IOS18FeatControlCenter) ? NO : %orig; }
- (void)setUseTintedGlassAppearance:(BOOL)appearance { %orig(IOS18FeatOn(IOS18FeatControlCenter) ? NO : appearance); }
%end

%end // ControlCenterClassic


// 23G90 ControlCenterUI type encoding {CCUILayoutRect={CCUILayoutPoint=QQ}{CCUILayoutSize=QQ}}.
typedef struct { NSUInteger column, row, width, height; } AGCCGridRect;
@protocol AGCCMotionState <NSObject>
- (BOOL)isInteractive;
- (double)clampedPresentationProgress;
- (NSInteger)type;
@end
@protocol AGCCMotionParameters <NSObject>
- (void)setTension:(double)value;
- (void)setFriction:(double)value;
- (void)setMass:(double)value;
- (void)setStiffness:(double)value;
- (void)setDamping:(double)value;
@end

// The 23G90 parameter factory no longer receives layoutRect. Capture it only
// during synchronous batch construction. Never associate state with animated
// views or retain an animator across a reversal.
static __unsafe_unretained id AGCCBatchOwner;
static NSUInteger AGCCBatchRow;

@protocol AGCCBatchAPI <NSObject>
- (UIView *)caAnimationContainerView;
- (void)addAnimation:(id)animation;
- (double)snappedPresentationProgress;
- (double)_delayForTransitionState:(id)state layoutRect:(AGCCGridRect)rect;
+ (id)animationWithParameters:(id)parameters delay:(double)delay animations:(void (^)(void))animations;
@end

// Fail closed for changed private contracts. A selector check alone does not
// protect a 32-byte struct argument or a floating-point return on arm64e.
static BOOL AGCCContract(Class cls, const char *name, char result, const char *arguments) {
    Method method = class_getInstanceMethod(cls, sel_registerName(name));
    if (!method || method_getNumberOfArguments(method) != strlen(arguments) + 2) return NO;
    char type[128] = {};
    method_getReturnType(method, type, sizeof(type));
    if (type[0] != result) return NO;
    for (unsigned i = 0; arguments[i]; ++i) {
        method_getArgumentType(method, i + 2, type, sizeof(type));
        if (arguments[i] == 'R') {
            if (strcmp(type, "{CCUILayoutRect={CCUILayoutPoint=QQ}{CCUILayoutSize=QQ}}")) return NO;
        } else if (arguments[i] == 'P') {
            if (strcmp(type, @encode(CGPoint))) return NO;
        } else if (type[0] != arguments[i]) return NO;
    }
    return YES;
}

static BOOL AGCCSupportsBatch(Class cls) {
    return cls &&
        AGCCContract(cls, "_addModuleTransformAnimationsToBatch:transitionState:previousTransitionState:moduleView:layoutRect:gestureVelocity:", 'v', "@@@@RP") &&
        AGCCContract(cls, "_moduleTranslationAnimationParametersForTransitionState:previousTransitionState:", '@', "@@") &&
        AGCCContract(cls, "_delayForTransitionState:layoutRect:", 'd', "@R") &&
        AGCCContract(cls, "_addModuleScaleAnimationsToBatch:transitionState:moduleView:layoutRect:", 'v', "@@@R") &&
        AGCCContract(object_getClass(cls), "_moduleAlphaCAAnimationParametersForTransitionState:", '@', "@");
}

// 23G90 adds anisotropic page and module stretch on top of translation.
// 22F76 0x1d7d269ec instead varies the rubber band distance by grid row.
// Capture the row when the batch is built, restore it when its block runs.
static NSInteger AGCCExecutingRow = -1;
static BOOL AGCCBatchLandscape;
typedef void (^AGCCAnimationBody)(void);
%group AGCCMotion
%hook CCUIAnimation
+ (id)animationWithParameters:(id)parameters animations:(AGCCAnimationBody)body {
    if (![NSThread isMainThread] || !AGCCBatchOwner || !body || AGCCBatchRow > 64) return %orig;
    NSInteger row = AGCCBatchLandscape ? -2 : (NSInteger)AGCCBatchRow;
    AGCCAnimationBody scoped = ^{
        if (![NSThread isMainThread]) { body(); return; }
        NSInteger saved = AGCCExecutingRow;
        AGCCExecutingRow = row;
        @try { body(); } @finally { AGCCExecutingRow = saved; }
    };
    return %orig(parameters, scoped);
}
%end
// The 26 page scroller also contributes velocity deformation independently
// of invocation. Keep page snapping and touch tracking, drop only that second
// displacement: 22F76 already accounts for row separation in the spring.
%hook CCUIFluidPagingSettings
- (double)maxVelocityModuleSpreadDistance { return IOS18FeatOn(IOS18FeatControlCenter) ? 0 : %orig; }
- (double)maxVelocityStretchScaleMagnitudeForModules { return IOS18FeatOn(IOS18FeatControlCenter) ? 0 : %orig; }
- (double)maxVelocityStretchScaleMagnitudeForPages { return IOS18FeatOn(IOS18FeatControlCenter) ? 0 : %orig; }
- (double)maxVelocityStretchScaleScalarMagnitudeForModules { return IOS18FeatOn(IOS18FeatControlCenter) ? 0 : %orig; }
- (double)maxVelocityStretchScaleScalarMagnitudeForPages { return IOS18FeatOn(IOS18FeatControlCenter) ? 0 : %orig; }
%end
%hook CCUIInvokeSettings
- (double)maxOverscrollRubberbandModuleSpreadDistance { return IOS18FeatOn(IOS18FeatControlCenter) ? 0 : %orig; }
- (double)maxVelocityStretchScaleScalarMagnitudeForModules { return IOS18FeatOn(IOS18FeatControlCenter) ? 0 : %orig; }
- (double)maxVelocityStretchScaleScalarMagnitudeForPages { return IOS18FeatOn(IOS18FeatControlCenter) ? 0 : %orig; }
- (double)maxOverscrollStretchScaleMagnitudeForModules { return IOS18FeatOn(IOS18FeatControlCenter) ? 0 : %orig; }
- (double)maxVelocityStretchScaleMagnitudeForModules { return IOS18FeatOn(IOS18FeatControlCenter) ? 0 : %orig; }
- (double)maxOverscrollStretchScaleMagnitudeForPages { return IOS18FeatOn(IOS18FeatControlCenter) ? 0 : %orig; }
- (double)maxVelocityStretchScaleMagnitudeForPages { return IOS18FeatOn(IOS18FeatControlCenter) ? 0 : %orig; }
%end
%hook CCUIOverlayStatusBarPresentationProvider
- (double)_moduleViewRubberBandingHeight {
    double native = %orig;
    if (![NSThread isMainThread] || AGCCExecutingRow == -1 || !IOS18FeatOn(IOS18FeatControlCenter) ||
        UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone) return native;
    static BOOL logged;
    if (!logged && IOS18FeatOn(IOS18FeatDebugLog)) {
        logged = YES;
        IOS18DebugLog([NSString stringWithFormat:@"CC row callback %ld native height %.2f",(long)AGCCExecutingRow,native]);
    }
    if (AGCCExecutingRow == -2) return 24.0;
    return 184.0 * (1.0 + (UIAccessibilityIsReduceMotionEnabled() ? 0.0 : 0.25 * AGCCExecutingRow));
}
- (double)_moduleViewStretchPercentageForTransitionState:(id)state {
    return IOS18FeatOn(IOS18FeatControlCenter) ? 0 : %orig;
}

- (void)_addModuleTransformAnimationsToBatch:(id)batch transitionState:(id)state previousTransitionState:(id)previous moduleView:(id)view layoutRect:(AGCCGridRect)rect gestureVelocity:(CGPoint)velocity {
    if (![NSThread isMainThread] || !IOS18FeatOn(IOS18FeatControlCenter)) {
        %orig;
        return;
    }
    id outerOwner = AGCCBatchOwner;
    NSUInteger outerRow = AGCCBatchRow;
    BOOL previousLandscape = AGCCBatchLandscape;
    UIWindow *window = [view isKindOfClass:UIView.class] ? [(UIView *)view window] : nil;
    AGCCBatchLandscape = CGRectGetWidth(window.bounds) > CGRectGetHeight(window.bounds);
    AGCCBatchOwner = self;
    AGCCBatchRow = rect.row;
    @try {
        %orig;
    } @finally {
        AGCCBatchLandscape = previousLandscape;
        AGCCBatchOwner = outerOwner;
        AGCCBatchRow = outerRow;
    }
}

- (id)_moduleTranslationAnimationParametersForTransitionState:(id)state previousTransitionState:(id)previous {
    id native = %orig;
    if (![NSThread isMainThread] || AGCCBatchOwner != self ||
        ![state respondsToSelector:@selector(isInteractive)] ||
        ![state respondsToSelector:@selector(clampedPresentationProgress)] ||
        ![native respondsToSelector:@selector(mutableCopyWithZone:)]) return native;
    id<AGCCMotionParameters> p = [native mutableCopy];
    if (![p respondsToSelector:@selector(setTension:)] || ![p respondsToSelector:@selector(setFriction:)]) return native;
    // 22F76 _baseC2... 0x1d7d246a8 + initializer 0x1d7d24748.
    // The zero comparator at 0x18acbdc88 tests fabs(progress) < DBL_EPSILON.
    id<AGCCMotionState> motion = state;
    BOOL tracking = [motion isInteractive];
    BOOL closing = [motion clampedPresentationProgress] < DBL_EPSILON;
    BOOL reduced = UIAccessibilityIsReduceMotionEnabled();
    double tension = tracking ? 1754.61 : (closing ? 436.1 : 250.0);
    double friction = tracking ? 72.05 : (closing ? 41.8 : (reduced ? 30.0 : 22.0));
    // 0x1d7d250c0. Ignore off-grid sentinel values and nonphysical tension.
    double row = reduced ? 0 : AGCCBatchRow;
    if (row * 10 >= tension) return native;
    static BOOL seen[3];
    int phase = tracking ? 0 : closing ? 2 : 1;
    if (!seen[phase] && IOS18FeatOn(IOS18FeatDebugLog)) {
        seen[phase] = YES;
        IOS18DebugLog([NSString stringWithFormat:@"CC translation phase %d tension %.2f friction %.2f",phase,tension,friction]);
    }
    [p setTension:tension - 10 * row];
    [p setFriction:friction + 3 * row];
    return p;
}

- (double)_delayForTransitionState:(id)state layoutRect:(AGCCGridRect)rect {
    double delay = %orig;
    // 0x1d7d27640. Type 2 already uses (column + row) * .016 on
    // 23G90. Preserve native suppression and adjust only the changed branch.
    if (delay <= 0 || !IOS18FeatOn(IOS18FeatControlCenter) ||
        ![state respondsToSelector:@selector(type)] || [(id<AGCCMotionState>)state type] == 2) return delay;
    if (rect.row == 0 || rect.row > 64) return delay;
    double expected = 0.025 * rect.row;
    // Match a native delay rounded to float, while preserving other schedules.
    return fabs(delay - expected) <= FLT_EPSILON * expected ? 0.016 * rect.row : delay;
}

// 23G90 0x223e4c75c is a bare RET, but the batch still enumerates
// each module. Restore 22F76 0x1d7d26bfc inside that same batch.
// CA owns scale, C2 owns translation on a separate container.
- (void)_addModuleScaleAnimationsToBatch:(id)batch transitionState:(id)state moduleView:(id)view layoutRect:(AGCCGridRect)rect {
    %orig;
    static BOOL traced;
    if (!traced && IOS18FeatOn(IOS18FeatDebugLog)) {
        traced = YES;
        IOS18DebugLog([NSString stringWithFormat:@"CC module %@ CA %d C2 %d",[view class],
            [view respondsToSelector:@selector(caAnimationContainerView)], [view respondsToSelector:@selector(c2AnimationContainerView)]]);
    }
    if (![NSThread isMainThread] || !IOS18FeatOn(IOS18FeatControlCenter) || ![view respondsToSelector:@selector(caAnimationContainerView)] ||
        ![state respondsToSelector:@selector(snappedPresentationProgress)] ||
        ![state respondsToSelector:@selector(type)] || ![batch respondsToSelector:@selector(addAnimation:)]) return;
    UIView *container = [(id<AGCCBatchAPI>)view caAnimationContainerView];
    Class<AGCCBatchAPI> factory = (Class<AGCCBatchAPI>)NSClassFromString(@"CCUIAnimation");
    if (![container isKindOfClass:UIView.class] ||
        ![factory respondsToSelector:@selector(animationWithParameters:delay:animations:)]) return;
    id<AGCCMotionParameters> p = [[NSClassFromString(@"CCUIMutableCASpringAnimationParameters") alloc] init];
    if (![p respondsToSelector:@selector(setMass:)] || ![p respondsToSelector:@selector(setStiffness:)] ||
        ![p respondsToSelector:@selector(setDamping:)]) return;
    BOOL opening = [(id<AGCCMotionState>)state type] == 1;
    [p setMass:1.0];
    [p setStiffness:opening ? 125.4399 : 195.9655];
    [p setDamping:opening ? 36.9337 : 20.5739];
    double delay = [(id<AGCCBatchAPI>)self _delayForTransitionState:state layoutRect:rect];
    double snap = [(id<AGCCBatchAPI>)state snappedPresentationProgress];
    if (!isfinite(snap) || snap < 0 || snap > 1 || !isfinite(delay) || delay < 0) return;
    CGFloat scale = UIAccessibilityIsReduceMotionEnabled() ? 1.0 : snap + (1.0 - snap) * 0.8;
    id animation = [factory animationWithParameters:p delay:delay animations:^{
        container.transform = CGAffineTransformMakeScale(scale, scale);
    }];
    if (animation) [(id<AGCCBatchAPI>)batch addAnimation:animation];
}


+ (id)_moduleAlphaCAAnimationParametersForTransitionState:(id)state {
    id native = %orig;
    if (!IOS18FeatOn(IOS18FeatControlCenter) || ![state respondsToSelector:@selector(type)] ||
        ![native respondsToSelector:@selector(mutableCopyWithZone:)]) return native;
    id<AGCCMotionParameters> p = [native mutableCopy];
    if (![p respondsToSelector:@selector(setMass:)] || ![p respondsToSelector:@selector(setStiffness:)] ||
        ![p respondsToSelector:@selector(setDamping:)]) return native;
    // 22F76 0x1d7dc90b0..c8, index = (type == 1).
    BOOL opening = [(id<AGCCMotionState>)state type] == 1;
    [p setMass:1.0];
    [p setStiffness:opening ? 341.0237 : 408.0394];
    [p setDamping:opening ? 36.9337 : 40.4];
    return p;
}
%end
%end

void IOS18InitControlCenter(void) {
    Class provider = NSClassFromString(@"CCUIOverlayStatusBarPresentationProvider");
    Class settings = NSClassFromString(@"CCUIInvokeSettings");
    Class paging = NSClassFromString(@"CCUIFluidPagingSettings");
    BOOL supported = AGCCSupportsBatch(provider) &&
        AGCCContract(paging,"maxVelocityModuleSpreadDistance",'d',"") &&
        AGCCContract(paging,"maxVelocityStretchScaleMagnitudeForModules",'d',"") &&
        AGCCContract(paging,"maxVelocityStretchScaleMagnitudeForPages",'d',"") &&
        AGCCContract(paging,"maxVelocityStretchScaleScalarMagnitudeForModules",'d',"") &&
        AGCCContract(paging,"maxVelocityStretchScaleScalarMagnitudeForPages",'d',"") &&
        AGCCContract(settings,"maxOverscrollRubberbandModuleSpreadDistance",'d',"") &&
        AGCCContract(settings,"maxVelocityStretchScaleScalarMagnitudeForModules",'d',"") &&
        AGCCContract(settings,"maxVelocityStretchScaleScalarMagnitudeForPages",'d',"") &&
        AGCCContract(provider,"_moduleViewRubberBandingHeight",'d',"") &&
        AGCCContract(provider,"_moduleViewStretchPercentageForTransitionState:",'d',"@") &&
        AGCCContract(object_getClass(NSClassFromString(@"CCUIAnimation")),"animationWithParameters:animations:",'@',"@@") &&
        AGCCContract(settings,"maxOverscrollStretchScaleMagnitudeForModules",'d',"") &&
        AGCCContract(settings,"maxVelocityStretchScaleMagnitudeForModules",'d',"") &&
        AGCCContract(settings,"maxOverscrollStretchScaleMagnitudeForPages",'d',"") &&
        AGCCContract(settings,"maxVelocityStretchScaleMagnitudeForPages",'d',"");
    IOS18DebugLog(supported ? @"CC motion ABI matched" : @"CC motion ABI unavailable");
    if (supported) {
        %init(AGCCMotion);
    }
    %init(ControlCenterClassic);
    IOS18InstallMediaLayout();
    void *expandedRadius = dlsym(RTLD_DEFAULT, "CCUISliderExpandedModuleContinuousCornerRadius");
    if (expandedRadius) {
        MSHookFunction(expandedRadius, (void *)IOS18SliderRadius, (void **)&originalCCExpandedRadius);
    }
}
