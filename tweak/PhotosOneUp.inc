// 22F76 PhotosUIPrivate, PUOneUpViewController 0x1af65ae54:
// refreshed OneUp owns its actions and declines the navigation toolbar.
// Keep navigation/title visibility under the native bars controller.
static BOOL (*AGPhotosOriginalToolbar)(UIViewController *, SEL);
static void (*AGPhotosOriginalAppear)(UIViewController *, SEL, BOOL);

static void (*AGPhotosOriginalDisappear)(UIViewController *, SEL, BOOL);
static char AGPhotosSuppressedBar;

// Chrome can sit inside an intermediate container. Do not descend into a
// separate navigation stack or take ownership of a presented sheet.
static BOOL AGPhotosFindChrome(UIViewController *parent, UIView *root, Class chrome, NSUInteger depth) {
    if (!depth) return NO;
    for (UIViewController *child in parent.childViewControllers) {
        UIView *view = child.viewIfLoaded;
        if (!view || child.isMovingFromParentViewController ||
            ![view isDescendantOfView:root] || [child isKindOfClass:UINavigationController.class]) continue;
        if ([child isKindOfClass:chrome] ||
            AGPhotosFindChrome(child, root, chrome, depth - 1)) return YES;
    }
    return NO;
}

static BOOL AGPhotosHasEmbeddedChrome(UIViewController *viewer) {
    UIView *root = viewer.viewIfLoaded;
    Class chrome = objc_lookUpClass("PUOneUpChromeViewController");
    if (!root || !chrome) return NO;
    return AGPhotosFindChrome(viewer, root, chrome, 3);
}

// Undo our own override only if the destination explicitly asks for its bar.
// A cancelled interactive pop never reaches viewDidDisappear on the viewer.
static void AGPhotosDidDisappear(UIViewController *viewer, SEL cmd, BOOL animated) {
    AGPhotosOriginalDisappear(viewer, cmd, animated);
    UINavigationController *(^owner)(void) = objc_getAssociatedObject(viewer, &AGPhotosSuppressedBar);
    UINavigationController *nav = owner ? owner() : nil;
    if (!nav || viewer.navigationController == nav) return;
    objc_setAssociatedObject(viewer, &AGPhotosSuppressedBar, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIViewController *next = nav.visibleViewController;
    SEL wants = NSSelectorFromString(@"pu_wantsToolbarVisible");
    if (next && next == nav.topViewController && nav.toolbarHidden &&
        AGMediaBoolGetter(next.class, wants) &&
        ((BOOL (*)(id, SEL))[next methodForSelector:wants])(next, wants)) {
        [nav setToolbarHidden:NO animated:NO];
    }
}
static BOOL AGPhotosWantsToolbar(UIViewController *viewer, SEL cmd) {
    return AGPhotosOriginalToolbar(viewer, cmd) && !AGPhotosHasEmbeddedChrome(viewer);
}

static void AGTracePhotoControls(UIView *v, NSUInteger level) {
    if (!v || v.hidden || v.alpha < .01 || level > 22) return;
    NSString *name = NSStringFromClass(v.class);
    if (level < 5 || [name containsString:@"Bar"] || [name containsString:@"Chrome"] ||
        [name containsString:@"Button"] || [name containsString:@"OneUp"]) {
        IOS18DebugLog([NSString stringWithFormat:@"PU %lu %@ %@", (unsigned long)level,
            name, NSStringFromCGRect([v convertRect:v.bounds toView:v.window])]);
    }
    for (UIView *child in v.subviews) AGTracePhotoControls(child, level + 1);
}

static void AGPhotosDidAppear(UIViewController *viewer, SEL cmd, BOOL animated) {
    AGPhotosOriginalAppear(viewer, cmd, animated);
    if (IOS18FeatOn(IOS18FeatDebugLog)) {
        IOS18DebugLog([NSString stringWithFormat:@"PU controller %@ nav %@ embedded %d",
            viewer.class, viewer.navigationController.class, AGPhotosHasEmbeddedChrome(viewer)]);
        AGTracePhotoControls(viewer.viewIfLoaded.window, 0);
    }
    // Reconcile a toolbar inherited from the library after push or cancelled pop.
    // Let UINavigationController recalculate its own safe area and bar background.
    UINavigationController *nav = viewer.navigationController;
    if (nav.visibleViewController == viewer && !nav.toolbarHidden &&
        !viewer.presentedViewController && AGPhotosHasEmbeddedChrome(viewer)) {
        __weak UINavigationController *weakNav = nav;
        objc_setAssociatedObject(viewer, &AGPhotosSuppressedBar, ^{ return weakNav; }, OBJC_ASSOCIATION_COPY_NONATOMIC);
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
    MSHookMessageEx(viewer, @selector(viewDidDisappear:), (IMP)AGPhotosDidDisappear, (IMP *)&AGPhotosOriginalDisappear);
    MSHookMessageEx(viewer, wants, (IMP)AGPhotosWantsToolbar, (IMP *)&AGPhotosOriginalToolbar);
    MSHookMessageEx(viewer, @selector(viewDidAppear:), (IMP)AGPhotosDidAppear, (IMP *)&AGPhotosOriginalAppear);
}
