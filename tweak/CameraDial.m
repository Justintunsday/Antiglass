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
- (BOOL)isZoomControlVisible;
- (BOOL)isShutterButtonVisible;
- (BOOL)isControlDrawerExpanded;
- (BOOL)isFilterScrubberVisible;
- (BOOL)isSmartStylePickerVisible;
- (BOOL)isSemanticStyleControlVisible;
- (BOOL)isSystemOverlayVisible;
- (BOOL)isApertureSliderVisible;
- (BOOL)isIntensitySliderVisible;
- (BOOL)isNightModeSliderVisible;
- (BOOL)isExposureSliderVisible;
- (UIView *)disabledModeOverlayView;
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
- (void)_willChangeToGraphConfiguration:(id)config zoomFactor:(double)zoom fromGraphConfiguration:(id)from animated:(BOOL)animated;
- (void)_didChangeToGraphConfiguration:(id)config forDesiredConfiguration:(id)desired requestID:(int)requestID;
- (void)captureController:(id)controller didOutputConfigurationAvailability:(BOOL)available;
@end

typedef UIViewController<AGCameraController> AGFinderController;
typedef UIView<AGCameraFinder> AGFinder;
typedef UIControl<AGCameraDial> AGDial;

static Class dialClass, finderClass, zoomClass, chromeClass;
static Class<AGFlipButtonFactory> flipClass;
static BOOL canResolveNestedFinder, canAlignCorners;
static BOOL canCheckZoomVisible, canCheckSemanticStyle, canCheckDisabledOverlay;
static BOOL AGCameraRefreshing;
static char dialKey, refreshPendingKey, zoomLimitKey;

static const CFTimeInterval AGCameraReconfigCapSeconds = 12.0;
static const CFTimeInterval AGCameraSettleGraceSeconds = 0.6;

static AGCameraRect AGCameraGeometry(CGRect r) {
    return (AGCameraRect){r.origin.x, r.origin.y, r.size.width, r.size.height};
}

static CGRect AGShutterFrame(AGFinder *finder) {
    AGCameraRect r = AGCameraShutterBounds(AGCameraGeometry([finder externalChromeShutterButtonFrame]),
                                          CGRectGetWidth(finder.bounds));
    return CGRectMake(r.x, r.y, r.width, r.height);
}

static BOOL AGCameraVisibleWithin(UIView *view, UIView *finder, CGFloat minAlpha) {
    if (![view isKindOfClass:UIView.class] || !view.window || view.window != finder.window) return NO;
    for (UIView *v = view; v; v = v.superview) {
        if (v.hidden || v.alpha < minAlpha) return NO;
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

// Hard yield conditions: must detach immediately (never hold across these).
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
        (canCheckSemanticStyle && [finder isSemanticStyleControlVisible]) ||
        [finder isApertureSliderVisible] || [finder isIntensitySliderVisible] ||
        [finder isNightModeSliderVisible] || [finder isExposureSliderVisible] ||
        [finder isSystemOverlayVisible] || vc.presentedViewController) return NO;
    if (canCheckDisabledOverlay) {
        UIView *overlay = [finder disabledModeOverlayView];
        if (overlay && overlay.superview && !overlay.hidden && overlay.alpha > 0.01) return NO;
    }
    UIView<AGCameraZoom> *zoom = [finder zoomControl];
    if (zoom && (![zoom isKindOfClass:zoomClass] || [zoom isShowingZoomDial])) return NO;
    return YES;
}

// Mode selection stays interactive while reconfiguring because CameraUI queues
// rapid mode switches via _needsDeferredGraphConfiguration.
static BOOL AGCanInteractWithModeDial(AGFinderController *vc, AGFinder *finder) {
    if (!AGCameraStripContext(vc, finder) || [vc _isModeDisabled] ||
        ![vc isShowingStandardControls] || ![finder isShutterButtonVisible]) return NO;
    id graph = [vc _currentGraphConfiguration];
    return graph && [vc _shouldEnableModeDial] && ![vc _shouldHideModeDialForGraphConfiguration:graph];
}

static BOOL AGCanDisplayCameraStrip(AGFinderController *vc, AGFinder *finder) {
    return AGCanInteractWithModeDial(vc, finder) && ![vc _isReconfiguring];
}

static void AGRefreshCameraStrip(AGFinderController *vc);
static void AGRequestCameraRefresh(AGFinderController *vc);

@interface AGCameraStrip : NSObject
@property(nonatomic) NSUInteger transitionGeneration;
@property(nonatomic) CFTimeInterval transitionDeadline;
@property(nonatomic) BOOL transitioning;
@property(nonatomic) BOOL safetyTimedOut;
@property(nonatomic) BOOL awaitingMode;
@property(nonatomic) NSInteger requestedMode;
@property(nonatomic) CGSize stableSize;
@property(nonatomic) BOOL cornersFrozen;
@property(nonatomic) BOOL cornersAligned;
@property(nonatomic) CGFloat cornerAngle;
@property(nonatomic) BOOL watchingOrientation;
@property(nonatomic, strong) AGDial *dial;
@property(nonatomic, strong) UIView *backing;
@property(nonatomic, strong) UIControl *flip;
@property(nonatomic, strong) UIButton *thumbnail;
@property(nonatomic, strong) UIView *ring;
@property(nonatomic, weak) AGFinder *host;
@property(nonatomic, copy) NSArray<NSNumber *> *modes;
@property(nonatomic, weak) AGFinderController *controller;
- (void)detach;
- (void)willBeginGraphChangeOnFinder:(AGFinder *)finder;
- (void)didFinishGraphChange;
@end

@implementation AGCameraStrip
// The camera keeps its finder portrait while the device turns. Only rotate
// the corner content, keeping hit targets fixed.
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

- (void)ensureZOrder:(AGFinder *)finder {
    if (!finder) return;
    UIView *ordered[5] = {self.backing, self.ring, self.thumbnail, self.flip, self.dial};
    NSArray<UIView *> *subs = finder.subviews;
    NSUInteger mounted = 0;
    for (int i = 0; i < 5; ++i) {
        if (ordered[i].superview == finder) mounted++;
    }
    if (!mounted || subs.count < mounted) return;
    BOOL inOrder = YES;
    NSUInteger idx = subs.count - mounted;
    for (int i = 0; i < 5; ++i) {
        if (ordered[i].superview != finder) continue;
        if (subs[idx++] != ordered[i]) { inOrder = NO; break; }
    }
    if (inOrder) return;
    for (int i = 0; i < 5; ++i) {
        if (ordered[i].superview == finder) [finder bringSubviewToFront:ordered[i]];
    }
}

- (void)removeCornerButtons {
    self.cornersAligned = NO;
    if (self.watchingOrientation) {
        self.watchingOrientation = NO;
        [UIDevice.currentDevice endGeneratingDeviceOrientationNotifications];
    }
    [self.flip removeFromSuperview];
    [self.thumbnail removeFromSuperview];
    if (self.thumbnail.currentImage) [self.thumbnail setImage:nil forState:UIControlStateNormal];
}

- (void)removeCornersAndBacking {
    [self removeCornerButtons];
    [self.backing removeFromSuperview];
}

- (void)setCornersFrozen:(BOOL)frozen {
    if (_cornersFrozen == frozen) return;
    _cornersFrozen = frozen;
    self.flip.userInteractionEnabled = !frozen;
    self.thumbnail.userInteractionEnabled = !frozen;
}

- (void)beginTransitionWithDuration:(CFTimeInterval)duration {
    NSUInteger gen = ++self.transitionGeneration;
    self.transitioning = YES;
    self.transitionDeadline = CACurrentMediaTime() + duration;
    __weak AGCameraStrip *weakStrip = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(duration * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        AGCameraStrip *strip = weakStrip;
        if (!strip || strip.transitionGeneration != gen || !strip.controller) return;
        strip.safetyTimedOut = YES;
        strip.awaitingMode = NO;
        strip.transitioning = NO;
        strip.transitionDeadline = 0;
        AGRefreshCameraStrip(strip.controller);
    });
}

- (void)syncDialToCurrentModeAnimated:(BOOL)animated {
    AGFinderController *vc = self.controller;
    NSArray *modes = [vc modesForModeDial:self.dial];
    NSInteger selected = [vc _currentMode];
    if (![modes isKindOfClass:NSArray.class] || modes.count < 2 || ![modes containsObject:@(selected)]) return;
    BOOL reload = ![modes isEqualToArray:self.modes];
    if (reload) {
        self.modes = modes;
        [self.dial reloadData];
    }
    if (reload || (!self.dial.tracking && [self.dial selectedMode] != selected)) {
        [self.dial setSelectedMode:selected animated:animated && !UIAccessibilityIsReduceMotionEnabled()];
    }
}

- (void)willBeginGraphChangeOnFinder:(AGFinder *)finder {
    AGFinderController *vc = self.controller;
    if (!finder || self.host != finder || self.dial.superview != finder) return;
    if (!AGCameraStripContext(vc, finder) || !CGSizeEqualToSize(self.stableSize, finder.bounds.size)) {
        [self detach];
        return;
    }
    self.safetyTimedOut = NO;
    [self beginTransitionWithDuration:AGCameraReconfigCapSeconds];
    [self setCornersFrozen:YES];
    AGCameraReserveModeSpace(finder, YES);
    // The pre-change callback still exposes the outgoing mode.
    [self ensureZOrder:finder];
}

- (void)didFinishGraphChange {
    AGFinderController *vc = self.controller;
    if (!vc) return;
    if (self.host && self.dial.superview == self.host && !self.awaitingMode) {
        [self syncDialToCurrentModeAnimated:NO];
    }
    if ([vc _isReconfiguring]) {
        // Superseded requestID or chained deferred reconfiguration still in flight.
        if (self.host && self.dial.superview == self.host) {
            self.safetyTimedOut = NO;
            [self beginTransitionWithDuration:AGCameraReconfigCapSeconds];
        }
        return;
    }
    self.transitionGeneration++;
    self.awaitingMode = NO;
    self.safetyTimedOut = NO;
    // Keep a brief settle grace only if a transient post-reconfig frame is not yet ready.
    self.transitioning = YES;
    self.transitionDeadline = CACurrentMediaTime() + AGCameraSettleGraceSeconds;
    AGRefreshCameraStrip(vc);
    if (self.transitioning) {
        // AGRefreshCameraStrip did not reach steady update: yet; schedule short fail-safe.
        [self beginTransitionWithDuration:AGCameraSettleGraceSeconds];
        AGRequestCameraRefresh(vc);
    }
}

- (void)retainLayoutOrDetach:(AGFinder *)finder {
    AGFinderController *vc = self.controller;
    BOOL canHoldHost = finder && self.host == finder && self.dial.superview == finder &&
        CGSizeEqualToSize(self.stableSize, finder.bounds.size) &&
        AGCameraStripContext(vc, finder) &&
        ([vc isShowingStandardControls] || self.transitioning || [vc _isReconfiguring]);
    if (canHoldHost) {
        // D47 can stay in reconfiguration after a swipe. Retain geometry only,
        // not the old selection. Respect an outstanding tap until it commits.
        if (self.awaitingMode && self.requestedMode == [vc _currentMode]) self.awaitingMode = NO;
        if (!self.awaitingMode) {
            [self syncDialToCurrentModeAnimated:YES];
        }
        CFTimeInterval now = CACurrentMediaTime();
        if ([vc _isReconfiguring]) {
            if (!self.safetyTimedOut) {
                if (!self.transitioning) {
                    [self beginTransitionWithDuration:AGCameraReconfigCapSeconds];
                }
                [self setCornersFrozen:YES];
                AGCameraReserveModeSpace(finder, YES);
                [self ensureZOrder:finder];
                return;
            }
        } else if (self.transitioning && now < self.transitionDeadline) {
            [self setCornersFrozen:YES];
            AGCameraReserveModeSpace(finder, YES);
            [self ensureZOrder:finder];
            return;
        } else if (!self.safetyTimedOut && [vc _isModeDisabled]) {
            [self beginTransitionWithDuration:0.35];
            [self setCornersFrozen:YES];
            [self ensureZOrder:finder];
            return;
        }
    }
    if (finder && finder != self.host) AGCameraReserveModeSpace(finder, NO);
    [self detach];
}

- (void)detach {
    self.transitionGeneration++;
    self.transitioning = NO;
    self.transitionDeadline = 0;
    self.awaitingMode = NO;
    self.safetyTimedOut = NO;
    [self setCornersFrozen:NO];
    AGCameraReserveModeSpace(self.host, NO);
    [self removeCornersAndBacking];
    [self.ring removeFromSuperview];
    [self.dial removeFromSuperview];
}

- (void)selectMode:(AGDial *)sender {
    AGFinderController *vc = self.controller;
    AGFinder *finder = AGMountedViewfinder(vc);
    NSInteger target = [sender selectedMode];
    if (sender.superview != finder || !AGCanInteractWithModeDial(vc, finder) ||
        ![[vc modesForModeDial:sender] containsObject:@(target)]) {
        // A queued tap may arrive after CameraUI has disabled the dial.
        [self retainLayoutOrDetach:finder];
        [finder setNeedsLayout];
        return;
    }
    self.safetyTimedOut = NO;
    self.requestedMode = target;
    self.awaitingMode = YES;
    [self beginTransitionWithDuration:AGCameraReconfigCapSeconds];
    [self setCornersFrozen:YES];
    [vc _handleModeDialValueChanged:sender];
    if (![vc _isReconfiguring]) {
        self.awaitingMode = NO;
        [self beginTransitionWithDuration:0.35];
        AGRequestCameraRefresh(vc);
    }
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
// Independent of shouldHideFlipButton so Portrait/Panorama/Cinematic still
// cover the bottom-left native circular thumbnail.
- (UIView *)visibleImageWellSource:(AGFinder *)finder image:(UIImage **)outImage {
    AGFinderController *vc = self.controller;
    if (!canAlignCorners || !UIApplication.sharedApplication.protectedDataAvailable) return nil;
    id graph = [vc _currentGraphConfiguration];
    if (!graph || [vc _shouldHideImageWellForGraphConfiguration:graph]) return nil;
    id<AGCameraChrome> chrome = [vc chromeViewController];
    if (![(id)chrome isKindOfClass:chromeClass]) return nil;
    UIView *native = [chrome imageWellSourceView];
    CGFloat minAlpha = self.cornersAligned ? 0.01 : 0.95;
    if (!AGCameraVisibleWithin(native, finder, minAlpha)) return nil;
    UIImage *image = [vc presentedImageWellImage];
    if (![image isKindOfClass:UIImage.class]) image = nil;
    if (outImage) *outImage = image;
    return native;
}

- (void)useCorner:(UIControl *)sender {
    AGFinderController *vc = self.controller;
    AGFinder *finder = self.host;
    if (sender.superview != finder || !AGCanDisplayCameraStrip(vc, finder)) {
        [self detach];
        return;
    }
    if (sender == self.flip) {
        if ([vc shouldHideFlipButton] || ![vc _shouldEnableFlipButton]) {
            AGRefreshCameraStrip(vc);
            return;
        }
        if (!UIAccessibilityIsReduceMotionEnabled()) {
            CABasicAnimation *spin = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
            spin.additive = YES;
            spin.fromValue = @(-M_PI);
            spin.toValue = @0;
            spin.duration = 0.36;
            spin.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
            [self.flip.layer addAnimation:spin forKey:@"AGCameraFlip"];
        }
        // Hold classic strip across front<->rear camera reconfiguration (no flash-back).
        self.safetyTimedOut = NO;
        [self beginTransitionWithDuration:AGCameraReconfigCapSeconds];
        [self setCornersFrozen:YES];
        [vc handleFlipButtonReleased];
        if (![vc _isReconfiguring]) {
            self.transitioning = NO;
            self.transitionDeadline = 0;
            AGRefreshCameraStrip(vc);
        }
        return;
    }
    if (sender == self.thumbnail) {
        if (![self visibleImageWellSource:finder image:NULL]) {
            [self detach];
            return;
        }
        // Detach before opening Camera Roll so Photos uses native imageWellSourceView.
        [self detach];
        [vc handleImageWellReleased];
        [finder setNeedsLayout];
    }
}

- (CGRect)coveredFrame:(AGFinder *)finder layout:(AGCameraLayout)layout {
    AGFinderController *vc = self.controller;
    UIImage *image = nil;
    UIView *source = [self visibleImageWellSource:finder image:&image];
    AGCameraCorners positions = {0};
    if (source) {
        CGRect frame = [source convertRect:source.bounds toView:finder];
        positions = AGCameraCornerLayout(layout, AGCameraGeometry(AGShutterFrame(finder)),
            AGCameraGeometry(frame), CGRectGetWidth(finder.bounds), CGRectGetHeight(finder.bounds),
            finder.safeAreaInsets.bottom);
    }
    if (!positions.thumbnail.width) {
        if (self.thumbnail.superview || self.flip.superview) [self removeCornerButtons];
        return AGCameraFrame(layout.coveredSwitch);
    }
    BOOL hideFlip = [vc shouldHideFlipButton];
    if (!hideFlip && !self.flip) {
        UIControl *flip = [flipClass flipButtonWithLayoutStyle:0];
        if (![flip isKindOfClass:UIControl.class]) {
            // Never cover an active native flip button if replacement failed.
            if (self.thumbnail.superview) [self removeCornerButtons];
            return AGCameraFrame(layout.coveredSwitch);
        }
        flip.exclusiveTouch = YES;
        [flip addTarget:self action:@selector(useCorner:) forControlEvents:UIControlEventTouchUpInside];
        self.flip = flip;
    }
    if (!self.thumbnail) {
        self.thumbnail = [UIButton buttonWithType:UIButtonTypeCustom];
        self.thumbnail.clipsToBounds = YES;
        self.thumbnail.imageView.contentMode = UIViewContentModeScaleAspectFill;
        self.thumbnail.layer.cornerRadius = 5;
        self.thumbnail.exclusiveTouch = YES;
        [self.thumbnail addTarget:self action:@selector(useCorner:) forControlEvents:UIControlEventTouchUpInside];
    }
    if (self.thumbnail.currentImage != image) [self.thumbnail setImage:image forState:UIControlStateNormal];
    self.thumbnail.backgroundColor = image ? UIColor.clearColor : [UIColor colorWithWhite:0.12 alpha:1.0];
    CGRect thumbnail = AGCameraFrame(positions.thumbnail);
    self.thumbnail.bounds = (CGRect){CGPointZero, thumbnail.size};
    self.thumbnail.center = CGPointMake(CGRectGetMidX(thumbnail), CGRectGetMidY(thumbnail));
    if (self.thumbnail.superview != finder) {
        self.thumbnail.transform = CGAffineTransformMakeRotation(self.cornerAngle);
        [finder addSubview:self.thumbnail];
    }
    if (hideFlip) {
        [self.flip removeFromSuperview];
    } else {
        CGRect flip = AGCameraFrame(positions.flip);
        self.flip.bounds = (CGRect){CGPointZero, flip.size};
        self.flip.center = CGPointMake(CGRectGetMidX(flip), CGRectGetMidY(flip));
        self.flip.enabled = [vc _shouldEnableFlipButton];
        if (self.flip.superview != finder) {
            self.flip.transform = CGAffineTransformMakeRotation(self.cornerAngle);
            [finder addSubview:self.flip];
        }
    }
    self.cornersAligned = YES;
    if (!self.watchingOrientation) {
        self.watchingOrientation = YES;
        [UIDevice.currentDevice beginGeneratingDeviceOrientationNotifications];
        [self updateCornerOrientation:nil];
    }
    return AGCameraFrame(positions.coveredRow);
}

- (void)update:(AGFinder *)finder layout:(AGCameraLayout)layout {
    AGFinderController *vc = self.controller;
    NSArray *modes = [vc modesForModeDial:self.dial];
    NSInteger selected = [vc _currentMode];
    if (![modes isKindOfClass:NSArray.class] || modes.count < 2 || ![modes containsObject:@(selected)] ||
        (self.awaitingMode && selected != self.requestedMode && CACurrentMediaTime() < self.transitionDeadline)) {
        [self retainLayoutOrDetach:finder];
        return;
    }
    if (self.host != finder) {
        [self detach];
        self.host = finder;
    }
    self.transitionGeneration++;
    self.transitioning = NO;
    self.transitionDeadline = 0;
    self.awaitingMode = NO;
    self.safetyTimedOut = NO;
    self.stableSize = finder.bounds.size;
    [self setCornersFrozen:NO];
    AGCameraReserveModeSpace(finder, YES);

    BOOL attached = self.dial.superview == finder;
    CGRect frame = AGCameraFrame(layout.dial);
    if (!CGRectEqualToRect(self.dial.frame, frame)) self.dial.frame = frame;
    [self syncDialToCurrentModeAnimated:attached];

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
        [self removeCornersAndBacking];
    }

    // CAMModeDial can clear clipping when rebuilding its labels.
    self.dial.clipsToBounds = YES;
    if (!attached) [finder addSubview:self.dial];
    [self ensureZOrder:finder];
}
@end

static void AGRefreshCameraStripLocked(AGFinderController *vc) {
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
            IOS18DebugLog([NSString stringWithFormat:@"CAM %@ %@ active=%ld standard=%d config=%d disabled=%d shutter=%d zoomVis=%d flipHide=%d dial=%d hidden=%d can=%d",
                finder.class, NSStringFromCGRect([finder externalChromeShutterButtonFrame]),
                (long)finder.window.windowScene.activationState, [vc isShowingStandardControls],
                [vc _isReconfiguring], [vc _isModeDisabled], [finder isShutterButtonVisible],
                canCheckZoomVisible ? [finder isZoomControlVisible] : -1,
                canAlignCorners ? [vc shouldHideFlipButton] : -1,
                graph && [vc _shouldEnableModeDial], graph && [vc _shouldHideModeDialForGraphConfiguration:graph],
                AGCanDisplayCameraStrip(vc, finder)]);
        }
    }
    if (!strip || !AGCanDisplayCameraStrip(vc, finder)) {
        [strip retainLayoutOrDetach:finder];
        return;
    }
    CGRect s = AGShutterFrame(finder);
    CGFloat w = CGRectGetWidth(finder.bounds), h = CGRectGetHeight(finder.bounds);
    CGFloat bottom = finder.safeAreaInsets.bottom;
    double clearEdge = AGCameraClearZoomEdge(AGCameraGeometry(s));
    AGCameraLayout probe = AGCameraBarLayout(w, h, bottom, AGCameraGeometry(s), clearEdge);
    NSArray *modes = [vc modesForModeDial:strip.dial];
    NSInteger selected = [vc _currentMode];
    if (!probe.dial.width || ![modes isKindOfClass:NSArray.class] ||
        modes.count < 2 || ![modes containsObject:@(selected)]) {
        [strip retainLayoutOrDetach:finder];
        return;
    }
    // Reserve zoom/lighting space BEFORE measuring platter to avoid 1-frame
    // lower-row bounce when attaching or returning from detach.
    if (!objc_getAssociatedObject(finder, &zoomLimitKey)) {
        AGCameraReserveModeSpace(finder, YES);
        [finder layoutIfNeeded];
    }
    // A detached or fading platter does not occupy the visible mode strip.
    CGFloat edge = clearEdge;
    BOOL zoomVisible = !canCheckZoomVisible || [finder isZoomControlVisible];
    UIView<AGCameraZoom> *zoom = [finder zoomControl];
    UIView *platter = [zoom _buttonPlatter];
    if (zoomVisible) {
        if (AGCameraVisibleWithin(platter, finder, 0.95) && !CGRectIsEmpty(platter.bounds)) {
            edge = CGRectGetMaxY([platter convertRect:platter.bounds toView:finder]);
            if (edge > clearEdge) {
                [finder setNeedsLayout];
                [finder layoutIfNeeded];
                edge = CGRectGetMaxY([platter convertRect:platter.bounds toView:finder]);
            }
        } else if (platter && [platter isDescendantOfView:finder] && !CGRectIsEmpty(platter.bounds)) {
            CGFloat modelEdge = CGRectGetMaxY([platter convertRect:platter.bounds toView:finder]);
            if (modelEdge > clearEdge) {
                [finder setNeedsLayout];
                [finder layoutIfNeeded];
                modelEdge = CGRectGetMaxY([platter convertRect:platter.bounds toView:finder]);
            }
            if (modelEdge > 0 && modelEdge <= clearEdge) edge = modelEdge;
        } else if (!zoom || !platter || CGRectIsEmpty(platter.bounds)) {
            edge = clearEdge;
        }
    } else {
        // No zoom control in this mode (Front Video/Slo-Mo/Time-Lapse, Pano,
        // single-lens Portrait, Cinematic onboarding). Upper row is clear.
        edge = clearEdge;
    }
    AGCameraLayout layout = AGCameraBarLayout(w, h, bottom, AGCameraGeometry(s), edge);
    if (!layout.dial.width) {
        [strip retainLayoutOrDetach:finder];
        return;
    }
    if (!layout.coveredSwitch.width && strip.transitioning && strip.backing.superview == finder) {
        // Never move the dial to the lower row for an intermediate zoom frame.
        [strip retainLayoutOrDetach:finder];
        return;
    }
    [strip update:finder layout:layout];
}

static void AGRefreshCameraStrip(AGFinderController *vc) {
    if (AGCameraRefreshing) return;
    AGCameraRefreshing = YES;
    AGRefreshCameraStripLocked(vc);
    AGCameraRefreshing = NO;
}

static void (*originalLayout)(AGFinderController *, SEL);
static void (*originalUpdate)(AGFinderController *, SEL);
static void (*originalVisibility)(AGFinderController *, SEL, id, BOOL);
static void (*originalPanel)(AGFinderController *, SEL, BOOL);
static void (*originalWillChange)(AGFinderController *, SEL, id, double, id, BOOL);
static void (*originalDidChange)(AGFinderController *, SEL, id, id, int);
static void (*originalConfigAvailability)(AGFinderController *, SEL, id, BOOL);

static void AGCameraLayoutDone(AGFinderController *vc, SEL sel) {
    originalLayout(vc, sel);
    AGRefreshCameraStrip(vc);
}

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
    BOOL validImage = [image isKindOfClass:UIImage.class] &&
                      UIApplication.sharedApplication.protectedDataAvailable;
    if (!validImage && strip.thumbnail.currentImage) {
        [strip.thumbnail setImage:nil forState:UIControlStateNormal];
        strip.thumbnail.backgroundColor = [UIColor colorWithWhite:0.12 alpha:1.0];
    }
    originalThumbnail(vc, sel, image);
    if (!strip) return;
    if (validImage && strip.thumbnail.superview == strip.host) {
        // Update in place — never synchronously remove backing/corners.
        [strip.thumbnail setImage:(UIImage *)image forState:UIControlStateNormal];
        strip.thumbnail.backgroundColor = UIColor.clearColor;
    }
    AGRequestCameraRefresh(vc);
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

static void AGCameraWillChangeGraph(AGFinderController *vc, SEL sel, id newConfig, double zoomFactor, id fromConfig, BOOL animated) {
    // Native setup can synchronously lay out a temporarily hidden control row.
    AGCameraStrip *strip = objc_getAssociatedObject(vc, &dialKey);
    if (strip) [strip willBeginGraphChangeOnFinder:AGMountedViewfinder(vc)];
    originalWillChange(vc, sel, newConfig, zoomFactor, fromConfig, animated);
    // A swipe bypasses selectMode:. Read the model after the native change.
    if (strip.host && strip.dial.superview == strip.host && !strip.awaitingMode) {
        [strip syncDialToCurrentModeAnimated:YES];
    }
    AGRequestCameraRefresh(vc);
}

static void AGCameraDidChangeGraph(AGFinderController *vc, SEL sel, id actualConfig, id desiredConfig, int requestID) {
    originalDidChange(vc, sel, actualConfig, desiredConfig, requestID);
    AGCameraStrip *strip = objc_getAssociatedObject(vc, &dialKey);
    if (strip) [strip didFinishGraphChange];
}

static void AGCameraConfigAvailability(AGFinderController *vc, SEL sel, id controller, BOOL available) {
    originalConfigAvailability(vc, sel, controller, available);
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
    canCheckZoomVisible = AGCameraMethod(finderClass, @selector(isZoomControlVisible), "B");
    canCheckSemanticStyle = AGCameraMethod(finderClass, @selector(isSemanticStyleControlVisible), "B");
    canCheckDisabledOverlay = AGCameraMethod(finderClass, @selector(disabledModeOverlayView), "@");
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
    if (AGCameraMethod(vc, @selector(_willChangeToGraphConfiguration:zoomFactor:fromGraphConfiguration:animated:), "v@d@B") &&
        AGCameraMethod(vc, @selector(_didChangeToGraphConfiguration:forDesiredConfiguration:requestID:), "v@@i")) {
        MSHookMessageEx(vc, @selector(_willChangeToGraphConfiguration:zoomFactor:fromGraphConfiguration:animated:),
                        (IMP)AGCameraWillChangeGraph, (IMP *)&originalWillChange);
        MSHookMessageEx(vc, @selector(_didChangeToGraphConfiguration:forDesiredConfiguration:requestID:),
                        (IMP)AGCameraDidChangeGraph, (IMP *)&originalDidChange);
    }
    if (AGCameraMethod(vc, @selector(captureController:didOutputConfigurationAvailability:), "v@B")) {
        MSHookMessageEx(vc, @selector(captureController:didOutputConfigurationAvailability:),
                        (IMP)AGCameraConfigAvailability, (IMP *)&originalConfigAvailability);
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
