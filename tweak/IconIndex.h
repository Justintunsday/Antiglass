#pragma once

#import <Foundation/Foundation.h>
#import <sys/stat.h>
#import <unistd.h>

// One immutable snapshot per successful probe. Providers hold only the token
// and their paths, so a refresh can release the rest of an obsolete index.
@interface IOS18ClassicIconIndex : NSObject
@property (nonatomic, readonly) NSString *directory;
@property (nonatomic, readonly) NSDictionary<NSString *, NSString *> *lightPaths;
@property (nonatomic, readonly) NSDictionary<NSString *, NSString *> *darkPaths;
@property (nonatomic, readonly) NSObject *token;
+ (instancetype)indexForDirectories:(NSArray<NSString *> *)directories;
- (NSString *)signature;
@end

static NSDictionary<NSString *, NSString *> *IOS18IndexPNGs(NSString *directory, BOOL requireReadable) {
    NSArray<NSString *> *files = [NSFileManager.defaultManager contentsOfDirectoryAtPath:directory error:NULL];
    if (!files.count) return nil;
    NSMutableDictionary *paths = [NSMutableDictionary dictionaryWithCapacity:files.count];
    BOOL readable = !requireReadable;
    for (NSString *file in files) {
        if (file.length <= 4 || ![file hasSuffix:@".png"]) continue;
        NSString *path = [directory stringByAppendingPathComponent:file];
        if (!readable && access(path.fileSystemRepresentation, R_OK) == 0) readable = YES;
        paths[[file substringToIndex:file.length - 4]] = path;
    }
    return readable ? [paths copy] : nil;
}

@implementation IOS18ClassicIconIndex

+ (instancetype)indexForDirectories:(NSArray<NSString *> *)directories {
    for (NSString *directory in directories) {
        NSDictionary *light = IOS18IndexPNGs(directory, YES);
        if (!light.count) continue;
        IOS18ClassicIconIndex *index = [self new];
        index->_directory = [directory copy];
        index->_lightPaths = light;
        index->_darkPaths = IOS18IndexPNGs([directory stringByAppendingPathComponent:@"dark"], NO) ?: @{};
        index->_token = [NSObject new];
        return index;
    }
    return nil;
}

- (NSString *)signature {
    struct stat st;
    long long mtime = (stat(_directory.fileSystemRepresentation, &st) == 0) ? (long long)st.st_mtime : 0;
    return [NSString stringWithFormat:@"%lu:%lu:%lld",
            (unsigned long)_lightPaths.count, (unsigned long)_darkPaths.count, mtime];
}

@end
