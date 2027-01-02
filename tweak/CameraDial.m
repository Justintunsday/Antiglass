// A native CameraUI dial for the 23G90 phone viewfinder. Do not replace
// CAMChromeViewController: the live shutter and capture feedback depend on it.
#import "Common.h"
#import <QuartzCore/QuartzCore.h>
#import "CameraBarLayout.h"
#import <substrate.h>
#import <string.h>

@protocol AGCameraDial
- (instancetype)initWithLayoutStyle:(NSInteger)style;
- (void)setDataSource:(id)source;
- (void)reloadData;
- (NSInteger)selectedMode;
- (void)setSelectedMode:(NSInteger)mode animated:(BOOL)animated;
@end

@protocol AGCameraZoom
- (UIView *)_buttonPlatter;
- (BOOL)isShowingZoomDial;
@end

@protocol AGCameraChrome
- (UIView *)imageWellSourceView;
@end

@protocol AGFlipButtonFactory
+ (UIControl *)flipButtonWithLayoutStyle:(NSInteger)style;
@end

@protocol AGCameraFinder
- (CGRect)externalChromeShutterButtonFrame;
- (UIView<AGCameraZoom> *)zoomControl;
- (BOOL)isShutterButtonVisible;
- (BOOL)isControlDrawerExpanded;
- (BOOL)isFilterScrubberVisible;
- (BOOL)isSmartStylePickerVisible;
- (BOOL)isSystemOverlayVisible;
- (BOOL)isApertureSliderVisible;
- (BOOL)isIntensitySliderVisible;
- (BOOL)isNightModeSliderVisible;
- (BOOL)isExposureSliderVisible;
@end

@protocol AGCameraController
- (UIView *)_fullscreenViewfinder;
- (BOOL)isShowingStandardControls;
- (BOOL)isInCameraRollView;
- (BOOL)_isReconfiguring;
- (BOOL)_isModeDisabled;
- (BOOL)_isCapturing;
- (BOOL)isShutterButtonSpinning;
- (id<AGCameraChrome>)chromeViewController;
- (UIImage *)presentedImageWellImage;
- (BOOL)_shouldHideImageWellForGraphConfiguration:(id)graph;
- (BOOL)shouldHideFlipButton;
- (BOOL)_shouldEnableFlipButton;
- (void)handleFlipButtonReleased;
- (void)handleImageWellReleased;
- (BOOL)chromeControlPanelIsExpanded;
- (BOOL)_shouldEnableModeDial;
- (BOOL)_shouldHideModeDialForGraphConfiguration:(id)graph;
- (id)_currentGraphConfiguration;
- (NSInteger)_currentMode;
- (NSArray<NSNumber *> *)modesForModeDial:(id)dial;
- (void)_handleModeDialTouchDown:(id)dial;
- (void)_handleModeDialValueChanged:(id)dial;
@end

typedef UIViewController<AGCameraController> AGFinderController;
typedef UIView<AGCameraFinder> AGFinder;
typedef UIControl<AGCameraDial> AGDial;

static Class dialClass, finderClass, zoomClass, chromeClass;
static Class<AGFlipButtonFactory> flipClass;
static BOOL canAlignCorners;
static char dialKey, refreshPendingKey, zoomLimitKey;

static AGCameraRect AGCameraGeometry(CGRect r) {
    return (AGCameraRect){r.origin.x, r.origin.y, r.size.width, r.size.height};
}

static CGRect AGShutterFrame(AGFinder *finder) {
    AGCameraRect r = AGCameraShutterBounds(AGCameraGeometry([finder externalChromeShutterButtonFrame]),
                                          CGRectGetWidth(finder.bounds));
    return CGRectMake(r.x, r.y, r.width, r.height);
}

static BOOL AGCameraVisibleWithin(UIView *view, UIView *finder) {
    if (![view isKindOfClass:UIView.class] || !view.window || view.window != finder.window) return NO;
    for (UIView *v = view; v; v = v.superview) {
        if (v.hidden || v.alpha < 0.95) return NO;
        if (v == finder) return YES;
    }
    return NO;
}

static void AGCameraReserveModeSpace(AGFinder *finder, BOOL reserve) {
    if (!finder || [objc_getAssociatedObject(finder, &zoomLimitKey) boolValue] == reserve) return;
    objc_setAssociatedObject(finder, &zoomLimitKey, reserve ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [finder setNeedsLayout];
}

static CGRect AGCameraFrame(AGCameraRect r) {
    return CGRectMake(r.x, r.y, r.width, r.height);
}

// Also check at touch-up. Recording or a drawer can start during a tap.
static BOOL canResolveNestedFinder;

// 23G90 CameraUI 0x1a50ffd68 asks the controller for its current finder.
// During chrome reparenting the loaded root can be a container.
static AGFinder *AGMountedViewfinder(AGFinderController *vc) {
    UIView *root = vc.viewIfLoaded;
    if (!root) return nil;
    if ([root isKindOfClass:finderClass]) return (AGFinder *)root;
    if (!canResolveNestedFinder) return nil;
    UIView *finder = [vc _fullscreenViewfinder];
    if (![finder isKindOfClass:finderClass] || ![finder isDescendantOfView:root]) return nil;
    return (AGFinder *)finder;
}

static BOOL AGCameraStripContext(AGFinderController *vc, AGFinder *finder) {
    if (![finder isKindOfClass:finderClass] || !finder.window ||
        finder.window.windowScene.activationState != UISceneActivationStateForegroundActive ||
        !IOS18FeatOn(IOS18FeatAppCamera) || UIAccessibilityIsVoiceOverRunning() ||
        [vc isInCameraRollView] ||
        [vc _isCapturing] || [vc isShutterButtonSpinning] ||
        UIContentSizeCategoryIsAccessibilityCategory(finder.traitCollection.preferredContentSizeCategory) ||
        [vc chromeControlPanelIsExpanded] ||
        [finder isControlDrawerExpanded] ||
        [finder isFilterScrubberVisible] || [finder isSmartStylePickerVisible] ||
        [finder isApertureSliderVisible] || [finder isIntensitySliderVisible] ||
        [finder isNightModeSliderVisible] || [finder isExposureSliderVisible] ||
        [finder isSystemOverlayVisible] || vc.presentedViewController) return NO;
    UIView<AGCameraZoom> *zoom = [finder zoomControl];
    if (zoom && (![zoom isKindOfClass:zoomClass] || [zoom isShowingZoomDial])) return NO;
    return YES;
}

static BOOL AGCanDisplayCameraStrip(AGFinderController *vc, AGFinder *finder) {
    if (!AGCameraStripContext(vc, finder) || [vc _isReconfiguring] || [vc _isModeDisabled] ||
        ![vc isShowingStandardControls] || ![finder isShutterButtonVisible]) return NO;
    id graph = [vc _currentGraphConfiguration];
    return graph && [vc _shouldEnableModeDial] && ![vc _shouldHideModeDialForGraphConfiguration:graph];
}

static void AGRefreshCameraStrip(AGFinderController *vc);

@interface AGCameraStrip : NSObject
@property(nonatomic) CFTimeInterval holdUntil;
@property(nonatomic) BOOL awaitingMode;
@property(nonatomic) NSInteger requestedMode;
@property(nonatomic) CGSize stableSize;
@property(nonatomic) BOOL holding;
- (void)detach;
@property(nonatomic, strong) AGDial *dial;
@property(nonatomic) CGFloat cornerAngle;
@property(nonatomic) CFTimeInterval flipDeadline;
@property(nonatomic) BOOL watchingOrientation;
@property(nonatomic, strong) UIView *backing;
@property(nonatomic, strong) UIControl *flip;
@property(nonatomic, strong) UIButton *thumbnail;
@property(nonatomic, strong) UIView *ring;
@property(nonatomic, weak) AGFinder *host;
@property(nonatomic, copy) NSArray<NSNumber *> *modes;
@property(nonatomic, weak) AGFinderController *controller;
@end

@implementation AGCameraStrip
// The camera keeps its finder portrait while the device turns. Only rotate
// the corner content, keeping hit targets fixed. Timing is an estimate.
- (void)updateCornerOrientation:(NSNotification *)notification {
    if (!self.watchingOrientation || !self.host.window) return;
    CGFloat angle;
    switch (UIDevice.currentDevice.orientation) {
        case UIDeviceOrientationLandscapeLeft: angle = M_PI_2; break;
        case UIDeviceOrientationLandscapeRight: angle = -M_PI_2; break;
        case UIDeviceOrientationPortraitUpsideDown: angle = M_PI; break;
        case UIDeviceOrientationPortrait: angle = 0; break;
        default: return;
    }
    if (self.host.window.windowScene.interfaceOrientation != UIInterfaceOrientationPortrait) angle = 0;
    if (angle == self.cornerAngle && notification) return;
    self.cornerAngle = angle;
    void (^apply)(void) = ^{
        CGAffineTransform rotation = CGAffineTransformMakeRotation(angle);
        self.thumbnail.transform = rotation;
        self.flip.transform = rotation;
    };
    if (!notification || UIAccessibilityIsReduceMotionEnabled()) apply();
    else [UIView animateWithDuration:0.28 delay:0
        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
        animations:apply completion:nil];
}

- (void)removeCorners {
    if (self.watchingOrientation) {
        self.watchingOrientation = NO;
        [UIDevice.currentDevice endGeneratingDeviceOrientationNotifications];
    }
    [self.flip removeFromSuperview];
    [self.thumbnail removeFromSuperview];
    if (self.thumbnail.currentImage) [self.thumbnail setImage:nil forState:UIControlStateNormal];
    // The wider cover is only valid while BOTH side controls are present.
    [self.backing removeFromSuperview];
}

// Keep the last mounted layout while CameraUI replaces its capture graph.
// No duplicate image, shutter or gesture targets. The deadline is a fail-safe,
// not an animation duration. Always yield to capture and accessibility.
- (void)setStripFrozen:(BOOL)frozen {
    if (self.holding == frozen) return;
    self.holding = frozen;
    self.dial.userInteractionEnabled = !frozen;
    self.flip.userInteractionEnabled = !frozen;
    self.thumbnail.userInteractionEnabled = !frozen;
}
- (void)beginModeTransition {
    if (self.holdUntil > 0) return;
    CFTimeInterval deadline = CACurrentMediaTime() + 0.75;
    self.holdUntil = deadline;
    __weak AGCameraStrip *weakStrip = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 750 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        AGCameraStrip *strip = weakStrip;
        if (strip.holdUntil != deadline || !strip.controller) return;
        strip.awaitingMode = NO;
        AGRefreshCameraStrip(strip.controller);
    });
}
- (void)retainLayoutOrDetach:(AGFinder *)finder {
    AGFinderController *vc = self.controller;
    if (finder && self.host == finder && self.dial.superview == finder &&
        CGSizeEqualToSize(self.stableSize, finder.bounds.size) && AGCameraStripContext(vc, finder) &&
        (self.holdUntil > 0 || [vc _isReconfiguring] || [vc _isModeDisabled])) {
        [self beginModeTransition];
        if (CACurrentMediaTime() < self.holdUntil) {
            [self setStripFrozen:YES];
            return;
        }
    }
    [self detach];
}
- (void)detach {
    self.holdUntil = 0;
    self.awaitingMode = NO;
    [self setStripFrozen:NO];
    AGCameraReserveModeSpace(self.host, NO);
    [self removeCorners];
    [self.ring removeFromSuperview];
    [self.dial removeFromSuperview];
}

- (void)selectMode:(AGDial *)sender {
    AGFinderController *vc = self.controller;
    AGFinder *finder = AGMountedViewfinder(vc);
    if (sender.superview != finder || !AGCanDisplayCameraStrip(vc, finder) ||
        ![[vc modesForModeDial:sender] containsObject:@([sender selectedMode])]) {
        [self detach];
        [finder setNeedsLayout];
        return;
    }
    self.requestedMode = [sender selectedMode];
    self.awaitingMode = YES;
    [self beginModeTransition];
    [vc _handleModeDialValueChanged:sender];
}

- (instancetype)initWithController:(AGFinderController *)vc {
    if (!(self = [super init])) return nil;
    _controller = vc;
    // CAMModeDial uses style 1 for a vertical strip. Use its horizontal style.
    _dial = [(AGDial *)[dialClass alloc] initWithLayoutStyle:0];
    if (!_dial) return nil;
    _dial.backgroundColor = UIColor.blackColor;
    _dial.clipsToBounds = YES;
    [_dial setDataSource:vc];
    [_dial addTarget:vc action:@selector(_handleModeDialTouchDown:) forControlEvents:UIControlEventTouchDown];
    [_dial addTarget:self action:@selector(selectMode:) forControlEvents:UIControlEventValueChanged];
    _backing = [UIView new];
    _backing.backgroundColor = UIColor.blackColor;
    _backing.accessibilityElementsHidden = YES;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(voiceOverChanged:)
        name:UIAccessibilityVoiceOverStatusDidChangeNotification object:nil];
    for (NSNotificationName name in @[UIApplicationWillResignActiveNotification,
             UIApplicationProtectedDataWillBecomeUnavailable, UISceneWillDeactivateNotification]) {
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(suspend:) name:name object:nil];
    }
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(resume:)
        name:UISceneDidActivateNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(resume:)
        name:UIApplicationDidBecomeActiveNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(updateCornerOrientation:)
        name:UIDeviceOrientationDidChangeNotification object:nil];
    return self;
}

- (void)suspend:(__unused NSNotification *)note {
    [self detach];
}

- (void)resume:(__unused NSNotification *)note {
    [self.controller.viewIfLoaded setNeedsLayout];
}

- (void)voiceOverChanged:(__unused NSNotification *)note {
    if (UIAccessibilityIsVoiceOverRunning()) [self detach];
    [self.controller.viewIfLoaded setNeedsLayout];
}

- (void)dealloc {
    // The native dial has a non-retaining data source.
    if (_watchingOrientation) [UIDevice.currentDevice endGeneratingDeviceOrientationNotifications];
    [_dial setDataSource:nil];
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

// Reuse only the image already presented by Camera. Never query PhotoKit or
// retain a thumbnail after Camera hides it, the scene deactivates, or lock.
- (UIImage *)visibleThumbnail:(AGFinder *)finder source:(UIView **)source {
    AGFinderController *vc = self.controller;
    if (!canAlignCorners || !UIApplication.sharedApplication.protectedDataAvailable ||
        [vc shouldHideFlipButton] || ![vc _shouldEnableFlipButton] ||
        [vc _shouldHideImageWellForGraphConfiguration:[vc _currentGraphConfiguration]]) return nil;
    id<AGCameraChrome> chrome = [vc chromeViewController];
    if (![(id)chrome isKindOfClass:chromeClass]) return nil;
    UIView *native = [chrome imageWellSourceView];
    if (!AGCameraVisibleWithin(native, finder)) return nil;
    UIImage *image = [vc presentedImageWellImage];
    if (![image isKindOfClass:UIImage.class]) return nil;
    if (source) *source = native;
    return image;
}

- (void)useCorner:(UIControl *)sender {
    AGFinderController *vc = self.controller;
    AGFinder *finder = self.host;
    if (sender.superview != finder || !AGCanDisplayCameraStrip(vc, finder) ||
        ![self visibleThumbnail:finder source:NULL]) {
        [self detach];
        return;
    }
    BOOL flip = sender == self.flip;
    [self detach];
    if (flip) {
        self.flipDeadline = CACurrentMediaTime() + 1.0;
        [vc handleFlipButtonReleased];
    }
    else [vc handleImageWellReleased];
    [finder setNeedsLayout];
}

- (CGRect)coveredFrame:(AGFinder *)finder layout:(AGCameraLayout)layout {
    UIView *source = nil;
    UIImage *image = [self visibleThumbnail:finder source:&source];
    AGCameraCorners positions = {0};
    if (image) {
        CGRect frame = [source convertRect:source.bounds toView:finder];
        positions = AGCameraCornerLayout(layout, AGCameraGeometry(AGShutterFrame(finder)),
            AGCameraGeometry(frame), CGRectGetWidth(finder.bounds), CGRectGetHeight(finder.bounds),
            finder.safeAreaInsets.bottom);
    }
    if (!positions.thumbnail.width) {
        if (self.thumbnail.superview) [self removeCorners];
        return AGCameraFrame(layout.coveredSwitch);
    }
    if (!self.flip) {
        UIControl *flip = [flipClass flipButtonWithLayoutStyle:0];
        if (![flip isKindOfClass:UIControl.class]) return AGCameraFrame(layout.coveredSwitch);
        self.flip = flip;
        self.thumbnail = [UIButton buttonWithType:UIButtonTypeCustom];
        self.thumbnail.clipsToBounds = YES;
        self.thumbnail.imageView.contentMode = UIViewContentModeScaleAspectFill;
        self.thumbnail.layer.cornerRadius = 5;
        for (UIControl *button in @[self.flip, self.thumbnail]) {
            button.exclusiveTouch = YES;
            [button addTarget:self action:@selector(useCorner:) forControlEvents:UIControlEventTouchUpInside];
        }
    }
    if (self.thumbnail.currentImage != image) [self.thumbnail setImage:image forState:UIControlStateNormal];
    CGRect thumbnail = AGCameraFrame(positions.thumbnail);
    CGRect flip = AGCameraFrame(positions.flip);
    self.thumbnail.bounds = (CGRect){CGPointZero, thumbnail.size};
    self.thumbnail.center = CGPointMake(CGRectGetMidX(thumbnail), CGRectGetMidY(thumbnail));
    self.flip.bounds = (CGRect){CGPointZero, flip.size};
    self.flip.center = CGPointMake(CGRectGetMidX(flip), CGRectGetMidY(flip));
    if (self.thumbnail.superview != finder) [finder addSubview:self.thumbnail];
    if (self.flip.superview != finder) [finder addSubview:self.flip];
    if (!self.watchingOrientation) {
        self.watchingOrientation = YES;
        [UIDevice.currentDevice beginGeneratingDeviceOrientationNotifications];
        [self updateCornerOrientation:nil];
    }
    if (self.flipDeadline > CACurrentMediaTime()) {
        self.flipDeadline = 0;
        if (!UIAccessibilityIsReduceMotionEnabled()) {
            // Apply only once the native graph has restored both corners.
            CABasicAnimation *spin = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
            spin.additive = YES;
            spin.fromValue = @(-M_PI);
            spin.toValue = @0;
            spin.duration = 0.36; // estimated
            spin.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
            [self.flip.layer addAnimation:spin forKey:@"AGCameraFlip"];
        }
    }
    return AGCameraFrame(positions.coveredRow);
}

- (void)update:(AGFinder *)finder layout:(AGCameraLayout)layout {
    AGFinderController *vc = self.controller;
    NSArray *modes = [vc modesForModeDial:self.dial];
    NSInteger selected = [vc _currentMode];
    if (![modes isKindOfClass:NSArray.class] || modes.count < 2 || ![modes containsObject:@(selected)] ||
        (self.awaitingMode && selected != self.requestedMode && CACurrentMediaTime() < self.holdUntil)) {
        [self retainLayoutOrDetach:finder];
        return;
    }
    if (self.host != finder) {
        [self detach];
        self.host = finder;
    }
    self.holdUntil = 0;
    self.awaitingMode = NO;
    self.stableSize = finder.bounds.size;
    [self setStripFrozen:NO];
    AGCameraReserveModeSpace(finder, YES);
    BOOL reload = ![modes isEqualToArray:self.modes];
    BOOL attached = self.dial.superview == finder;
    CGRect frame = AGCameraFrame(layout.dial);
    if (!CGRectEqualToRect(self.dial.frame, frame)) self.dial.frame = frame;
    if (reload) {
        self.modes = modes;
        [self.dial reloadData];
    }
    if (reload || (!self.dial.tracking && [self.dial selectedMode] != selected)) {
        [self.dial setSelectedMode:selected animated:attached && !UIAccessibilityIsReduceMotionEnabled()];
    }
    CGRect shutter = AGShutterFrame(finder);
    if (fabs(shutter.size.width - shutter.size.height) <= 2) {
        if (!self.ring) {
            self.ring = [UIView new];
            self.ring.userInteractionEnabled = NO;
            self.ring.layer.borderWidth = 2;
            self.ring.layer.borderColor = UIColor.whiteColor.CGColor;
        }
        if (!CGRectEqualToRect(self.ring.frame, shutter)) {
            self.ring.frame = shutter;
            self.ring.layer.cornerRadius = CGRectGetWidth(shutter) / 2;
        }
        if (self.ring.superview != finder) [finder addSubview:self.ring];
    } else {
        [self.ring removeFromSuperview];
    }
    if (layout.coveredSwitch.width > 0) {
        CGRect covered = [self coveredFrame:finder layout:layout];
        if (!CGRectEqualToRect(self.backing.frame, covered)) self.backing.frame = covered;
        if (self.backing.superview != finder) [finder addSubview:self.backing];
    } else {
        [self removeCorners];
    }
    // CAMModeDial can clear clipping when rebuilding its labels.
    self.dial.clipsToBounds = YES;
    if (!attached) [finder addSubview:self.dial];
}
@end

static void AGRefreshCameraStrip(AGFinderController *vc) {
    AGCameraStrip *strip = objc_getAssociatedObject(vc, &dialKey);
    AGFinder *finder = AGMountedViewfinder(vc);
    // First layout can precede scene activation. Subscribe now so the camera
    // does not have to change mode or rotate for the first refresh to happen.
    if (!strip && [finder isKindOfClass:finderClass]) {
        strip = [[AGCameraStrip alloc] initWithController:vc];
        objc_setAssociatedObject(vc, &dialKey, strip, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (IOS18FeatOn(IOS18FeatDebugLog) && finder.window) {
        static NSUInteger traces;
        if (traces++ < 100) {
            id graph = [vc _currentGraphConfiguration];
            IOS18DebugLog([NSString stringWithFormat:@"CAM %@ %@ active=%ld standard=%d config=%d disabled=%d shutter=%d dial=%d hidden=%d can=%d",
                finder.class, NSStringFromCGRect([finder externalChromeShutterButtonFrame]),
                (long)finder.window.windowScene.activationState, [vc isShowingStandardControls],
                [vc _isReconfiguring], [vc _isModeDisabled], [finder isShutterButtonVisible],
                graph && [vc _shouldEnableModeDial], graph && [vc _shouldHideModeDialForGraphConfiguration:graph],
                AGCanDisplayCameraStrip(vc, finder)]);
        }
    }
    if (!strip || !AGCanDisplayCameraStrip(vc, finder)) {
        [strip retainLayoutOrDetach:finder];
        return;
    }
    CGRect s = AGShutterFrame(finder);
    UIView<AGCameraZoom> *zoom = [finder zoomControl];
    // The control's full bounds include the expansion region of the zoom dial.
    UIView *platter = [zoom _buttonPlatter];
    CGFloat edge = 0;
    if (AGCameraVisibleWithin(platter, finder) && !CGRectIsEmpty(platter.bounds)) {
        edge = CGRectGetMaxY([platter convertRect:platter.bounds toView:finder]);
    }
    // The platter fades out while swapping lenses. Its model geometry
    // remains valid while opacity animates. Do not jump to the lower row.
    if (edge == 0 && platter && [platter isDescendantOfView:finder] && !CGRectIsEmpty(platter.bounds)) {
        CGFloat modelEdge = CGRectGetMaxY([platter convertRect:platter.bounds toView:finder]);
        if (modelEdge > 0 && modelEdge <= CGRectGetMinY(s)-48) edge = modelEdge;
    }
    AGCameraLayout layout = AGCameraBarLayout(CGRectGetWidth(finder.bounds), CGRectGetHeight(finder.bounds),
        finder.safeAreaInsets.bottom, AGCameraGeometry(s), edge);
    if (!layout.dial.width) {
        [strip retainLayoutOrDetach:finder];
        return;
    }
    [strip update:finder layout:layout];
}

static void (*originalLayout)(AGFinderController *, SEL);
static void (*originalUpdate)(AGFinderController *, SEL);
static void (*originalVisibility)(AGFinderController *, SEL, id, BOOL);
static void (*originalPanel)(AGFinderController *, SEL, BOOL);

static void AGCameraLayoutDone(AGFinderController *vc, SEL sel) {
    originalLayout(vc, sel);
    AGRefreshCameraStrip(vc);
}
// CameraUI may deliver several configuration changes during one layout pass.
// Wait for its final state and avoid invalidating the viewfinder from layout.
static void AGRequestCameraRefresh(AGFinderController *vc) {
    if (objc_getAssociatedObject(vc, &refreshPendingKey)) return;
    objc_setAssociatedObject(vc, &refreshPendingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak AGFinderController *weakController = vc;
    dispatch_async(dispatch_get_main_queue(), ^{
        AGFinderController *controller = weakController;
        if (!controller) return;
        objc_setAssociatedObject(controller, &refreshPendingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        AGRefreshCameraStrip(controller);
    });
}

static double (*originalZoomReference)(AGFinder *, SEL);
static void (*originalZoomChange)(AGFinderController *, SEL, id);
static void (*originalThumbnail)(AGFinderController *, SEL, id);
static void (*originalSensitive)(AGFinderController *, SEL);

static double AGCameraZoomReferenceY(AGFinder *finder, SEL sel) {
    double original = originalZoomReference(finder, sel);
    if (!objc_getAssociatedObject(finder, &zoomLimitKey)) return original;
    return AGCameraZoomReference(original, AGCameraGeometry(AGShutterFrame(finder)));
}

static void AGCameraZoomChanged(AGFinderController *vc, SEL sel, id zoom) {
    originalZoomChange(vc, sel, zoom);
    AGRequestCameraRefresh(vc);
}

static void AGCameraImageUpdated(AGFinderController *vc, SEL sel, id image) {
    AGCameraStrip *strip = objc_getAssociatedObject(vc, &dialKey);
    [strip removeCorners];
    originalThumbnail(vc, sel, image);
    if (strip) AGRequestCameraRefresh(vc);
}

static void AGCameraHideSensitive(AGFinderController *vc, SEL sel) {
    AGCameraStrip *strip = objc_getAssociatedObject(vc, &dialKey);
    [strip detach];
    originalSensitive(vc, sel);
}

static void AGCameraUpdate(AGFinderController *vc, SEL sel) {
    originalUpdate(vc, sel);
    AGRequestCameraRefresh(vc);
}
static void AGCameraVisibility(AGFinderController *vc, SEL sel, id config, BOOL animated) {
    originalVisibility(vc, sel, config, animated);
    AGRequestCameraRefresh(vc);
}
static void AGCameraPanel(AGFinderController *vc, SEL sel, BOOL expanded) {
    originalPanel(vc, sel, expanded);
    AGRequestCameraRefresh(vc);
}

// Refuse partial installations on mismatched CameraUI builds. Compare return
// and explicit argument types, ignoring frame offsets in Objective-C encodings.
static BOOL AGCameraMethod(Class cls, SEL sel, const char *types) {
    Method m = cls ? class_getInstanceMethod(cls, sel) : NULL;
    if (!m || method_getNumberOfArguments(m) != strlen(types) + 1) return NO;
    char type[16] = {};
    method_getReturnType(m, type, sizeof(type));
    if (type[0] != types[0]) return NO;
    for (unsigned i = 1; types[i]; ++i) {
        method_getArgumentType(m, i + 1, type, sizeof(type));
        if (type[0] != types[i]) return NO;
    }
    return YES;
}

void IOS18InstallCameraDial(void) {
    Class vc = objc_lookUpClass("CAMViewfinderViewController");
    finderClass = objc_lookUpClass("CAMFullscreenViewfinder");
    dialClass = objc_lookUpClass("CAMModeDial");
    zoomClass = objc_lookUpClass("CAMZoomControl");
    chromeClass = objc_lookUpClass("CAMChromeViewController");
    flipClass = (Class<AGFlipButtonFactory>)objc_lookUpClass("CAMFlipButton");
    if (![vc isSubclassOfClass:UIViewController.class] || ![finderClass isSubclassOfClass:UIView.class] ||
        ![dialClass isSubclassOfClass:UIControl.class]) return;
    canResolveNestedFinder = AGCameraMethod(vc, @selector(_fullscreenViewfinder), "@");
    Method shutter = class_getInstanceMethod(finderClass, @selector(externalChromeShutterButtonFrame));
    char rectType[128] = {};
    if (!shutter || method_getNumberOfArguments(shutter) != 2) return;
    method_getReturnType(shutter, rectType, sizeof(rectType));
    if (strcmp(rectType, @encode(CGRect))) return;
    if (!AGCameraMethod(dialClass, @selector(initWithLayoutStyle:), "@q") ||
        !AGCameraMethod(dialClass, @selector(setDataSource:), "v@") ||
        !AGCameraMethod(dialClass, @selector(reloadData), "v") ||
        !AGCameraMethod(dialClass, @selector(selectedMode), "q") ||
        !AGCameraMethod(dialClass, @selector(setSelectedMode:animated:), "vqB") ||
        !AGCameraMethod(finderClass, @selector(zoomControl), "@") ||
        !AGCameraMethod(finderClass, @selector(_referenceYForControlsAboveShutterButton), "d") ||
        !AGCameraMethod(zoomClass, @selector(_buttonPlatter), "@") ||
        !AGCameraMethod(zoomClass, @selector(isShowingZoomDial), "B") ||
        !AGCameraMethod(vc, @selector(zoomControlDidChangeShowingZoomDial:), "v@") ||
        !AGCameraMethod(vc, @selector(_isReconfiguring), "B") ||
        !AGCameraMethod(vc, @selector(_isModeDisabled), "B") ||
        !AGCameraMethod(vc, @selector(_isCapturing), "B") ||
        !AGCameraMethod(vc, @selector(isShutterButtonSpinning), "B") ||
        !AGCameraMethod(vc, @selector(isInCameraRollView), "B") ||
        !AGCameraMethod(finderClass, @selector(isShutterButtonVisible), "B") ||
        !AGCameraMethod(finderClass, @selector(isControlDrawerExpanded), "B") ||
        !AGCameraMethod(finderClass, @selector(isSmartStylePickerVisible), "B") ||
        !AGCameraMethod(finderClass, @selector(isFilterScrubberVisible), "B") ||
        !AGCameraMethod(finderClass, @selector(isSystemOverlayVisible), "B") ||
        !AGCameraMethod(finderClass, @selector(isApertureSliderVisible), "B") ||
        !AGCameraMethod(finderClass, @selector(isIntensitySliderVisible), "B") ||
        !AGCameraMethod(finderClass, @selector(isNightModeSliderVisible), "B") ||
        !AGCameraMethod(finderClass, @selector(isExposureSliderVisible), "B") ||
        !AGCameraMethod(vc, @selector(_currentMode), "q") ||
        !AGCameraMethod(vc, @selector(_currentGraphConfiguration), "@") ||
        !AGCameraMethod(vc, @selector(modesForModeDial:), "@@") ||
        !AGCameraMethod(vc, @selector(_handleModeDialTouchDown:), "v@") ||
        !AGCameraMethod(vc, @selector(_handleModeDialValueChanged:), "v@") ||
        !AGCameraMethod(vc, @selector(isShowingStandardControls), "B") ||
        !AGCameraMethod(vc, @selector(chromeControlPanelIsExpanded), "B") ||
        !AGCameraMethod(vc, @selector(_shouldEnableModeDial), "B") ||
        !AGCameraMethod(vc, @selector(_shouldHideModeDialForGraphConfiguration:), "B@") ||
        !AGCameraMethod(vc, @selector(viewDidLayoutSubviews), "v") ||
        !AGCameraMethod(vc, @selector(_updateForCurrentConfiguration), "v") ||
        !AGCameraMethod(vc, @selector(_updateFullscreenViewfinderControlsVisibilityForGraphConfiguration:animated:), "v@B") ||
        !AGCameraMethod(vc, @selector(setChromeControlPanelIsExpanded:), "vB")) {
        IOS18DebugLog(@"Camera: unsupported mode dial ABI, retaining system picker");
        return;
    }
    // Corner controls are optional. Never cover the originals on an ABI mismatch.
    canAlignCorners = [(Class)flipClass isSubclassOfClass:UIControl.class] &&
        AGCameraMethod(object_getClass(flipClass), @selector(flipButtonWithLayoutStyle:), "@q") &&
        AGCameraMethod(chromeClass, @selector(imageWellSourceView), "@") &&
        AGCameraMethod(vc, @selector(chromeViewController), "@") &&
        AGCameraMethod(vc, @selector(_shouldHideImageWellForGraphConfiguration:), "B@") &&
        AGCameraMethod(vc, @selector(shouldHideFlipButton), "B") &&
        AGCameraMethod(vc, @selector(_shouldEnableFlipButton), "B") &&
        AGCameraMethod(vc, @selector(handleFlipButtonReleased), "v") &&
        AGCameraMethod(vc, @selector(handleImageWellReleased), "v") &&
        AGCameraMethod(vc, @selector(presentedImageWellImage), "@") &&
        AGCameraMethod(vc, @selector(setPresentedImageWellImage:), "v@") &&
        AGCameraMethod(vc, @selector(_ensureSensitiveContentHidden), "v");
    if (canAlignCorners) {
        MSHookMessageEx(vc, @selector(setPresentedImageWellImage:), (IMP)AGCameraImageUpdated,
                        (IMP *)&originalThumbnail);
        MSHookMessageEx(vc, @selector(_ensureSensitiveContentHidden), (IMP)AGCameraHideSensitive,
                        (IMP *)&originalSensitive);
    }
    MSHookMessageEx(finderClass, @selector(_referenceYForControlsAboveShutterButton),
                    (IMP)AGCameraZoomReferenceY, (IMP *)&originalZoomReference);
    MSHookMessageEx(vc, @selector(zoomControlDidChangeShowingZoomDial:),
                    (IMP)AGCameraZoomChanged, (IMP *)&originalZoomChange);
    MSHookMessageEx(vc, @selector(viewDidLayoutSubviews), (IMP)AGCameraLayoutDone, (IMP *)&originalLayout);
    MSHookMessageEx(vc, @selector(_updateForCurrentConfiguration), (IMP)AGCameraUpdate, (IMP *)&originalUpdate);
    MSHookMessageEx(vc, @selector(_updateFullscreenViewfinderControlsVisibilityForGraphConfiguration:animated:),
                    (IMP)AGCameraVisibility, (IMP *)&originalVisibility);
    MSHookMessageEx(vc, @selector(setChromeControlPanelIsExpanded:), (IMP)AGCameraPanel, (IMP *)&originalPanel);
    IOS18DebugLog(@"Camera: installed native mode dial adapter");
}
