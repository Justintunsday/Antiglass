#import <UIKit/UIKit.h>
#import <notify.h>
#include "AGSchema.inc"
#import "Prefs.h"
#import "SettingsLocalization.h"

#import <substrate.h>
#import <objc/runtime.h>
#import <dlfcn.h>

static NSData *AGChineseStringsData(void) {
    return [NSData dataWithBytesNoCopy:AGChinese length:AGChinese_len freeWhenDone:NO];
}

// PreferenceLoader's libprefs category is optional on the host Settings
// implementation. Use its normal registration only for our own panel.
@protocol AGPanelRegistration <NSObject>
- (NSArray *)specifiersFromEntry:(NSDictionary *)entry
 sourcePreferenceLoaderBundlePath:(NSString *)directory title:(NSString *)title;
@end

static UIViewController *AGRegisteredPanel(void) {
    NSString *registration = @"/var/jb/Library/PreferenceLoader/Preferences/AntiglassPrefs.plist";
    NSString *path = @"/var/jb/Library/PreferenceBundles/AntiglassPrefs.bundle";
    NSDictionary *record = [NSDictionary dictionaryWithContentsOfFile:registration];
    NSDictionary *entry = record[@"entry"];
    if (![entry isKindOfClass:NSDictionary.class] ||
        ![entry[@"bundle"] isEqual:@"AntiglassPrefs"] ||
        ![entry[@"cell"] isEqual:@"PSLinkCell"] ||
        ![entry[@"detail"] isEqual:@"AntiglassRootListController"]) return nil;
    NSBundle *bundle = [NSBundle bundleWithPath:path];
    if (![bundle.bundleIdentifier isEqual:@"com.ios18spec.classicui.prefs"]) return nil;
    id<AGPanelRegistration> loader = [NSClassFromString(@"PSListController") new];
    if (![loader respondsToSelector:@selector(specifiersFromEntry:sourcePreferenceLoaderBundlePath:title:)]) return nil;
    NSMutableDictionary *link = [entry mutableCopy];
    link[@"bundlePath"] = path;
    NSArray *specs = [loader specifiersFromEntry:link
               sourcePreferenceLoaderBundlePath:registration.stringByDeletingLastPathComponent
                                          title:@"AntiglassPrefs"];
    if (!specs.count || ![bundle load]) return nil;
    Class cls = bundle.principalClass;
    if (![NSStringFromClass(cls) isEqual:entry[@"detail"]] ||
        ![cls isSubclassOfClass:NSClassFromString(@"PSListController")]) return nil;
    UIViewController *controller = [[cls alloc] init];
    controller.title = @"AntiGlass · PreferenceLoader";
    return controller;
}

@interface AGSettingsPanel : UITableViewController
@property(nonatomic) BOOL compact;
@property(nonatomic,copy) NSArray *groups;
@property(nonatomic,strong) NSMutableDictionary *values;
@end

@implementation AGSettingsPanel
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"AntiGlass";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:AGText(@"Apply") style:UIBarButtonItemStylePlain target:self action:@selector(applyChanges)];
    self.values = [NSMutableDictionary dictionaryWithContentsOfFile:kIOS18PrefsCanonicalPath] ?:
                  [NSMutableDictionary dictionaryWithContentsOfFile:kIOS18PrefsMirrorPath] ?: [NSMutableDictionary dictionary];
    if (self.compact) {
        self.tableView.scrollEnabled = NO;
        self.tableView.backgroundColor = UIColor.clearColor;
        self.tableView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
        self.tableView.rowHeight = 48;
        self.tableView.estimatedRowHeight = 0;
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
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    NSDictionary *item = self.groups[ip.section][ip.row+1];
    NSString *key = item[@"key"];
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
    if (key) {
        UISwitch *toggle = (UISwitch *)cell.accessoryView;
        toggle.accessibilityIdentifier = key;
        toggle.accessibilityLabel = label.text;
        toggle.on = [self.values[key] ?: item[@"default"] boolValue];
    } else {
        BOOL details = [item[@"action"] isEqual:@"details"];
        cell.accessoryType = details ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
        if (!details) label.textProperties.color = UIColor.systemBlueColor;
    }
    cell.contentConfiguration = label;
    return cell;
}
- (BOOL)saveValues:(NSMutableDictionary *)next {
    if ([self.values isEqual:next]) return YES;
    NSData *data = IOS18SerializePrefs(next);
    BOOL saved = data.length && [data writeToFile:kIOS18PrefsCanonicalPath atomically:YES];
    // A mirror-only save is valid only if there is no older canonical copy.
    BOOL mirrored = (saved || ![[NSFileManager defaultManager] fileExistsAtPath:kIOS18PrefsCanonicalPath])
        && IOS18WritePrefsMirror(data, kIOS18PrefsMirrorPath);
    if (!saved && !mirrored) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:AGText(@"Couldn’t Save Settings")
                                                                   message:AGText(@"Check the permissions on the preferences file.")
                                                            preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:AGText(@"OK") style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
        return NO;
    }
    IOS18PostPrefsChange(self.values, next);
    self.values = next;
    return YES;
}
- (void)change:(UISwitch *)sender {
    NSMutableDictionary *next = self.values.mutableCopy;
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
    [a addAction:[UIAlertAction actionWithTitle:reset ? AGText(@"Reset") : AGText(@"Apply") style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action){
        if (reset) {
            NSMutableDictionary *next = self.values.mutableCopy;
            for (NSArray *group in self.groups)
                for (NSDictionary *item in group)
                    if (item[@"key"]) [next removeObjectForKey:item[@"key"]];
            if ([self saveValues:next]) [self.tableView reloadData];
        } else {
            IOS18ApplyAndRespring(NSEC_PER_SEC / 2);
        }
    }]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSString *action = self.groups[ip.section][ip.row+1][@"action"];
    if ([action isEqual:@"details"]) {
        UIViewController *detail = AGRegisteredPanel();
        if (!detail) detail = [[AGSettingsPanel alloc] initWithStyle:UITableViewStyleInsetGrouped];
        [self.parentViewController.navigationController pushViewController:detail animated:YES];
        return;
    }
    if ([action isEqual:@"applyAndRespring"]) [self applyChanges];
    if ([action isEqual:@"resetAllDefaults"]) [self confirmReset:YES];
    if ([action isEqual:@"purgeIconCaches"]) {
        IOS18RefreshIconCaches();
    }
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (self.compact) {
        self.values = [NSMutableDictionary dictionaryWithContentsOfFile:kIOS18PrefsCanonicalPath] ?:
                      [NSMutableDictionary dictionaryWithContentsOfFile:kIOS18PrefsMirrorPath] ?: [NSMutableDictionary dictionary];
        [self.tableView reloadData];
    }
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
static void (*AGOriginalLayout)(UIViewController *, SEL);
static void AGGlassLayout(UIViewController *owner, SEL cmd) {
    AGOriginalLayout(owner, cmd);
    if (!owner.isViewLoaded || objc_getAssociatedObject(owner, &AGPanelKey)) return;
    UITableView *table = AGFindTable(owner.view);
    if (!table || CGRectGetWidth(table.bounds) < 1) return;
    AGSettingsPanel *panel = [[AGSettingsPanel alloc] initWithStyle:UITableViewStyleInsetGrouped];
    panel.compact = YES;
    objc_setAssociatedObject(owner, &AGPanelKey, panel, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [owner addChildViewController:panel];
    UIView *previous = table.tableFooterView;
    CGFloat offset = CGRectGetHeight(previous.frame);
    CGFloat width = CGRectGetWidth(table.bounds);
    UIView *footer = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, offset+220)];
    if (previous) [footer addSubview:previous];
    panel.view.frame = CGRectMake(0, offset, width, 220);
    panel.view.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [footer addSubview:panel.view];
    table.tableFooterView = footer;
    [panel didMoveToParentViewController:owner];
}

void AGInstallGlassSettings(void) {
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
}
