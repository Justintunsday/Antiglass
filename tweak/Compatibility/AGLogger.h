#pragma once

// AGLogger.h — Structured, thread-safe, bounded English diagnostic logging.
// Format: [Antiglass][LEVEL][Module] Message
// - Default OFF; zero disk I/O and zero string construction when disabled.
// - Never follows UI language settings; strictly English.
// - Rate-limits repeated identical messages and caps log file size.
// - Never logs user search queries, typed inputs, passwords, or PII.

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define kAGMainLogPath         "/private/var/tmp/ios18spec-diagnostics.log"
#define kAGIconServicesLogPath "/private/var/tmp/ios18spec-iconservices.log"
#define kAGLegacyLogFilename   "ios18spec-loaded.txt"

static const size_t kAGMaxLogFileBytes = 512u * 1024u; // 512 KiB cap per log file

typedef enum : uint8_t {
    AGLogLevelInfo  = 0,
    AGLogLevelWarn  = 1,
    AGLogLevelError = 2,
} AGLogLevel;

static inline const char *AGLogLevelTag(AGLogLevel level) {
    switch (level) {
        case AGLogLevelWarn:  return "WARN";
        case AGLogLevelError: return "ERROR";
        case AGLogLevelInfo:
        default:              return "INFO";
    }
}

// Pure C formatter matching "[Antiglass][LEVEL][Module] Message" (testable in C11).
static inline size_t AGFormatLogLine(char *buf,
                                     size_t bufSize,
                                     AGLogLevel level,
                                     const char *module,
                                     const char *message) {
    if (!buf || bufSize == 0) return 0;
    const char *mod = (module && *module) ? module : "Core";
    const char *msg = (message && *message) ? message : "";
    int n = snprintf(buf, bufSize, "[Antiglass][%s][%s] %s", AGLogLevelTag(level), mod, msg);
    if (n < 0) {
        buf[0] = '\0';
        return 0;
    }
    return ((size_t)n >= bufSize) ? (bufSize - 1) : (size_t)n;
}

static inline bool AGAppendBoundedLogLine(const char *path,
                                          const char *formattedLine,
                                          size_t maxBytes) {
    if (!path || !*path || !formattedLine || !*formattedLine) return false;
    struct stat st;
    if (maxBytes > 0 && stat(path, &st) == 0 && (size_t)st.st_size >= maxBytes) {
        // Truncate when the cap is reached so diagnostics never exhaust /var/tmp.
        FILE *tfp = fopen(path, "w");
        if (tfp) {
            fprintf(tfp, "[Antiglass][INFO][Diagnostics] Log rotated after exceeding %zu bytes.\n", maxBytes);
            fclose(tfp);
            chmod(path, 0644);
        }
    }
    FILE *fp = fopen(path, "a");
    if (!fp) return false;
    fprintf(fp, "%s\n", formattedLine);
    fclose(fp);
    chmod(path, 0644);
    return true;
}

static inline void AGClearDiagnosticLogsAtPaths(const char *mainPath, const char *iconsPath) {
    if (mainPath) unlink(mainPath);
    if (iconsPath) unlink(iconsPath);
}

#ifdef __OBJC__
#import <Foundation/Foundation.h>
#import <os/lock.h>

static inline void AGWriteStructuredLog(const char *path,
                                        AGLogLevel level,
                                        const char *module,
                                        NSString *message) {
    if (!path || !message.length) return;
    static os_unfair_lock sLogLock = OS_UNFAIR_LOCK_INIT;
    static uint64_t sLastHash = 0;
    static time_t sLastTime = 0;
    static uint32_t sSuppressed = 0;

    char line[1024];
    AGFormatLogLine(line, sizeof(line), level, module, message.UTF8String);

    // Compute FNV-1a hash of formatted line for simple burst rate-limiting.
    uint64_t h = 1469598103934665603ULL;
    for (const unsigned char *p = (const unsigned char *)line; *p; ++p) {
        h ^= (uint64_t)*p;
        h *= 1099511628211ULL;
    }
    time_t now = time(NULL);

    os_unfair_lock_lock(&sLogLock);
    if (h == sLastHash && (now - sLastTime) < 5) {
        sSuppressed++;
        os_unfair_lock_unlock(&sLogLock);
        return;
    }
    if (sSuppressed > 0) {
        char supLine[160];
        snprintf(supLine, sizeof(supLine),
                 "[Antiglass][INFO][Diagnostics] Suppressed %u duplicate log entries.", sSuppressed);
        AGAppendBoundedLogLine(path, supLine, kAGMaxLogFileBytes);
        sSuppressed = 0;
    }
    sLastHash = h;
    sLastTime = now;
    AGAppendBoundedLogLine(path, line, kAGMaxLogFileBytes);
    os_unfair_lock_unlock(&sLogLock);
}

static inline void AGClearAllDiagnosticLogs(void) {
    AGClearDiagnosticLogsAtPaths(kAGMainLogPath, kAGIconServicesLogPath);
    NSString *legacy = [NSTemporaryDirectory() stringByAppendingPathComponent:@kAGLegacyLogFilename];
    if (legacy.length) unlink(legacy.fileSystemRepresentation);
}

#endif /* __OBJC__ */
