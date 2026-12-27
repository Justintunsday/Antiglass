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

@interface PSSpecifier : NSObject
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
    }
    return _specifiers;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"注销"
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
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"注销主屏幕（Respring）"
                                                                message:@"将应用当前 antiglass 设置并重启主屏幕。"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"立即注销"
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
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"已发送图标缓存刷新"
                                                                message:@"已通知 iconservicesagent 与主屏幕重建图标缓存。如部分界面仍显示旧缓存，可点击「应用更改并注销主屏幕」。"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)resetAllDefaults {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"恢复全部默认设置？"
                                                                message:@"所有还原开关将恢复为默认开启，高级/诊断开关恢复为关闭。"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [ac addAction:[UIAlertAction actionWithTitle:@"恢复默认"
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
        UIAlertController *done = [UIAlertController alertControllerWithTitle:@"已恢复默认设置"
                                                                      message:@"是否立即注销主屏幕使所有默认项生效？"
                                                               preferredStyle:UIAlertControllerStyleAlert];
        [done addAction:[UIAlertAction actionWithTitle:@"稍后" style:UIAlertActionStyleCancel handler:nil]];
        [done addAction:[UIAlertAction actionWithTitle:@"立即注销"
                                                 style:UIAlertActionStyleDefault
                                               handler:^(__unused UIAlertAction *a2) {
            IOS18ApplyAndRespring(NSEC_PER_SEC / 4);
        }]];
        [s presentViewController:done animated:YES completion:nil];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

@end
