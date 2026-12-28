// Run from the repository root with Foundation on macOS.
#import "../tweak/SettingsLocalization.h"
#include <assert.h>

static NSData *data;
static NSUInteger reads;

static NSData *AGChineseStringsData(void) {
    reads++;
    return data;
}

int main(void) {
    @autoreleasepool {
        data = [NSData dataWithContentsOfFile:@"tweak/prefs/Resources/zh-Hans.lproj/Antiglass.strings"];
        assert(data.length);
        for (NSString *language in @[@"en", @"en-US", @"fr-FR", @"zhx", @""]) {
            assert(!AGSettingsTableForLanguage(language));
        }
        assert(!AGSettingsTableForLanguage(nil));
        assert(reads == 0);
        for (NSString *language in @[@"zh", @"zh-Hans-CN", @"zh-Hant-TW", @"zh_HK", @"ZH-CN"]) {
            NSDictionary *table = AGSettingsTableForLanguage(language);
            assert([table[@"Apply"] isEqualToString:@"应用"]);
            assert([table[@"Diagnostic Logging"] isEqualToString:@"启用诊断日志"]);
        }
        reads = 0;
        assert(AGText(nil) == nil);
        assert([AGText(@"Missing translation") isEqualToString:@"Missing translation"]);
        assert([AGText(@"Apply") isEqualToString:AGSettingsTable()[@"Apply"] ?: @"Apply"]);
        assert(reads <= 1);
        data = nil;
        assert(!AGSettingsTableForLanguage(@"zh"));
        data = [@"broken data" dataUsingEncoding:NSUTF8StringEncoding];
        assert(!AGSettingsTableForLanguage(@"zh"));
        data = [@"(array)" dataUsingEncoding:NSUTF8StringEncoding];
        assert(!AGSettingsTableForLanguage(@"zh"));
        puts("Settings language selection, cache and fallback checks passed.");
    }
    return 0;
}
