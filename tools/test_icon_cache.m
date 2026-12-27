// macOS: clang -fobjc-arc -framework Foundation tools/test_icon_cache.m -o local_work/test-icon-cache
// All fixtures live in an isolated temporary directory.
#import "../tweak/IconIndex.h"

#define CHECK(condition) do { if (!(condition)) { \
    fprintf(stderr, "Failed on line %d: %s\n", __LINE__, #condition); exit(1); \
} } while (0)

static void checkIndex(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *root = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    NSString *missing = [root stringByAppendingPathComponent:@"missing"];
    NSString *first = [root stringByAppendingPathComponent:@"first"];
    NSString *second = [root stringByAppendingPathComponent:@"second"];
    NSString *dark = [second stringByAppendingPathComponent:@"dark"];
    NSArray *dirs = @[missing, first, second];
    CHECK([fm createDirectoryAtPath:first withIntermediateDirectories:YES attributes:nil error:NULL]);
    CHECK([fm createDirectoryAtPath:dark withIntermediateDirectories:YES attributes:nil error:NULL]);
    // Ignore non-PNG files, empty stems and a dark directory without light icons.
    for (NSString *name in @[@".png", @"foo.png.old", @"metadata.plist"]) {
        CHECK([[NSData data] writeToFile:[first stringByAppendingPathComponent:name] atomically:YES]);
    }
    NSString *lightPath = [second stringByAppendingPathComponent:@"com.example.one.png"];
    NSString *darkPath = [dark stringByAppendingPathComponent:@"com.example.two.png"];
    CHECK([[NSData data] writeToFile:darkPath atomically:YES]);
    CHECK(![IOS18ClassicIconIndex indexForDirectories:dirs]);
    CHECK([[NSData data] writeToFile:lightPath atomically:YES]);
    IOS18ClassicIconIndex *index = [IOS18ClassicIconIndex indexForDirectories:dirs];
    CHECK([index.directory isEqualToString:second]);
    CHECK([index.lightPaths[@"com.example.one"] isEqualToString:lightPath]);
    CHECK([index.darkPaths[@"com.example.two"] isEqualToString:darkPath]);
    CHECK(!index.lightPaths[@"com.example.two"] && !index.darkPaths[@"com.example.one"]);
    CHECK([index.signature hasPrefix:@"1:1:"]);
    // Old lookups remain coherent while a newly probed directory takes priority.
    NSString *preferred = [first stringByAppendingPathComponent:@"com.apple.Preferences.png"];
    CHECK([[NSData data] writeToFile:preferred atomically:YES]);
    CHECK([fm removeItemAtPath:darkPath error:NULL]);
    IOS18ClassicIconIndex *next = [IOS18ClassicIconIndex indexForDirectories:dirs];
    CHECK(next.token && index.token && next.token != index.token);
    CHECK([next.directory isEqualToString:first]);
    CHECK([next.lightPaths[@"com.apple.Preferences"] isEqualToString:preferred]);
    CHECK(!next.lightPaths[@"com.example.one"] && [next.signature hasPrefix:@"1:0:"]);
    CHECK([index.signature hasPrefix:@"1:1:"]);
    CHECK([fm removeItemAtPath:preferred error:NULL]);
    next = [IOS18ClassicIconIndex indexForDirectories:dirs];
    CHECK([next.directory isEqualToString:second] && [next.signature hasPrefix:@"1:0:"]);
    CHECK(!next.darkPaths[@"com.example.two"]);
    CHECK([fm removeItemAtPath:root error:NULL]);
}

int main(void) {
    @autoreleasepool {
        checkIndex();
        puts("Icon index checks passed.");
    }
    return 0;
}
