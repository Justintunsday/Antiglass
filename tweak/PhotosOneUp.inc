// 22F76 PhotosUIPrivate, PUOneUpViewController 0x1af65ae54:
// refreshed OneUp owns its actions and declines the navigation toolbar.
// Keep navigation/title visibility under the native bars controller.
static BOOL (*AGPhotosOriginalNavigation)(UIViewController *, SEL);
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
    if (!root) return NO;
    // D47 23G90: _PUOneUpView directly hosts a Swift ChromeView.
    // It is not registered under the old Objective-C controller name.
    Class swiftView = objc_lookUpClass("_TtCC15PhotosUIPrivate25OneUpChromeViewController10ChromeView");
    for (UIView *view in root.subviews) {
        if (swiftView && [view isKindOfClass:swiftView] && view.subviews.count &&
            CGRectGetWidth(view.bounds) > 0 && CGRectGetHeight(view.bounds) > 0) return YES;
    }
    if (!chrome) chrome = NSClassFromString(@"PhotosUIPrivate.OneUpChromeViewController");
    if (!chrome) return NO;
    if (AGPhotosFindChrome(viewer, root, chrome, 5)) return YES;
    // In 23G90 a hosted chrome controller can be outside the child array.
    SEL getter = NSSelectorFromString(@"chromeViewController");
    Method method = class_getInstanceMethod(viewer.class, getter);
    char type[16] = {};
    if (!method || method_getNumberOfArguments(method) != 2) return NO;
    method_getReturnType(method, type, sizeof(type));
    if (type[0] != '@') return NO;
    UIViewController *host = ((id (*)(id,SEL))[viewer methodForSelector:getter])(viewer,getter);
    if (![host isKindOfClass:chrome] || ![host isKindOfClass:UIViewController.class]) return NO;
    UIView *content = host.viewIfLoaded;
    return content && root.window && content.window == root.window && content.superview &&
        !host.isMovingFromParentViewController;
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
    SEL title = NSSelectorFromString(@"pu_wantsNavigationBarVisible");
    if (next && next == nav.topViewController && nav.navigationBarHidden &&
        AGMediaBoolGetter(next.class, title) &&
        ((BOOL (*)(id, SEL))[next methodForSelector:title])(next, title))
        [nav setNavigationBarHidden:NO animated:NO];
    SEL wants = NSSelectorFromString(@"pu_wantsToolbarVisible");
    if (next && next == nav.topViewController && nav.toolbarHidden &&
        AGMediaBoolGetter(next.class, wants) &&
        ((BOOL (*)(id, SEL))[next methodForSelector:wants])(next, wants)) {
        [nav setToolbarHidden:NO animated:NO];
    }
}
static BOOL AGPhotosWantsNavigation(UIViewController *viewer, SEL cmd) {
    return AGPhotosOriginalNavigation(viewer, cmd) && !AGPhotosHasEmbeddedChrome(viewer);
}

static BOOL AGPhotosWantsToolbar(UIViewController *viewer, SEL cmd) {
    return AGPhotosOriginalToolbar(viewer, cmd) && !AGPhotosHasEmbeddedChrome(viewer);
}

// 23G90's Swift overlay can place the menu at y=11 inside the status
// area. Move only that overlay, keeping its bottom edge and the photo fixed.
static void (*AGPhotosOriginalLayout)(UIViewController *,SEL);
static void AGPhotosFitOverlay(UIViewController *viewer) {
    UIView *root = viewer.viewIfLoaded;
    UIWindow *window = root.window;
    if (!window || ![NSThread isMainThread]) return;
    Class overlay = objc_lookUpClass("_TtCC15PhotosUIPrivate25OneUpChromeViewController10ChromeView");
    if (!overlay) return;
    for (UIView *view in root.subviews) {
        if (![view isKindOfClass:overlay] || !CGAffineTransformIsIdentity(view.transform)) continue;
        CGRect frame = view.frame;
        if (fabs(CGRectGetMaxY(frame)-CGRectGetMaxY(root.bounds)) > 1 ||
            fabs(frame.size.width-root.bounds.size.width) > 1) continue;
        CGFloat top = [root convertPoint:CGPointMake(0,window.safeAreaInsets.top) fromView:window].y;
        top = MAX(CGRectGetMinY(root.bounds),top);
        if (top > 100 || fabs(frame.origin.y-top) < .5) continue;
        if (frame.origin.y == 0 && top > 0) {
            // Do not add an inset if SwiftUI already respected the safe area.
            BOOL overlaps = NO;
            for (UIView *host in view.subviews) for (UIView *button in host.subviews) {
                if (![NSStringFromClass(button.class) containsString:@"UIKitButtonHost"]) continue;
                CGRect b = [button convertRect:button.bounds toView:root];
                if (CGRectGetMinY(b) < top && CGRectGetMaxY(b)>0) overlaps = YES;
            }
            if (!overlaps) continue;
        }
        frame.size.height = CGRectGetMaxY(frame)-top;
        frame.origin.y = top;
        view.frame = frame;
    }
}
static void AGPhotosLayout(UIViewController *viewer, SEL cmd) {
    AGPhotosOriginalLayout(viewer,cmd);
    AGPhotosFitOverlay(viewer);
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
    AGPhotosFitOverlay(viewer);
    if (IOS18FeatOn(IOS18FeatDebugLog)) {
        IOS18DebugLog([NSString stringWithFormat:@"PU controller %@ nav %@ embedded %d",
            viewer.class, viewer.navigationController.class, AGPhotosHasEmbeddedChrome(viewer)]);
        AGTracePhotoControls(viewer.viewIfLoaded.window, 0);
    }
    // Reconcile a toolbar inherited from the library after push or cancelled pop.
    // Let UINavigationController recalculate its own safe area and bar background.
    UINavigationController *nav = viewer.navigationController;
    if (nav.visibleViewController == viewer && (!nav.toolbarHidden || !nav.navigationBarHidden) &&
        !viewer.presentedViewController && AGPhotosHasEmbeddedChrome(viewer)) {
        __weak UINavigationController *weakNav = nav;
        objc_setAssociatedObject(viewer, &AGPhotosSuppressedBar, ^{ return weakNav; }, OBJC_ASSOCIATION_COPY_NONATOMIC);
        if (!nav.navigationBarHidden) [nav setNavigationBarHidden:YES animated:NO];
        if (!nav.toolbarHidden) [nav setToolbarHidden:YES animated:NO];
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
    SEL nav = NSSelectorFromString(@"pu_wantsNavigationBarVisible");
    if (AGMediaBoolGetter(viewer, nav))
        MSHookMessageEx(viewer, nav, (IMP)AGPhotosWantsNavigation, (IMP *)&AGPhotosOriginalNavigation);
    MSHookMessageEx(viewer, @selector(viewDidLayoutSubviews), (IMP)AGPhotosLayout, (IMP *)&AGPhotosOriginalLayout);
    MSHookMessageEx(viewer, @selector(viewDidDisappear:), (IMP)AGPhotosDidDisappear, (IMP *)&AGPhotosOriginalDisappear);
    MSHookMessageEx(viewer, wants, (IMP)AGPhotosWantsToolbar, (IMP *)&AGPhotosOriginalToolbar);
    MSHookMessageEx(viewer, @selector(viewDidAppear:), (IMP)AGPhotosDidAppear, (IMP *)&AGPhotosOriginalAppear);
}
