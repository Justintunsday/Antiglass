#import <UIKit/UIKit.h>
#import <notify.h>
#include "AGSchema.inc"
#import "Common.h"
#import "SettingsLocalization.h"

#import <substrate.h>
#import <objc/runtime.h>
#import <dlfcn.h>

static NSData *AGChineseStringsData(void) {
    return [NSData dataWithBytesNoCopy:AGChinese length:AGChinese_len freeWhenDone:NO];
}

static NSString *AGBuildSettingsEnglishReport(NSDictionary *values, UIView *view) {
    const AGSystemRuntimeInfo *sys = AGCurrentSystemInfo();
    AGDeviceMetrics dm = AGCurrentDeviceMetricsForView(view);
    uint32_t mask = IOS18MaskFromPrefsDictionary(values, NO);
    BOOL safeMode = AGIsSafeModeFlagPresent() ? YES : NO;
    AGPerformanceProfile prof = IOS18PrefsPerformanceProfile(values);

    NSMutableString *r = [NSMutableString stringWithCapacity:512];
    [r appendFormat:@"Antiglass %@ (%@)\n", kAGDisplayVersionString, kAGPackageVersionString];
    [r appendFormat:@"iOS: %s (%s) | Arch: %s\n", sys->versionString, sys->build, AGRuntimeArchitectureName()];
    [r appendFormat:@"Compatibility Tier: %s (Supported: 26.0.0 - 27.0.1)\n", AGSystemSupportTierName(sys->tier)];
    [r appendFormat:@"Device: %.0fx%.0f pt @%.0fx | FormFactor: %s | Zoomed: %s\n",
                    dm.portraitWidth, dm.portraitHeight, dm.displayScale,
                    AGFormFactorName(AGClassifyDeviceFormFactor(&dm)),
                    dm.isDisplayZoomed ? "Yes" : "No"];
    [r appendFormat:@"RAM: %.1f GiB | MaxFPS: %d Hz | SafeMode: %s\n",
                    (double)dm.physicalMemory / (1024.0 * 1024.0 * 1024.0),
                    dm.maxRefreshRateHz,
                    safeMode ? "Active" : "Inactive"];
    [r appendFormat:@"Performance Profile: %s | LowPower: %s | Mask: 0x%06x\n",
                    AGPerformanceProfileName(prof),
                    [[NSProcessInfo processInfo] isLowPowerModeEnabled] ? "On" : "Off",
                    mask];
    return r;
}

@interface AGSettingsPanel : UITableViewController
@property(nonatomic) BOOL compact;
@property(nonatomic,copy) NSArray *groups;
@property(nonatomic,strong) NSMutableDictionary *values;
@end

@implementation AGSettingsPanel
- (void)reloadPrefsFromDisk {
    self.values = IOS18LoadValidatedPrefs(NULL);
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"AntiGlass";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:AGText(@"Apply") style:UIBarButtonItemStylePlain target:self action:@selector(applyChanges)];
    [self reloadPrefsFromDisk];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 44.0;

    if (self.compact) {
        self.tableView.scrollEnabled = NO;
        self.tableView.backgroundColor = UIColor.clearColor;
        self.tableView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
        self.groups = @[@[@{@"label":@"AntiGlass"},
            @{@"label":@"Classic iOS 18 Look", @"key":@"enabled", @"default":@YES},
            @{@"label":@"Customize Appearance", @"action":@"details"},
            @{@"label":@"Apply and Respring", @"action":@"applyAndRespring"}]];
        return;
    }
    // The embedded schema is constant and the compact panel does not need it.
    static NSArray *groups;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSData *data = [NSData dataWithBytesNoCopy:AGSchema length:AGSchema_len freeWhenDone:NO];
        NSDictionary *schema = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL];
        NSMutableArray *parsed = [NSMutableArray array];
        for (NSDictionary *item in schema[@"items"]) {
            if ([item[@"cell"] isEqual:@"PSGroupCell"]) [parsed addObject:[NSMutableArray array]];
            [parsed.lastObject addObject:item];
        }
        groups = [parsed copy];
    });
    self.groups = groups;
    if (!groups.count) self.title = AGText(@"Couldn’t Load AntiGlass Settings");
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.groups.count; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return [self.groups[s] count]-1; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s { return AGText(self.groups[s][0][@"label"]); }
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (self.compact) return nil;
    if (s == 0) return AGText(@"Changes are saved automatically. Tap “Apply” to restart SpringBoard, then reopen the affected apps. You can still open AntiGlass from Liquid Glass when the master switch is off.");
    return AGText(self.groups[s][0][@"footerText"]);
}

- (NSString *)localizedProfileTitle:(AGPerformanceProfile)profile {
    switch (profile) {
        case AGPerfProfilePerformance: return AGText(@"Performance");
        case AGPerfProfileBalanced:    return AGText(@"Balanced");
        case AGPerfProfileEfficiency:  return AGText(@"Efficiency");
        case AGPerfProfileAutomatic:
        default:                       return AGText(@"Automatic");
    }
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    NSDictionary *item = self.groups[ip.section][ip.row+1];
    NSString *key = item[@"key"];
    NSString *action = item[@"action"];
    NSString *reuse = key ? @"AGSwitch" : @"AGAction";
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:reuse];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuse];
        if (key) {
            UISwitch *toggle = [UISwitch new];
            [toggle addTarget:self action:@selector(change:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = toggle;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        }
    }
    UIListContentConfiguration *label = cell.defaultContentConfiguration;
    label.text = AGText(item[@"label"]);
    label.textProperties.numberOfLines = 0;
    label.secondaryText = nil;
    if (key) {
        UISwitch *toggle = (UISwitch *)cell.accessoryView;
        toggle.accessibilityIdentifier = key;
        toggle.accessibilityLabel = label.text;
        toggle.on = [key isEqual:@"preferSnowBoardIcons"] ? IOS18ExternalIcons(self.values)
            : [self.values[key] ?: item[@"default"] boolValue];
    } else {
        BOOL details = [action isEqual:@"details"];
        cell.accessoryType = details ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
        if ([action isEqual:@"selectPerformanceProfile"]) {
            label.secondaryText = [self localizedProfileTitle:IOS18PrefsPerformanceProfile(self.values)];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else if (!details) {
            label.textProperties.color = UIColor.systemBlueColor;
        }
    }
    cell.contentConfiguration = label;
    return cell;
}

- (void)presentNoticeWithTitle:(NSString *)title message:(NSString *)message {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title
                                                               message:message
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:AGText(@"OK") style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (BOOL)saveValues:(NSMutableDictionary *)next {
    if ([self.values isEqual:next]) return YES;
    if (!IOS18SaveValidatedPrefs(next, YES)) {
        [self presentNoticeWithTitle:AGText(@"Couldn’t Save Settings")
                             message:AGText(@"Check the permissions on the preferences file.")];
        return NO;
    }
    IOS18PostPrefsChange(self.values, next);
    self.values = next;
    return YES;
}

- (void)change:(UISwitch *)sender {
    if (!sender.accessibilityIdentifier.length) return;
    NSMutableDictionary *next = self.values.mutableCopy ?: [NSMutableDictionary dictionary];
    next[sender.accessibilityIdentifier] = @(sender.on);
    if (![self saveValues:next]) sender.on = !sender.on;
}

- (void)applyChanges { [self confirmReset:NO]; }
- (void)confirmReset:(BOOL)reset {
    NSString *title = reset ? AGText(@"Reset All Settings?") : AGText(@"Apply Changes and Respring?");
    NSString *message = reset ? AGText(@"This will replace your current settings with the defaults.")
                              : AGText(@"Save your work before restarting SpringBoard.");
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:message
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:AGText(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [a addAction:[UIAlertAction actionWithTitle:reset ? AGText(@"Reset") : AGText(@"Apply") style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action){
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        if (reset) {
            NSDictionary *previous = [s.values copy] ?: @{};
            if (!IOS18ResetValidatedPrefs(YES)) {
                [s presentNoticeWithTitle:AGText(@"Couldn’t Save Settings")
                                  message:AGText(@"Check the permissions on the preferences file.")];
                return;
            }
            s.values = [NSMutableDictionary dictionary];
            IOS18PostPrefsChange(previous, s.values);
            [s.tableView reloadData];
        } else {
            IOS18ApplyAndRespring(NSEC_PER_SEC / 2);
        }
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)selectPerformanceProfile {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:AGText(@"Performance Profile")
                                                                   message:AGText(@"Choose how aggressively Antiglass caches icons and reduces background rendering work.")
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    for (int i = 0; i <= (int)AGPerfProfileEfficiency; ++i) {
        AGPerformanceProfile prof = (AGPerformanceProfile)i;
        [sheet addAction:[UIAlertAction actionWithTitle:[self localizedProfileTitle:prof]
                                                  style:UIAlertActionStyleDefault
                                                handler:^(__unused UIAlertAction *act) {
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            NSMutableDictionary *next = s.values.mutableCopy ?: [NSMutableDictionary dictionary];
            next[@"performanceProfile"] = @(i);
            if ([s saveValues:next]) [s.tableView reloadData];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:AGText(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)showCompatibilityReport {
    NSString *report = AGBuildSettingsEnglishReport(self.values, self.view);
    UIAlertController *a = [UIAlertController alertControllerWithTitle:AGText(@"Compatibility Report")
                                                               message:report
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:AGText(@"Copy Report")
                                          style:UIAlertActionStyleDefault
                                        handler:^(__unused UIAlertAction *act) {
        [UIPasteboard generalPasteboard].string = report;
    }]];
    [a addAction:[UIAlertAction actionWithTitle:AGText(@"OK") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)exportDiagnosticReport {
    NSString *report = AGBuildSettingsEnglishReport(self.values, self.view);
    [report writeToFile:@"/private/var/tmp/ios18spec-report.txt" atomically:YES encoding:NSUTF8StringEncoding error:nil];
    chmod("/private/var/tmp/ios18spec-report.txt", 0644);
    [UIPasteboard generalPasteboard].string = report;
    [self presentNoticeWithTitle:AGText(@"Report Exported")
                         message:AGText(@"The English diagnostic report was copied to the clipboard and written to /private/var/tmp/ios18spec-report.txt.")];
}

- (void)clearDiagnosticLogs {
    AGClearAllDiagnosticLogs();
    notify_post(kIOS18ClearLogsNotify);
    [self presentNoticeWithTitle:AGText(@"Diagnostic Logs Cleared")
                         message:AGText(@"All Antiglass diagnostic log files have been removed.")];
}

- (void)clearSafeMode {
    AGClearSafeModeState();
    notify_post(kIOS18ResetSafeModeNotify);
    [self presentNoticeWithTitle:AGText(@"Safe Mode State Cleared")
                         message:AGText(@"Restart SpringBoard to resume normal operation.")];
}

- (void)releaseUnusedCaches {
    IOS18ReleaseUnusedCaches();
    [self presentNoticeWithTitle:AGText(@"Unused Caches Released")
                         message:AGText(@"Rebuildable icon and UI caches have been cleared.")];
}

- (void)resetCompatibilitySettings {
    NSMutableDictionary *next = self.values.mutableCopy ?: [NSMutableDictionary dictionary];
    for (NSString *k in @[@"autoAdaptation", @"safeModeEnabled", @"performanceProfile",
                          @"followLowPowerMode", @"adaptiveCacheBudget", @"excludedBundleIDs"]) {
        [next removeObjectForKey:k];
    }
    if ([self saveValues:next]) {
        [self.tableView reloadData];
        [self presentNoticeWithTitle:AGText(@"Compatibility Settings Reset")
                             message:AGText(@"Compatibility and performance preferences were restored to defaults.")];
    }
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSString *action = self.groups[ip.section][ip.row+1][@"action"];
    if ([action isEqual:@"details"]) {
        AGSettingsPanel *detail = [[AGSettingsPanel alloc] initWithStyle:UITableViewStyleInsetGrouped];
        [self.parentViewController.navigationController pushViewController:detail animated:YES];
        return;
    }
    if ([action isEqual:@"applyAndRespring"]) [self applyChanges];
    else if ([action isEqual:@"resetAllDefaults"]) [self confirmReset:YES];
    else if ([action isEqual:@"purgeIconCaches"]) IOS18RefreshIconCaches();
    else if ([action isEqual:@"selectPerformanceProfile"]) [self selectPerformanceProfile];
    else if ([action isEqual:@"showCompatibilityReport"]) [self showCompatibilityReport];
    else if ([action isEqual:@"exportDiagnosticReport"]) [self exportDiagnosticReport];
    else if ([action isEqual:@"clearDiagnosticLogs"]) [self clearDiagnosticLogs];
    else if ([action isEqual:@"clearSafeMode"]) [self clearSafeMode];
    else if ([action isEqual:@"releaseUnusedCaches"]) [self releaseUnusedCaches];
    else if ([action isEqual:@"resetCompatibilitySettings"]) [self resetCompatibilitySettings];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadPrefsFromDisk];
    [self.tableView reloadData];
}
@end

static UITableView *AGFindTable(UIView *view) {
    if ([view isKindOfClass:UITableView.class]) return (UITableView *)view;
    for (UIView *child in view.subviews) {
        UITableView *result = AGFindTable(child);
        if (result) return result;
    }
    return nil;
}

static char AGPanelKey;
static char AGPrevFooterKey;
static char AGLastFooterWidthKey;
static char AGLastFooterHeightKey;
static void (*AGOriginalLayout)(UIViewController *, SEL);

static void AGUpdateGlassFooterLayout(UIViewController *owner, UITableView *table, AGSettingsPanel *panel) {
    CGFloat width = CGRectGetWidth(table.bounds);
    if (width < 1.0) return;

    UIView *previous = objc_getAssociatedObject(owner, &AGPrevFooterKey);
    CGFloat prevHeight = previous ? CGRectGetHeight(previous.frame) : 0.0;

    // Measure compact panel dynamically for Dynamic Type, Display Zoom, and small screens.
    if (fabs(CGRectGetWidth(panel.view.frame) - width) >= 0.5) {
        panel.view.frame = CGRectMake(0, prevHeight, width, MAX(180.0, CGRectGetHeight(panel.view.frame)));
    }
    [panel.tableView layoutIfNeeded];
    CGFloat contentH = ceil(panel.tableView.contentSize.height);
    if (!isfinite(contentH) || contentH < 120.0) contentH = 200.0;
    CGFloat totalH = prevHeight + contentH + 12.0;

    CGFloat lastW = [objc_getAssociatedObject(owner, &AGLastFooterWidthKey) doubleValue];
    CGFloat lastH = [objc_getAssociatedObject(owner, &AGLastFooterHeightKey) doubleValue];
    if (fabs(lastW - width) < 0.5 && fabs(lastH - totalH) < 0.5 && table.tableFooterView != nil) {
        return;
    }

    UIView *footer = table.tableFooterView;
    if (!footer || panel.view.superview != footer) {
        footer = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, totalH)];
        if (previous) [footer addSubview:previous];
        [footer addSubview:panel.view];
    } else {
        footer.frame = CGRectMake(0, 0, width, totalH);
    }
    if (previous) {
        previous.frame = CGRectMake(0, 0, width, prevHeight);
    }
    panel.view.frame = CGRectMake(0, prevHeight, width, contentH + 12.0);
    panel.view.autoresizingMask = UIViewAutoresizingFlexibleWidth;

    objc_setAssociatedObject(owner, &AGLastFooterWidthKey, @(width), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(owner, &AGLastFooterHeightKey, @(totalH), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    table.tableFooterView = footer;
}

static void AGGlassLayout(UIViewController *owner, SEL cmd) {
    if (AGOriginalLayout) AGOriginalLayout(owner, cmd);
    if (!owner.isViewLoaded) return;
    UITableView *table = AGFindTable(owner.view);
    if (!table || CGRectGetWidth(table.bounds) < 1.0) return;

    AGSettingsPanel *panel = objc_getAssociatedObject(owner, &AGPanelKey);
    if (!panel) {
        panel = [[AGSettingsPanel alloc] initWithStyle:UITableViewStyleInsetGrouped];
        panel.compact = YES;
        objc_setAssociatedObject(owner, &AGPanelKey, panel, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (table.tableFooterView) {
            objc_setAssociatedObject(owner, &AGPrevFooterKey, table.tableFooterView, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [owner addChildViewController:panel];
        [panel didMoveToParentViewController:owner];
    }
    AGUpdateGlassFooterLayout(owner, table, panel);
}

void AGInstallGlassSettings(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            Class cls = NSClassFromString(@"DBSLiquidGlassController");
            if (!cls) {
                dlopen("/System/Library/PrivateFrameworks/Settings/DisplayAndBrightnessSettings.framework/DisplayAndBrightnessSettings", RTLD_LAZY | RTLD_LOCAL);
                cls = NSClassFromString(@"DBSLiquidGlassController");
            }
            if ([cls isSubclassOfClass:UIViewController.class]) {
                MSHookMessageEx(cls, @selector(viewDidLayoutSubviews), (IMP)AGGlassLayout, (IMP *)&AGOriginalLayout);
            }
        });
    });
}
