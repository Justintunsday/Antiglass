#pragma once

// Common.h — Shared runtime state, fast utilities, compatibility layer, and module entry points for IOS18ClassicUI
// Supported iOS range: 26.0.0 .. 27.0.1 (Reference baseline: iOS 18.5 / 22F76)

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreGraphics/CoreGraphics.h>
#import <objc/runtime.h>
#import <math.h>
#import <unistd.h>
#import <stdatomic.h>
#import "Prefs.h"
#import "Compatibility/AGCompatibility.h"
#import "Performance/AGPerformanceProfile.h"
#import "Performance/AGMemoryManager.h"
#import "Performance/AGPowerManager.h"

#define kAGPackageVersionString @"1:0.1.2~beta1"
#define kAGDisplayVersionString @"v0.1.2 Beta"

typedef NS_ENUM(uint8_t, IOS18ProcessKind) {
    IOS18ProcOther = 0,
    IOS18ProcSpringBoard,
    IOS18ProcPoster,
    IOS18ProcSpotlight,
    IOS18ProcPhone,
    IOS18ProcCalculator,
    IOS18ProcSafari,
    IOS18ProcMusic,
    IOS18ProcIconServicesAgent
};

extern _Atomic(uint32_t) kIOS18FeatureMask;
extern _Atomic(uint8_t) kAGPerfProfile;
extern _Atomic(bool) kAGSafeModeActive;
extern BOOL kIsSystemShellProcess;
extern BOOL kIsPosterProcess;
extern BOOL kIsSpotlightProcess;
extern BOOL kSkipCompatDesign;
extern IOS18ProcessKind kIOS18ProcKind;

// One word is the complete configuration for a hook. The main-queue
// preferences listener also serves hooks invoked from background threads.
static inline uint32_t IOS18RuntimeFeatureMask(void) {
    if (atomic_load_explicit(&kAGSafeModeActive, memory_order_relaxed)) return IOS18FeatNone;
    return atomic_load_explicit(&kIOS18FeatureMask, memory_order_relaxed);
}

static inline BOOL IOS18FeatOn(uint32_t feat) {
    return (IOS18RuntimeFeatureMask() & feat) != 0;
}

static inline AGPerformanceProfile AGCurrentPerfProfile(void) {
    return (AGPerformanceProfile)atomic_load_explicit(&kAGPerfProfile, memory_order_relaxed);
}

static inline BOOL AGIsEfficiencyThrottled(void) {
    return AGShouldReduceNonCriticalWork(AGCurrentPerfProfile(),
                                         AGIsLowPowerModeActive() ? true : false,
                                         IOS18FeatOn(IOS18FeatFollowLowPower) ? true : false,
                                         AGCurrentThermalLevel()) ? YES : NO;
}

static const NSInteger kIOS18ClassicBlurTag = 0x181818;

// Shared private framework declarations
@interface MTMaterialView : UIView
+ (instancetype)materialViewWithRecipe:(long long)recipe;
+ (instancetype)materialViewWithRecipeNamesByTraitCollection:(NSDictionary *)recipes
                                                    inBundle:(NSBundle *)bundle
                                                     options:(NSUInteger)options
                                            initialWeighting:(double)weighting
                                             scaleAdjustment:(id)scaleAdjustment
                               compatibleWithTraitCollection:(UITraitCollection *)traitCollection;
@property (nonatomic, assign) long long recipe;
@property (nonatomic, copy) NSString *recipeName;
@property (nonatomic, assign) double weighting;
@property (nonatomic, copy) NSString *groupName;
@property (nonatomic, copy) NSString *groupNameBase;
@property (nonatomic, assign) BOOL useBuiltInAlphaTransformerAndBackdropScaleAdjustmentIfNecessary;
- (void)setBlurEnabled:(BOOL)enabled;
@end

@interface UIView (IOS18PrivateMaterial)
- (void)_setBackground:(id)background;
- (id)_background;
- (void)_setContinuousCornerRadius:(CGFloat)radius;
- (CGFloat)_continuousCornerRadius;
@end

@interface UITraitCollection (IOS18SBHMaterial)
+ (UIUserInterfaceStyle)sbh_materialUserInterfaceStyleFromTraitCollection:(UITraitCollection *)traitCollection;
@end

struct IOS18IconImageInfo {
    CGSize size;
    double scale;
    double continuousCornerRadius;
};

// Shared structured English logging (zero cost when diagnostic logging is disabled)
extern void IOS18LogStructured(AGLogLevel level, const char *module, NSString *line);
extern void IOS18DebugLog(NSString *line);

#define AGLogInfo(mod, fmt, ...) do { \
    if (IOS18FeatOn(IOS18FeatDebugLog)) { \
        IOS18LogStructured(AGLogLevelInfo, (mod), [NSString stringWithFormat:(fmt), ##__VA_ARGS__]); \
    } \
} while (0)

#define AGLogWarn(mod, fmt, ...) do { \
    if (IOS18FeatOn(IOS18FeatDebugLog)) { \
        IOS18LogStructured(AGLogLevelWarn, (mod), [NSString stringWithFormat:(fmt), ##__VA_ARGS__]); \
    } \
} while (0)

#define AGLogError(mod, fmt, ...) do { \
    if (IOS18FeatOn(IOS18FeatDebugLog)) { \
        IOS18LogStructured(AGLogLevelError, (mod), [NSString stringWithFormat:(fmt), ##__VA_ARGS__]); \
    } \
} while (0)

// Shared utility functions (defined once in Tweak.x)
extern uint8_t IOS18ClassifyGlassEffect(UIVisualEffect *effect); // 0=none, 1=glass, 2=container
extern BOOL IOS18IsViewGlassObject(id obj);
extern void IOS18ClearViewGlass(UIView *v);
extern void IOS18HideGlassSubviews(UIView *v);
extern void IOS18SetContinuousCornerRadius(UIView *v, CGFloat radius);
extern UIUserInterfaceStyle IOS18MaterialUserInterfaceStyleForView(UIView *view);
extern void IOS18FrostedBackdropInRect(UIView *hostView, CGRect frame, CGFloat cornerRadius, CGFloat whiteAlpha, UIBlurEffectStyle style);
extern void IOS18EnsureFrostedBackdrop(UIView *hostView, CGFloat cornerRadius, CGFloat whiteAlpha, UIBlurEffectStyle style);
extern BOOL IOS18InCC(UIView *view);
extern NSInteger IOS18FixScreenSizeCategory(UIScreen *screen, NSInteger orig);
extern UIColor *IOS18GlassEffectTintColor(UIVisualEffect *effect);
extern UIVisualEffect *IOS18ClassicBlurForGlass(void);

// Idempotent module initializers & cache eviction hooks
extern void IOS18InitIconGlassOff(void);
extern void IOS18InitSpringBoardHome(void);
extern void IOS18UpdateClockBudget(BOOL reduced);
extern void IOS18ReleaseSpringBoardHomeCaches(void);
extern void IOS18InitCoverSheetPoster(void);
extern void IOS18InitSpringBoardCoverSheet(void);
extern void IOS18InitControlCenter(void);
extern void IOS18InitPhoneClassic(void);
extern void IOS18InitCalculatorClassic(void);
extern void IOS18InitSafariClassic(void);
extern void IOS18InitMusicClassic(void);
extern void IOS18InitSpotlightSearch(void);
extern void AGInstallGlassSettings(void);
