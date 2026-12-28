//
// AntiglassRootListController.m — Native Settings.app preference panel for antiglass
// Reads/writes canonical /var/mobile/Library/Preferences/com.ios18spec.classicui.plist
// and mirrors to world-readable /private/var/tmp/ios18spec-prefs.plist (0644) so
// Seatbelt-sandboxed iconservicesagent and all apps see changes with zero overhead.
//

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <notify.h>
#import <sys/stat.h>
#import "../Prefs.h"
#import "../SettingsLocalization.h"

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

@implementation AntiglassRootListController {
    NSMutableDictionary<NSString *, id> *_prefs;
}

- (NSMutableDictionary<NSString *, id> *)_loadPrefsDict {
    NSDictionary *disk = [NSDictionary dictionaryWithContentsOfFile:kIOS18PrefsCanonicalPath];
    if (!disk) {
        disk = [NSDictionary dictionaryWithContentsOfFile:kIOS18PrefsMirrorPath];
    }
    return disk ? [disk mutableCopy] : [NSMutableDictionary dictionary];
}

- (void)_persistPrefsDict:(NSDictionary *)dict {
    if (!dict) return;
    NSData *data = IOS18SerializePrefs(dict);
    if (data.length) {
        [data writeToFile:kIOS18PrefsCanonicalPath atomically:YES];
        chmod(kIOS18PrefsCanonicalPath.fileSystemRepresentation, 0644);
    }
    CFPreferencesSetMultiple((__bridge CFDictionaryRef)dict,
                             NULL,
                             (__bridge CFStringRef)kIOS18PrefsDomain,
                             kCFPreferencesCurrentUser,
                             kCFPreferencesAnyHost);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kIOS18PrefsDomain);
    IOS18WritePrefsMirror(data, kIOS18PrefsMirrorPath);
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

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    if (!_prefs) _prefs = [self _loadPrefsDict];
    NSString *key = [specifier propertyForKey:@"key"];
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
    NSMutableDictionary *next = _prefs.mutableCopy;
    if (value) next[key] = value;
    else [next removeObjectForKey:key];
    [self _persistPrefsDict:next];
    IOS18PostPrefsChange(_prefs, next);
    _prefs = next;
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
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:AGText(@"Icon Cache Refresh Requested")
                                                                message:AGText(@"The icon service and SpringBoard have been asked to rebuild the icon cache. If you still see old icons, tap “Apply Changes and Respring”.")
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:AGText(@"OK") style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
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
        NSDictionary *previous = s->_prefs ?: [s _loadPrefsDict];
        s->_prefs = [NSMutableDictionary dictionary];
        [[NSUserDefaults standardUserDefaults] removePersistentDomainForName:kIOS18PrefsDomain];
        CFPreferencesAppSynchronize((__bridge CFStringRef)kIOS18PrefsDomain);
        unlink(kIOS18PrefsCanonicalPath.fileSystemRepresentation);
        unlink(kIOS18PrefsMirrorPath.fileSystemRepresentation);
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
