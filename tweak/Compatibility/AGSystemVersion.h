#pragma once

// AGSystemVersion.h — Structured iOS version parsing, strict range gating (iOS 26.0 .. 27.0.1),
// and cached runtime build/architecture identification.
// Pure C11 core (portable for unit tests) + optional Foundation runtime reader.

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef struct {
    int32_t major;
    int32_t minor;
    int32_t patch;
} AGOSVersion;

typedef enum : uint8_t {
    AGSystemSupportUnsupported = 0, // Outside [26.0.0, 27.0.1]
    AGSystemSupportUnverified  = 1, // Within supported range, not yet live-verified (conservative mode)
    AGSystemSupportCompatible  = 2, // Same minor family as a verified build (26.6.x)
    AGSystemSupportVerified    = 3, // Explicitly verified build (26.6.2 / 23G90)
} AGSystemSupportTier;

static const AGOSVersion kAGMinSupportedOS = { 26, 0, 0 };
static const AGOSVersion kAGMaxSupportedOS = { 27, 0, 1 };

static inline int AGOSVersionCompare(AGOSVersion a, AGOSVersion b) {
    if (a.major != b.major) return (a.major < b.major) ? -1 : 1;
    if (a.minor != b.minor) return (a.minor < b.minor) ? -1 : 1;
    if (a.patch != b.patch) return (a.patch < b.patch) ? -1 : 1;
    return 0;
}

static inline bool AGOSVersionIsValid(AGOSVersion v) {
    return v.major > 0 && v.minor >= 0 && v.patch >= 0;
}

static inline bool AGOSVersionInSupportedRange(AGOSVersion v) {
    if (!AGOSVersionIsValid(v)) return false;
    return AGOSVersionCompare(v, kAGMinSupportedOS) >= 0 &&
           AGOSVersionCompare(v, kAGMaxSupportedOS) <= 0;
}

// Parse "major[.minor[.patch]]" using integer arithmetic only (no float or lexicographical compare).
static inline bool AGOSVersionParse(const char *str, AGOSVersion *out) {
    if (!str || !*str || !out) return false;
    int32_t parts[3] = { 0, 0, 0 };
    int idx = 0;
    const char *p = str;
    while (*p && idx < 3) {
        if (*p < '0' || *p > '9') return false;
        int64_t val = 0;
        while (*p >= '0' && *p <= '9') {
            val = val * 10 + (*p - '0');
            if (val > 100000) return false;
            ++p;
        }
        parts[idx++] = (int32_t)val;
        if (*p == '.') {
            ++p;
            if (!*p || idx == 3) return false;
        } else if (*p != '\0') {
            return false;
        }
    }
    if (idx == 0) return false;
    out->major = parts[0];
    out->minor = parts[1];
    out->patch = parts[2];
    return AGOSVersionIsValid(*out);
}

static inline AGSystemSupportTier AGSystemEvaluateSupportTier(AGOSVersion v, const char *buildNumber) {
    if (!AGOSVersionInSupportedRange(v)) {
        return AGSystemSupportUnsupported;
    }
    if (v.major == 26 && v.minor == 6 && v.patch == 2) {
        if (buildNumber && strcmp(buildNumber, "23G90") == 0) {
            return AGSystemSupportVerified;
        }
        return AGSystemSupportCompatible;
    }
    if (v.major == 26 && v.minor == 6) {
        return AGSystemSupportCompatible;
    }
    return AGSystemSupportUnverified;
}

static inline const char *AGSystemSupportTierName(AGSystemSupportTier tier) {
    switch (tier) {
        case AGSystemSupportVerified:    return "Verified";
        case AGSystemSupportCompatible:  return "Compatible";
        case AGSystemSupportUnverified:  return "Unverified";
        case AGSystemSupportUnsupported:
        default:                         return "Unsupported";
    }
}

static inline const char *AGRuntimeArchitectureName(void) {
#if defined(__arm64e__)
    return "arm64e";
#elif defined(__aarch64__) || defined(__arm64__)
    return "arm64";
#elif defined(__x86_64__)
    return "x86_64";
#else
    return "unknown";
#endif
}

#ifdef __OBJC__
#import <Foundation/Foundation.h>
#import <sys/sysctl.h>

typedef struct {
    AGOSVersion version;
    AGSystemSupportTier tier;
    char build[32];
    char versionString[32];
} AGSystemRuntimeInfo;

static inline const AGSystemRuntimeInfo *AGCurrentSystemInfo(void) {
    static AGSystemRuntimeInfo sInfo;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSOperatingSystemVersion osv = [[NSProcessInfo processInfo] operatingSystemVersion];
        sInfo.version.major = (int32_t)osv.majorVersion;
        sInfo.version.minor = (int32_t)osv.minorVersion;
        sInfo.version.patch = (int32_t)osv.patchVersion;

        size_t buildSize = sizeof(sInfo.build);
        if (sysctlbyname("kern.osversion", sInfo.build, &buildSize, NULL, 0) != 0) {
            strlcpy(sInfo.build, "unknown", sizeof(sInfo.build));
        } else {
            sInfo.build[sizeof(sInfo.build) - 1] = '\0';
        }
        snprintf(sInfo.versionString, sizeof(sInfo.versionString), "%d.%d.%d",
                 sInfo.version.major, sInfo.version.minor, sInfo.version.patch);
        sInfo.tier = AGSystemEvaluateSupportTier(sInfo.version, sInfo.build);
    });
    return &sInfo;
}

static inline BOOL AGIsSupportedSystemVersion(void) {
    return AGCurrentSystemInfo()->tier != AGSystemSupportUnsupported;
}

static inline BOOL AGIsConservativeModeVersion(void) {
    return AGCurrentSystemInfo()->tier == AGSystemSupportUnverified;
}

#endif /* __OBJC__ */
