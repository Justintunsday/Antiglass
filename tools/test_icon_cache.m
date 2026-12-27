// macOS: clang -fobjc-arc -framework Foundation -framework CoreGraphics tools/test_icon_cache.m -o local_work/test-icon-cache
// All fixtures live in an isolated temporary directory.
#import "../tweak/IconIndex.h"
#import "../tweak/IconRenderKey.h"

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

@interface SampleIcon : NSObject <IOS18ISIconProto>
@property (nonatomic, strong) id digest;
@end
@implementation SampleIcon
@end

@interface SampleDescriptor : NSObject <IOS18ISDescriptorProto>
@property (nonatomic) CGSize size;
@property (nonatomic) double scale;
@property (nonatomic) NSInteger appearance, appearanceVariant;
@property (nonatomic) NSUInteger shape, specialIconOptions, background, badgeOptions;
@property (nonatomic) BOOL drawBorder, shouldApplyMask, templateVariant;
@property (nonatomic, strong) id tintColor;
@end
@implementation SampleDescriptor
@end

@interface SampleTint : NSObject
@end
@implementation SampleTint
- (NSUInteger)hash { return 42; }
@end

static void checkRenderKeys(void) {
    SampleIcon *a = [SampleIcon new], *b = [SampleIcon new];
    a.digest = NSUUID.UUID;
    b.digest = [[NSUUID alloc] initWithUUIDString:[a.digest UUIDString]];
    SampleDescriptor *d = [SampleDescriptor new];
    d.size = CGSizeMake(60, 60);
    d.scale = 3;
    d.shouldApplyMask = YES;
    IOS18IconRenderKey *base = [IOS18IconRenderKey keyForIcon:a descriptor:d];
    IOS18IconRenderKey *match = [IOS18IconRenderKey keyForIcon:b descriptor:d];
    CHECK(base && [base isEqual:match] && base.hash == match.hash);
    NSCache *cache = [NSCache new];
    [cache setObject:@"hit" forKey:base];
    CHECK([[cache objectForKey:match] isEqual:@"hit"]);
    // 60.01 points at 3x needs 181 pixels rather than 180 after rounding up.
    d.size = CGSizeMake(60.01, 60);
    CHECK(![base isEqual:[IOS18IconRenderKey keyForIcon:a descriptor:d]]);
    d.size = CGSizeMake(60, 60.01);
    CHECK(![base isEqual:[IOS18IconRenderKey keyForIcon:a descriptor:d]]);
    d.size = CGSizeMake(60, 60);
    d.scale = 3.01;
    CHECK(![base isEqual:[IOS18IconRenderKey keyForIcon:a descriptor:d]]);
    d.scale = 3;
    for (NSString *key in @[@"appearance", @"appearanceVariant", @"shape", @"drawBorder", @"shouldApplyMask",
                            @"templateVariant", @"specialIconOptions", @"background", @"badgeOptions"]) {
        NSNumber *original = [d valueForKey:key];
        [d setValue:@(!original.boolValue) forKey:key];
        CHECK(![base isEqual:[IOS18IconRenderKey keyForIcon:a descriptor:d]]);
        [d setValue:original forKey:key];
        CHECK([base isEqual:[IOS18IconRenderKey keyForIcon:a descriptor:d]]);
    }
    d.tintColor = [SampleTint new];
    IOS18IconRenderKey *tinted = [IOS18IconRenderKey keyForIcon:a descriptor:d];
    d.tintColor = [SampleTint new];
    IOS18IconRenderKey *otherTint = [IOS18IconRenderKey keyForIcon:a descriptor:d];
    CHECK(tinted.hash == otherTint.hash && ![tinted isEqual:otherTint]);
    d.tintColor = nil;
    NSMutableData *data = [[@"digest" dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
    a.digest = data;
    b.digest = [data copy];
    base = [IOS18IconRenderKey keyForIcon:a descriptor:d];
    [data appendBytes:"!" length:1];
    CHECK([base isEqual:[IOS18IconRenderKey keyForIcon:b descriptor:d]]);
    CHECK(![base isEqual:[IOS18IconRenderKey keyForIcon:a descriptor:d]]);
    a.digest = nil;
    b.digest = nil;
    base = [IOS18IconRenderKey keyForIcon:a descriptor:d];
    CHECK([base isEqual:[IOS18IconRenderKey keyForIcon:a descriptor:d]]);
    CHECK(![base isEqual:[IOS18IconRenderKey keyForIcon:b descriptor:d]]);
    __weak SampleIcon *weakIcon = a;
    a = nil;
    CHECK(!weakIcon && base);
    d.size = CGSizeMake(0, 60);
    CHECK(![IOS18IconRenderKey keyForIcon:b descriptor:d]);
    d.size = CGSizeMake(60, NAN);
    CHECK(![IOS18IconRenderKey keyForIcon:b descriptor:d]);
    CHECK(![IOS18IconRenderKey keyForIcon:b descriptor:nil]);
}

int main(void) {
    @autoreleasepool {
        checkIndex();
        checkRenderKeys();
        puts("Icon index and local image cache key checks passed.");
    }
    return 0;
}
