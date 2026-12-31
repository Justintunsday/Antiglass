#pragma once

// IconMirror.h — Incremental, deletion-aware, PNG-validated sandbox icon mirror.
// Pure C11 + POSIX (zero UIKit, zero ObjC overhead, unit-testable on Linux/macOS/iOS).
//
// Manages ONLY PNG files inside the plugin-owned mirror directory (/private/var/tmp/ios18spec-icons).
// Never modifies or deletes user source files under /var/mobile/Library/IOS18Icons.

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

typedef struct {
    size_t updated;
    size_t removed;
    size_t skippedCorrupt;
    bool sourceInaccessible;
    bool sourceMissing;
} AGIconMirrorResult;

static inline bool AGHasPNGExtension(const char *name) {
    if (!name) return false;
    size_t len = strlen(name);
    return len > 4 && strcmp(name + len - 4, ".png") == 0;
}

static inline bool AGIsValidPNGMagic(const uint8_t *buf, size_t len) {
    static const uint8_t kPNGMagic[8] = { 0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A };
    return buf && len >= 24 && memcmp(buf, kPNGMagic, 8) == 0;
}

static inline void AGStatMtime(const struct stat *st, int64_t *outSec, int64_t *outNsec) {
#if defined(__APPLE__) && (!defined(_POSIX_C_SOURCE) || defined(_DARWIN_C_SOURCE))
    *outSec = (int64_t)st->st_mtimespec.tv_sec;
    *outNsec = (int64_t)st->st_mtimespec.tv_nsec;
#elif !defined(__APPLE__)
    *outSec = (int64_t)st->st_mtim.tv_sec;
    *outNsec = (int64_t)st->st_mtim.tv_nsec;
#else
    *outSec = (int64_t)st->st_mtime;
    *outNsec = 0;
#endif
}

static inline bool AGStatMtimeEquals(const struct stat *a, const struct stat *b) {
    int64_t as = 0, an = 0, bs = 0, bn = 0;
    AGStatMtime(a, &as, &an);
    AGStatMtime(b, &bs, &bn);
    return as == bs && an == bn;
}

static inline bool AGEnsureDir0755(const char *path) {
    if (!path || !*path) return false;
    struct stat st;
    if (stat(path, &st) == 0) {
        if (!S_ISDIR(st.st_mode)) return false;
        if ((st.st_mode & 0755) != 0755) chmod(path, 0755);
        return true;
    }
    if (mkdir(path, 0755) == 0) {
        chmod(path, 0755);
        return true;
    }
    return errno == EEXIST;
}

static inline size_t AGPruneAllManagedPNGsInDir(const char *dstDir) {
    if (!dstDir || !*dstDir) return 0;
    DIR *d = opendir(dstDir);
    if (!d) return 0;
    size_t removed = 0;
    struct dirent *ent = NULL;
    char full[1024];
    while ((ent = readdir(d)) != NULL) {
        if (!AGHasPNGExtension(ent->d_name)) continue;
        int n = snprintf(full, sizeof(full), "%s/%s", dstDir, ent->d_name);
        if (n > 0 && (size_t)n < sizeof(full)) {
            if (unlink(full) == 0) removed++;
        }
    }
    closedir(d);
    return removed;
}

enum { AGMirrorChunk = 64 * 1024 };

static inline bool AGSameSource(const struct stat *a, const struct stat *b) {
    return a->st_dev == b->st_dev && a->st_ino == b->st_ino &&
           a->st_size == b->st_size && AGStatMtimeEquals(a, b);
}

// Caller owns one lazy scratch buffer across both light and dark directories.
// Return 1 for updated, 0 for unchanged, -1 for invalid content, or -2 for
// transient failure (keep the previous mirror and retry on the next sync).
static inline int AGSyncSingleIconPNG(const char *srcPath, const char *dstPath,
                                     const struct stat *srcSt, uint8_t **scratch) {
    if (!srcPath || !dstPath || !srcSt || !scratch) return -2;
    if (!S_ISREG(srcSt->st_mode) || srcSt->st_size < 24 || srcSt->st_size > 16 * 1024 * 1024) {
        return -1;
    }

    struct stat dstSt;
    if (stat(dstPath, &dstSt) == 0 && S_ISREG(dstSt.st_mode) &&
        dstSt.st_size == srcSt->st_size &&
        AGStatMtimeEquals(srcSt, &dstSt) &&
        (dstSt.st_mode & S_IROTH) != 0) {
        return 0; // Unchanged incremental fast-path
    }

    int sfd = open(srcPath, O_RDONLY);
    if (sfd < 0) return -2;
    int dfd = -1, result = -2;
    char tmpPath[1088];
    struct stat current;
    size_t remaining = (size_t)srcSt->st_size;
    if (fstat(sfd, &current) != 0 || !AGSameSource(srcSt, &current)) goto done;
    if (!*scratch) *scratch = (uint8_t *)malloc(AGMirrorChunk);
    if (!*scratch) goto done;
    while (remaining) {
        size_t chunk = remaining < AGMirrorChunk ? remaining : AGMirrorChunk;
        size_t used = 0;
        while (used < chunk) {
            ssize_t r = read(sfd, *scratch + used, chunk - used);
            if (r < 0 && errno == EINTR) continue;
            if (r <= 0) goto done;
            used += (size_t)r;
        }
        if (dfd < 0) {
            if (!AGIsValidPNGMagic(*scratch, used)) {
                result = -1;
                goto done;
            }
            int n = snprintf(tmpPath, sizeof(tmpPath), "%s.tmp.XXXXXX", dstPath);
            if (n <= 0 || (size_t)n >= sizeof(tmpPath)) goto done;
            dfd = mkstemp(tmpPath);
            if (dfd < 0) goto done;
        }
        size_t written = 0;
        while (written < used) {
            ssize_t w = write(dfd, *scratch + written, used - written);
            if (w < 0 && errno == EINTR) continue;
            if (w <= 0) goto done;
            written += (size_t)w;
        }
        remaining -= used;
    }

    // Do not publish mixed data if an editor replaced or modified the source.
    if (stat(srcPath, &current) != 0 || !AGSameSource(srcSt, &current)) goto done;
    int64_t sec, nsec;
    AGStatMtime(srcSt, &sec, &nsec);
    struct timespec ts[2] = {{(time_t)sec, (long)nsec}, {(time_t)sec, (long)nsec}};
    if (fchmod(dfd, 0644) != 0 || futimens(dfd, ts) != 0) goto done;
    if (close(dfd) == 0 && rename(tmpPath, dstPath) == 0) result = 1;
    else unlink(tmpPath);
    dfd = -1;

done:
    if (dfd >= 0) {
        close(dfd);
        unlink(tmpPath);
    }
    close(sfd);
    return result;
}

// Sync one flat directory level of PNGs: copy added/modified valid PNGs and prune deleted/corrupt ones.
static inline void AGSyncPNGDirectoryLevel(const char *srcDir,
                                           const char *dstDir,
                                           bool isSubdir,
                                           AGIconMirrorResult *res, uint8_t **scratch) {
    struct stat st;
    if (stat(srcDir, &st) != 0) {
        if (errno == EACCES || errno == EPERM) {
            if (!isSubdir) res->sourceInaccessible = true;
            return; // Temporary permission denial: preserve existing mirror
        }
        if (errno == ENOENT) {
            if (!isSubdir) res->sourceMissing = true;
            res->removed += AGPruneAllManagedPNGsInDir(dstDir);
        }
        return;
    }
    if (!S_ISDIR(st.st_mode)) return;

    DIR *sd = opendir(srcDir);
    if (!sd) {
        if ((errno == EACCES || errno == EPERM) && !isSubdir) {
            res->sourceInaccessible = true;
        }
        return;
    }

    if (!AGEnsureDir0755(dstDir)) {
        closedir(sd);
        return;
    }

    // Pass 1: Add/update valid PNGs from source -> mirror.
    struct dirent *ent = NULL;
    char srcFile[1024], dstFile[1024];
    while ((ent = readdir(sd)) != NULL) {
        if (!AGHasPNGExtension(ent->d_name)) continue;
        int sn = snprintf(srcFile, sizeof(srcFile), "%s/%s", srcDir, ent->d_name);
        int dn = snprintf(dstFile, sizeof(dstFile), "%s/%s", dstDir, ent->d_name);
        if (sn <= 0 || (size_t)sn >= sizeof(srcFile) || dn <= 0 || (size_t)dn >= sizeof(dstFile)) continue;

        struct stat sst;
        if (stat(srcFile, &sst) != 0) continue;
        int rc = AGSyncSingleIconPNG(srcFile, dstFile, &sst, scratch);
        if (rc == 1) {
            res->updated++;
        } else if (rc == -1) {
            res->skippedCorrupt++;
            // Remove stale mirror copy if user replaced source with a corrupt/empty file.
            if (unlink(dstFile) == 0) res->removed++;
        }
    }
    closedir(sd);

    // Pass 2: Prune stale PNGs in mirror that were deleted from source.
    DIR *dd = opendir(dstDir);
    if (!dd) return;
    while ((ent = readdir(dd)) != NULL) {
        if (!AGHasPNGExtension(ent->d_name)) continue;
        int sn = snprintf(srcFile, sizeof(srcFile), "%s/%s", srcDir, ent->d_name);
        int dn = snprintf(dstFile, sizeof(dstFile), "%s/%s", dstDir, ent->d_name);
        if (sn <= 0 || (size_t)sn >= sizeof(srcFile) || dn <= 0 || (size_t)dn >= sizeof(dstFile)) continue;

        struct stat sst;
        if (stat(srcFile, &sst) != 0 && errno == ENOENT) {
            if (unlink(dstFile) == 0) res->removed++;
        }
    }
    closedir(dd);
}

static inline AGIconMirrorResult AGSyncIconMirrorDirectories(const char *srcDir, const char *dstDir) {
    AGIconMirrorResult res = { 0, 0, 0, false, false };
    if (!srcDir || !*srcDir || !dstDir || !*dstDir) return res;

    uint8_t *scratch = NULL;
    AGSyncPNGDirectoryLevel(srcDir, dstDir, false, &res, &scratch);
    if (res.sourceInaccessible) {
        free(scratch);
        return res;
    }

    char srcDark[1024], dstDark[1024];
    int sn = snprintf(srcDark, sizeof(srcDark), "%s/dark", srcDir);
    int dn = snprintf(dstDark, sizeof(dstDark), "%s/dark", dstDir);
    if (sn > 0 && (size_t)sn < sizeof(srcDark) && dn > 0 && (size_t)dn < sizeof(dstDark)) {
        if (res.sourceMissing) {
            res.removed += AGPruneAllManagedPNGsInDir(dstDark);
        } else {
            AGSyncPNGDirectoryLevel(srcDark, dstDark, true, &res, &scratch);
        }
    }
    free(scratch);
    return res;
}
