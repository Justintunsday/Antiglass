//
// AntiglassRootListController.m — Native PreferenceLoader panel for antiglass.
// Shares unified validated persistence (Prefs.h) and bilingual localization
// (SettingsLocalization.h) with the embedded Liquid Glass Settings panel.
//

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <notify.h>
#import <sys/stat.h>
#import "../Prefs.h"
#import "../SettingsLocalization.h"
#import "../Compatibility/AGCompatibility.h"

@interface PSSpecifier : NSObject
@property(nonatomic, copy) NSString *name;
- (void)setProperty:(id)property forKey:(NSString *)key;
- (id)propertyForKey:(NSString *)key;
@end

@interface PSListController : UIViewController {
    NSArray *_specifiers;
}
- (NSArray *)loadSpecifiersFromPlistName:(NSString *)name target:(id)target;
- (void)reloadSpecifiers;
- (id)readPreferenceValue:(PSSpecifier *)specifier;
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier;
@end

@interface AntiglassRootListController : PSListController
@end

static NSData *AGChineseStringsData(void) {
    NSBundle *bundle = [NSBundle bundleForClass:AntiglassRootListController.class];
    NSURL *url = [bundle URLForResource:@"Antiglass" withExtension:@"strings"
                          subdirectory:nil localization:@"zh-Hans"];
    return url ? [NSData dataWithContentsOfURL:url] : nil;
}

static NSString *AGBuildPrefsEnglishReport(NSDictionary *values, UIView *view) {
    const AGSystemRuntimeInfo *sys = AGCurrentSystemInfo();
    AGDeviceMetrics dm = AGCurrentDeviceMetricsForView(view);
    uint32_t mask = IOS18MaskFromPrefsDictionary(values, NO);
    BOOL safeMode = AGIsSafeModeFlagPresent() ? YES : NO;
    AGPerformanceProfile prof = IOS18PrefsPerformanceProfile(values);

    NSMutableString *r = [NSMutableString stringWithCapacity:512];
    [r appendString:@"Antiglass v0.1.2 Beta (1:0.1.2~beta1)\n"];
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

@implementation AntiglassRootListController {
    NSMutableDictionary<NSString *, id> *_prefs;
}

- (NSMutableDictionary<NSString *, id> *)_loadPrefsDict {
    return IOS18LoadValidatedPrefs(NULL);
}

- (void)_presentNoticeWithTitle:(NSString *)title message:(NSString *)message {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title
                                                                message:message
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:AGText(@"OK") style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (BOOL)_savePrefsDict:(NSMutableDictionary<NSString *, id> *)next {
    if ([_prefs isEqual:next]) return YES;
    if (!IOS18SaveValidatedPrefs(next, YES)) {
        [self _presentNoticeWithTitle:AGText(@"Couldn’t Save Settings")
                              message:AGText(@"Check the permissions on the preferences file.")];
        return NO;
    }
    IOS18PostPrefsChange(_prefs ?: @{}, next);
    _prefs = next;
    return YES;
}

- (NSArray *)specifiers {
    if (!_specifiers) {
        _prefs = [self _loadPrefsDict];
        _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
        if (AGSettingsTable()) {
            for (PSSpecifier *specifier in _specifiers) {
                if (specifier.name.length) specifier.name = AGText(specifier.name);
                NSString *footer = [specifier propertyForKey:@"footerText"];
                if (footer.length) [specifier setProperty:AGText(footer) forKey:@"footerText"];
            }
        }
    }
    return _specifiers;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:AGText(@"Respring")
                                         style:UIBarButtonItemStylePlain
                                        target:self
                                        action:@selector(confirmRespring)];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    NSMutableDictionary *latest = [self _loadPrefsDict];
    if (_prefs && ![_prefs isEqual:latest]) {
        _prefs = latest;
        [self reloadSpecifiers];
    } else if (!_prefs) {
        _prefs = latest;
    }
}

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    if (!_prefs) _prefs = [self _loadPrefsDict];
    NSString *key = [specifier propertyForKey:@"key"];
    if ([key isEqual:@"preferSnowBoardIcons"]) return @(IOS18ExternalIcons(_prefs));
    if (key.length && _prefs[key] != nil) {
        return _prefs[key];
    }
    return [specifier propertyForKey:@"default"];
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    if (!_prefs) _prefs = [self _loadPrefsDict];
    NSString *key = [specifier propertyForKey:@"key"];
    if (!key.length) return;

    if ((_prefs[key] == value) || [_prefs[key] isEqual:value]) return;
    NSMutableDictionary *next = _prefs.mutableCopy ?: [NSMutableDictionary dictionary];
    if (value) next[key] = value;
    else [next removeObjectForKey:key];

    if (![self _savePrefsDict:next]) {
        // Revert UI control state on persistence failure so switches never misreport saved state.
        [self reloadSpecifiers];
    }
}

- (NSString *)_localizedProfileTitle:(AGPerformanceProfile)profile {
    switch (profile) {
        case AGPerfProfilePerformance: return AGText(@"Performance");
        case AGPerfProfileBalanced:    return AGText(@"Balanced");
        case AGPerfProfileEfficiency:  return AGText(@"Efficiency");
        case AGPerfProfileAutomatic:
        default:                       return AGText(@"Automatic");
    }
}

- (void)selectPerformanceProfile {
    if (!_prefs) _prefs = [self _loadPrefsDict];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:AGText(@"Performance Profile")
                                                                   message:AGText(@"Choose how aggressively Antiglass caches icons and reduces background rendering work.")
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    for (int i = 0; i <= (int)AGPerfProfileEfficiency; ++i) {
        AGPerformanceProfile prof = (AGPerformanceProfile)i;
        [sheet addAction:[UIAlertAction actionWithTitle:[self _localizedProfileTitle:prof]
                                                  style:UIAlertActionStyleDefault
                                                handler:^(__unused UIAlertAction *act) {
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            NSMutableDictionary *next = s->_prefs.mutableCopy ?: [NSMutableDictionary dictionary];
            next[@"performanceProfile"] = @(i);
            [s _savePrefsDict:next];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:AGText(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)showCompatibilityReport {
    if (!_prefs) _prefs = [self _loadPrefsDict];
    NSString *report = AGBuildPrefsEnglishReport(_prefs, self.view);
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:AGText(@"Compatibility Report")
                                                                message:report
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:AGText(@"Copy Report")
                                           style:UIAlertActionStyleDefault
                                         handler:^(__unused UIAlertAction *act) {
        [UIPasteboard generalPasteboard].string = report;
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:AGText(@"OK") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)exportDiagnosticReport {
    if (!_prefs) _prefs = [self _loadPrefsDict];
    NSString *report = AGBuildPrefsEnglishReport(_prefs, self.view);
    [report writeToFile:@"/private/var/tmp/ios18spec-report.txt" atomically:YES encoding:NSUTF8StringEncoding error:nil];
    chmod("/private/var/tmp/ios18spec-report.txt", 0644);
    [UIPasteboard generalPasteboard].string = report;
    [self _presentNoticeWithTitle:AGText(@"Report Exported")
                          message:AGText(@"The English diagnostic report was copied to the clipboard and written to /private/var/tmp/ios18spec-report.txt.")];
}

- (void)clearDiagnosticLogs {
    AGClearAllDiagnosticLogs();
    notify_post(kIOS18ClearLogsNotify);
    [self _presentNoticeWithTitle:AGText(@"Diagnostic Logs Cleared")
                          message:AGText(@"All Antiglass diagnostic log files have been removed.")];
}

- (void)clearSafeMode {
    AGClearSafeModeState();
    notify_post(kIOS18ResetSafeModeNotify);
    [self _presentNoticeWithTitle:AGText(@"Safe Mode State Cleared")
                          message:AGText(@"Restart SpringBoard to resume normal operation.")];
}

- (void)releaseUnusedCaches {
    IOS18ReleaseUnusedCaches();
    [self _presentNoticeWithTitle:AGText(@"Unused Caches Released")
                          message:AGText(@"Rebuildable icon and UI caches have been cleared.")];
}

- (void)resetCompatibilitySettings {
    if (!_prefs) _prefs = [self _loadPrefsDict];
    NSMutableDictionary *next = _prefs.mutableCopy ?: [NSMutableDictionary dictionary];
    for (NSString *k in @[@"autoAdaptation", @"safeModeEnabled", @"performanceProfile",
                          @"followLowPowerMode", @"adaptiveCacheBudget", @"excludedBundleIDs"]) {
        [next removeObjectForKey:k];
    }
    if ([self _savePrefsDict:next]) {
        [self reloadSpecifiers];
        [self _presentNoticeWithTitle:AGText(@"Compatibility Settings Reset")
                              message:AGText(@"Compatibility and performance preferences were restored to defaults.")];
    }
}

- (void)confirmRespring {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:AGText(@"Respring?")
                                                                message:AGText(@"This will apply your antiglass settings and restart SpringBoard.")
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:AGText(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:AGText(@"Respring Now")
                                           style:UIAlertActionStyleDestructive
                                         handler:^(__unused UIAlertAction *action) {
        IOS18ApplyAndRespring(NSEC_PER_SEC / 4);
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)applyAndRespring {
    IOS18ApplyAndRespring(NSEC_PER_SEC / 4);
}

- (void)purgeIconCaches {
    IOS18RefreshIconCaches();
    [self _presentNoticeWithTitle:AGText(@"Icon Cache Refresh Requested")
                          message:AGText(@"The icon service and SpringBoard have been asked to rebuild the icon cache. If you still see old icons, tap “Apply Changes and Respring”.")];
}

- (void)resetAllDefaults {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:AGText(@"Reset All Settings?")
                                                                message:AGText(@"This will turn on all restoration options and turn off advanced options and diagnostics.")
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:AGText(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [ac addAction:[UIAlertAction actionWithTitle:AGText(@"Reset to Defaults")
                                           style:UIAlertActionStyleDestructive
                                         handler:^(__unused UIAlertAction *action) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        NSDictionary *previous = [s->_prefs copy] ?: [s _loadPrefsDict];
        if (!IOS18ResetValidatedPrefs(YES)) {
            [s _presentNoticeWithTitle:AGText(@"Couldn’t Save Settings")
                               message:AGText(@"Check the permissions on the preferences file.")];
            return;
        }
        s->_prefs = [NSMutableDictionary dictionary];
        IOS18PostPrefsChange(previous, s->_prefs);
        [s reloadSpecifiers];
        UIAlertController *done = [UIAlertController alertControllerWithTitle:AGText(@"Defaults Restored")
                                                                      message:AGText(@"Restart SpringBoard now to apply all default settings?")
                                                               preferredStyle:UIAlertControllerStyleAlert];
        [done addAction:[UIAlertAction actionWithTitle:AGText(@"Later") style:UIAlertActionStyleCancel handler:nil]];
        [done addAction:[UIAlertAction actionWithTitle:AGText(@"Respring Now")
                                                 style:UIAlertActionStyleDefault
                                               handler:^(__unused UIAlertAction *a2) {
            IOS18ApplyAndRespring(NSEC_PER_SEC / 4);
        }]];
        [s presentViewController:done animated:YES completion:nil];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

@end
