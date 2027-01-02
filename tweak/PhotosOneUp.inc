// 22F76 PhotosUIPrivate, PUOneUpViewController 0x1af65ae54:
// refreshed OneUp owns its actions and declines the navigation toolbar.
// Keep navigation/title visibility under the native bars controller.
static BOOL (*AGPhotosOriginalToolbar)(UIViewController *, SEL);
static void (*AGPhotosOriginalAppear)(UIViewController *, SEL, BOOL);

static BOOL AGPhotosHasEmbeddedChrome(UIViewController *viewer) {
    UIView *root = viewer.viewIfLoaded;
    Class chrome = objc_lookUpClass("PUOneUpChromeViewController");
    if (!root || !chrome) return NO;
    for (UIViewController *child in viewer.childViewControllers) {
        if (![child isKindOfClass:chrome] || child.isMovingFromParentViewController) continue;
        UIView *view = child.viewIfLoaded;
        if (view && [view isDescendantOfView:root]) return YES;
    }
    return NO;
}

static BOOL AGPhotosWantsToolbar(UIViewController *viewer, SEL cmd) {
    return AGPhotosOriginalToolbar(viewer, cmd) && !AGPhotosHasEmbeddedChrome(viewer);
}

static void AGPhotosDidAppear(UIViewController *viewer, SEL cmd, BOOL animated) {
    AGPhotosOriginalAppear(viewer, cmd, animated);
    // Reconcile a toolbar inherited from the library after push or cancelled pop.
    // Let UINavigationController recalculate its own safe area and bar background.
    UINavigationController *nav = viewer.navigationController;
    if (nav.visibleViewController == viewer && !nav.toolbarHidden &&
        !viewer.presentedViewController && AGPhotosHasEmbeddedChrome(viewer)) {
        [nav setToolbarHidden:YES animated:NO];
        IOS18DebugLog(@"Photos: reconciled inherited toolbar after OneUp appearance");
    }
}

static void AGInstallOneUpChrome(void) {
    Class viewer = objc_lookUpClass("PUOneUpViewController");
    SEL wants = NSSelectorFromString(@"pu_wantsToolbarVisible");
    if (!viewer || ![viewer isSubclassOfClass:UIViewController.class] ||
        !AGMediaBoolGetter(viewer, wants)) {
        IOS18DebugLog(@"Photos: OneUp toolbar contract unavailable");
        return;
    }
    MSHookMessageEx(viewer, wants, (IMP)AGPhotosWantsToolbar, (IMP *)&AGPhotosOriginalToolbar);
    MSHookMessageEx(viewer, @selector(viewDidAppear:), (IMP)AGPhotosDidAppear, (IMP *)&AGPhotosOriginalAppear);
}
