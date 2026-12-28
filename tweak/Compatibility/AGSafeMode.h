#pragma once

// AGSafeMode.h — Lightweight crash-loop protection & Safe Mode state machine.
// Pure C11 + POSIX core (unit-testable, zero UIKit / libsubstrate dependencies).
//
// Design:
// - Never writes on layout/render paths; runs only once at SpringBoard boot and once
//   after SpringBoard finishes settling (or on clean respring).
// - Distinguishes intentional resprings (via clean-respring marker) from unexpected crashes.
// - Enters Safe Mode only after kAGSafeModeCrashThreshold consecutive unclean boots
//   within kAGSafeModeWindowSeconds, preventing SpringBoard boot-loops without false triggers.

#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define kAGSafeModeFlagPath       "/private/var/tmp/ios18spec.safemode"
#define kAGCleanRespringPath      "/private/var/tmp/ios18spec.cleanrespring"
#define kAGBootStatePath          "/private/var/tmp/ios18spec-boot-state.txt"

static const int32_t kAGSafeModeCrashThreshold = 3;
static const int64_t kAGSafeModeWindowSeconds  = 180; // 3 minutes
static const int64_t kAGSafeModeSettleSeconds  = 20;  // Mark boot healthy after 20s uptime

typedef struct {
    int32_t consecutiveUncleanBoots;
    int64_t lastBootEpoch;
    int32_t lastBootClean; // 1 = clean/settled, 0 = in-progress/unclean
} AGBootState;

typedef struct {
    bool enterSafeMode;
    bool wasIntentionalRespring;
    int32_t updatedUncleanCount;
} AGBootEvaluation;

static inline AGBootEvaluation AGSafeModeEvaluateBoot(const AGBootState *prev,
                                                      bool safeModeEnabled,
                                                      bool existingSafeModeFlag,
                                                      bool intentionalRespring,
                                                      int64_t nowEpoch) {
    AGBootEvaluation eval = { false, intentionalRespring, 0 };
    if (existingSafeModeFlag) {
        eval.enterSafeMode = true;
        eval.updatedUncleanCount = prev ? prev->consecutiveUncleanBoots : kAGSafeModeCrashThreshold;
        return eval;
    }
    if (!safeModeEnabled) {
        eval.enterSafeMode = false;
        eval.updatedUncleanCount = 0;
        return eval;
    }
    if (intentionalRespring || !prev || prev->lastBootClean != 0) {
        eval.enterSafeMode = false;
        eval.updatedUncleanCount = 1; // Current boot is now in-progress until settled
        return eval;
    }

    // Previous boot never settled cleanly and was not an intentional respring.
    bool withinWindow = (prev->lastBootEpoch > 0 &&
                         nowEpoch >= prev->lastBootEpoch &&
                         (nowEpoch - prev->lastBootEpoch) <= kAGSafeModeWindowSeconds);
    int32_t count = withinWindow ? (prev->consecutiveUncleanBoots + 1) : 1;
    eval.updatedUncleanCount = count;
    eval.enterSafeMode = (count >= kAGSafeModeCrashThreshold);
    return eval;
}

static inline bool AGReadBootStateAtPath(const char *path, AGBootState *out) {
    if (!path || !out) return false;
    FILE *fp = fopen(path, "r");
    if (!fp) return false;
    int32_t count = 0, clean = 1;
    long long ts = 0;
    int scanned = fscanf(fp, "%d %lld %d", &count, &ts, &clean);
    fclose(fp);
    if (scanned != 3) return false;
    out->consecutiveUncleanBoots = count;
    out->lastBootEpoch = (int64_t)ts;
    out->lastBootClean = clean;
    return true;
}

static inline bool AGWriteBootStateAtPath(const char *path, const AGBootState *st) {
    if (!path || !st) return false;
    char tmp[256];
    int n = snprintf(tmp, sizeof(tmp), "%s.tmp.%d", path, (int)getpid());
    if (n <= 0 || (size_t)n >= sizeof(tmp)) return false;
    FILE *fp = fopen(tmp, "w");
    if (!fp) return false;
    int wrote = fprintf(fp, "%d %lld %d\n",
                        st->consecutiveUncleanBoots,
                        (long long)st->lastBootEpoch,
                        st->lastBootClean);
    fclose(fp);
    if (wrote <= 0) {
        unlink(tmp);
        return false;
    }
    chmod(tmp, 0644);
    if (rename(tmp, path) != 0) {
        unlink(tmp);
        return false;
    }
    return true;
}

static inline bool AGCreateFlagFile(const char *path) {
    if (!path) return false;
    FILE *fp = fopen(path, "w");
    if (!fp) return false;
    fprintf(fp, "1\n");
    fclose(fp);
    chmod(path, 0644);
    return true;
}

static inline bool AGIsSafeModeFlagPresent(void) {
    return access(kAGSafeModeFlagPath, F_OK) == 0;
}

static inline void AGMarkIntentionalRespring(void) {
    AGCreateFlagFile(kAGCleanRespringPath);
}

static inline void AGClearSafeModeStateAtPaths(const char *safeFlagPath,
                                               const char *bootStatePath,
                                               const char *cleanRespringPath) {
    if (safeFlagPath) unlink(safeFlagPath);
    if (bootStatePath) unlink(bootStatePath);
    if (cleanRespringPath) unlink(cleanRespringPath);
}

static inline void AGClearSafeModeState(void) {
    AGClearSafeModeStateAtPaths(kAGSafeModeFlagPath, kAGBootStatePath, kAGCleanRespringPath);
}

static inline bool AGBeginSpringBoardBootAtPaths(const char *safeFlagPath,
                                                 const char *bootStatePath,
                                                 const char *cleanRespringPath,
                                                 bool safeModeEnabled,
                                                 int64_t nowEpoch) {
    bool existingSafe = (safeFlagPath && access(safeFlagPath, F_OK) == 0);
    bool cleanRespring = false;
    if (cleanRespringPath && access(cleanRespringPath, F_OK) == 0) {
        cleanRespring = true;
        unlink(cleanRespringPath);
    }

    AGBootState prev = { 0, 0, 1 };
    bool hasPrev = AGReadBootStateAtPath(bootStatePath, &prev);
    AGBootEvaluation eval = AGSafeModeEvaluateBoot(hasPrev ? &prev : NULL,
                                                   safeModeEnabled,
                                                   existingSafe,
                                                   cleanRespring,
                                                   nowEpoch);

    AGBootState next = {
        .consecutiveUncleanBoots = eval.updatedUncleanCount,
        .lastBootEpoch = nowEpoch,
        .lastBootClean = eval.enterSafeMode ? 1 : 0,
    };
    AGWriteBootStateAtPath(bootStatePath, &next);

    if (eval.enterSafeMode && safeFlagPath && !existingSafe) {
        AGCreateFlagFile(safeFlagPath);
    }
    return eval.enterSafeMode;
}

static inline void AGMarkSpringBoardBootHealthyAtPath(const char *bootStatePath, int64_t nowEpoch) {
    AGBootState healthy = {
        .consecutiveUncleanBoots = 0,
        .lastBootEpoch = nowEpoch,
        .lastBootClean = 1,
    };
    AGWriteBootStateAtPath(bootStatePath, &healthy);
}

static inline bool AGBeginSpringBoardBoot(bool safeModeEnabled) {
    return AGBeginSpringBoardBootAtPaths(kAGSafeModeFlagPath,
                                         kAGBootStatePath,
                                         kAGCleanRespringPath,
                                         safeModeEnabled,
                                         (int64_t)time(NULL));
}

static inline void AGMarkSpringBoardBootHealthy(void) {
    AGMarkSpringBoardBootHealthyAtPath(kAGBootStatePath, (int64_t)time(NULL));
}
