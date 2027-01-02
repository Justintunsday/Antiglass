// 23G90 main applications only. Keep each scene's navigation decisions stable
// until process exit, including while settings change during an active capture.
#import "Common.h"
#import <substrate.h>
#import <sys/sysctl.h>
#import <string.h>

static BOOL AGMediaEnabled(__unused id receiver, __unused SEL cmd) { return YES; }
static BOOL AGMediaDisabled(__unused id receiver, __unused SEL cmd) { return NO; }

static BOOL AGMediaBoolGetter(Class cls, SEL sel) {
    Method method = cls ? class_getInstanceMethod(cls, sel) : NULL;
    if (!method || method_getNumberOfArguments(method) != 2) return NO;
    char type[8] = {};
    method_getReturnType(method, type, sizeof(type));
    return !strcmp(type, @encode(BOOL));
}

static void AGMediaOverride(Class cls, SEL sel, BOOL value) {
    if (AGMediaBoolGetter(cls, sel)) {
        MSHookMessageEx(cls, sel, value ? (IMP)AGMediaEnabled : (IMP)AGMediaDisabled, NULL);
    }
}

#include "PhotosOneUp.inc"

// The 23G90 library style guide requests white selected text even when
// UIKit compatibility renders a white thumb. Preserve fonts and other states.
static void (*AGOriginalZoomSegments)(UIView *, SEL);
static void AGRefreshZoomSegments(UIView *owner, SEL cmd) {
    AGOriginalZoomSegments(owner, cmd);
    Class segment = objc_lookUpClass("PXCuratedLibraryZoomLevelSegmentedControl");
    if (![segment isSubclassOfClass:UISegmentedControl.class]) return;
    for (UIView *v in owner.subviews) {
        if (![v isKindOfClass:segment]) continue;
        UISegmentedControl *levels = (UISegmentedControl *)v;
        NSMutableDictionary *attrs = [[levels titleTextAttributesForState:UIControlStateSelected] mutableCopy];
        if (!attrs) attrs = [NSMutableDictionary dictionary];
        attrs[NSForegroundColorAttributeName] = UIColor.blackColor;
        levels.selectedSegmentTintColor = UIColor.whiteColor;
        [levels setTitleTextAttributes:attrs forState:UIControlStateSelected];
    }
}

static void AGInstallPhotos(void) {
    Class settings = objc_lookUpClass("PXLemonadeSettings");
    Class scene = objc_lookUpClass("PhotosWindowSceneDelegate");
    // setupAppUI, activation, navigation and menu building read the same setting.
    // Hiding the tab bar alone would strand users on the selected tab.
    if (!scene || !AGMediaBoolGetter(settings, @selector(enableTabs)) ||
        !class_getInstanceMethod(scene, @selector(setupAppUI)) ||
        !class_getInstanceMethod(scene, @selector(_ensureLemonadeRootViewControllerExists)) ||
        !class_getInstanceMethod(scene, @selector(_ensureTabbedLibraryViewControllerExists))) {
        IOS18DebugLog(@"Photos: incompatible scene or settings, retaining system navigation");
        return;
    }
    AGMediaOverride(settings, @selector(enableTabs), NO);
    AGInstallOneUpChrome();
    Class levels = objc_lookUpClass("PXCuratedLibraryZoomLevelControl");
    SEL refresh = NSSelectorFromString(@"_updateSegmentedControl");
    Method m = levels ? class_getInstanceMethod(levels, refresh) : NULL;
    if (m && [levels isSubclassOfClass:UIView.class] && method_getNumberOfArguments(m) == 2 &&
        method_getTypeEncoding(m)[0] == 'v')
        MSHookMessageEx(levels, refresh, (IMP)AGRefreshZoomSegments, (IMP *)&AGOriginalZoomSegments);
    // Keep detail chrome and its view controller on the same native route.
    // Only the library root needs the legacy navigation setting.
    IOS18DebugLog(@"Photos: selected the single-library route");
}

static void AGInstallCamera(void) {
    Class prefs = objc_lookUpClass("CAMUserPreferences");
    if (!AGMediaBoolGetter(prefs, @selector(classicModeSwitchingEnabled))) {
        IOS18DebugLog(@"Camera: missing classic mode preference, retaining system controls");
        return;
    }
    AGMediaOverride(prefs, @selector(classicModeSwitchingEnabled), YES);
    AGMediaOverride(prefs, @selector(alwaysShowFlashIndicator), YES);
    AGMediaOverride(prefs, @selector(alwaysShowLivePhotoIndicator), YES);
    IOS18InstallCameraDial();
    AGMediaOverride(object_getClass(prefs), @selector(shutterPauseResumeButtonGlassEnabled), NO);
    AGMediaOverride(object_getClass(prefs), @selector(shutterStillDuringVideoButtonGlassEnabled), NO);
    IOS18DebugLog(@"Camera: selected classic mode switching and flat video buttons");
}

void IOS18InitMediaApps(IOS18ProcessKind kind, uint32_t initialMask) {
    BOOL photos = kind == IOS18ProcPhotos && (initialMask & IOS18FeatAppPhotos);
    BOOL camera = kind == IOS18ProcCamera && (initialMask & IOS18FeatAppCamera);
    if (!photos && !camera) return;
    char build[64] = {};
    size_t length = sizeof(build);
    if (sysctlbyname("kern.osversion", build, &length, NULL, 0) ||
        length != sizeof("23G90") || memcmp(build, "23G90", sizeof("23G90")) ||
        UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone) {
        IOS18DebugLog(@"Media controls: expected an iPhone running 23G90");
        return;
    }
    if (photos) AGInstallPhotos();
    if (camera) AGInstallCamera();
}
