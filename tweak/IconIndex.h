#pragma once

#import <Foundation/Foundation.h>
#import <sys/stat.h>
#import <unistd.h>
#import <stdint.h>
#import <stdatomic.h>

// A failed decode belongs to the index which requested it. An old request
// can finish after Refresh without blacklisting a newly installed PNG.
@interface AGIconGeneration : NSObject {
    atomic_bool _hasFailures;
    NSMutableSet<NSString *> *_failedPaths;
}
- (BOOL)failed:(NSString *)path;
- (void)markFailed:(NSString *)path;
@end

@implementation AGIconGeneration
- (BOOL)failed:(NSString *)path {
    if (!atomic_load_explicit(&_hasFailures, memory_order_acquire)) return NO;
    @synchronized(self) {
        return [_failedPaths containsObject:path];
    }
}
- (void)markFailed:(NSString *)path {
    if (!path.length) return;
    @synchronized(self) {
        if (!_failedPaths) _failedPaths = [NSMutableSet set];
        [_failedPaths addObject:[path copy]];
        atomic_store_explicit(&_hasFailures, true, memory_order_release);
    }
}
@end

// One immutable snapshot per successful probe. Providers hold only the token
// and their paths, so a refresh can release the rest of an obsolete index.
@interface IOS18ClassicIconIndex : NSObject
@property (nonatomic, readonly) NSString *directory;
@property (nonatomic, readonly) NSDictionary<NSString *, NSString *> *lightPaths;
@property (nonatomic, readonly) NSDictionary<NSString *, NSString *> *darkPaths;
@property (nonatomic, readonly) AGIconGeneration *token;
@property (nonatomic, readonly) uint64_t contentFingerprint;
+ (instancetype)indexForDirectories:(NSArray<NSString *> *)directories;
- (NSString *)signature;
@end

static inline uint64_t IOS18HashFileStat(NSString *name, const struct stat *st) {
    uint64_t h = 1469598103934665603ULL;
    const char *s = name.UTF8String;
    if (s) {
        for (const unsigned char *p = (const unsigned char *)s; *p; ++p) {
            h ^= (uint64_t)*p;
            h *= 1099511628211ULL;
        }
    }
    uint64_t sz = (uint64_t)st->st_size;
    uint64_t sec = (uint64_t)st->st_mtimespec.tv_sec;
    uint64_t nsec = (uint64_t)st->st_mtimespec.tv_nsec;
    h ^= sz;   h *= 1099511628211ULL;
    h ^= sec;  h *= 1099511628211ULL;
    h ^= nsec; h *= 1099511628211ULL;
    return h;
}

static NSDictionary<NSString *, NSString *> *IOS18IndexPNGs(NSString *directory,
                                                            BOOL requireReadable,
                                                            uint64_t *ioFingerprint) {
    NSArray<NSString *> *files = [NSFileManager.defaultManager contentsOfDirectoryAtPath:directory error:NULL];
    if (!files.count) return nil;
    NSMutableDictionary *paths = [NSMutableDictionary dictionaryWithCapacity:files.count];
    BOOL readable = !requireReadable;
    uint64_t fp = 0;
    for (NSString *file in files) {
        if (file.length <= 4 || ![file hasSuffix:@".png"]) continue;
        NSString *path = [directory stringByAppendingPathComponent:file];
        struct stat st;
        if (stat(path.fileSystemRepresentation, &st) != 0 || !S_ISREG(st.st_mode)) continue;
        if (!readable && access(path.fileSystemRepresentation, R_OK) == 0) readable = YES;
        paths[[file substringToIndex:file.length - 4]] = path;
        // Order-independent XOR mix of per-file (name, size, mtime_sec, mtime_nsec).
        fp ^= IOS18HashFileStat(file, &st);
    }
    if (!readable || !paths.count) return nil;
    if (ioFingerprint) *ioFingerprint ^= fp;
    return [paths copy];
}

@implementation IOS18ClassicIconIndex

+ (instancetype)indexForDirectories:(NSArray<NSString *> *)directories {
    for (NSString *directory in directories) {
        uint64_t fp = 0;
        NSDictionary *light = IOS18IndexPNGs(directory, YES, &fp);
        if (!light.count) continue;
        uint64_t darkFP = 0;
        NSDictionary *dark = IOS18IndexPNGs([directory stringByAppendingPathComponent:@"dark"], NO, &darkFP) ?: @{};
        IOS18ClassicIconIndex *index = [self new];
        index->_directory = [directory copy];
        index->_lightPaths = light;
        index->_darkPaths = dark;
        index->_token = [AGIconGeneration new];
        index->_contentFingerprint = fp ^ (darkFP * 0x9e3779b97f4a7c15ULL);
        return index;
    }
    return nil;
}

- (NSString *)signature {
    // Prefix remains "<lightCount>:<darkCount>:" while trailing hex captures
    // both light and dark file additions, deletions, and in-place replacements.
    return [NSString stringWithFormat:@"%lu:%lu:%016llx",
            (unsigned long)_lightPaths.count,
            (unsigned long)_darkPaths.count,
            (unsigned long long)_contentFingerprint];
}

@end
