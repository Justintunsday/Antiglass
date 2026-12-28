#pragma once

// AGFeatureRegistry.h — Per-module runtime status tracking, independent degradation,
// and English compatibility diagnostic report generation.
// Zero UIKit and zero libsubstrate dependencies.

#include <stdbool.h>
#include <stdint.h>

typedef enum : uint8_t {
    AGModGlobalCompat = 0,
    AGModVisualEffects,
    AGModClassicSystemIcons,
    AGModThirdPartyIcons,
    AGModIconGeometry,
    AGModHomeScreen,
    AGModDock,
    AGModFolders,
    AGModAppLibrary,
    AGModSpotlight,
    AGModWidgets,
    AGModLockScreen,
    AGModPasscode,
    AGModNotificationCenter,
    AGModControlCenter,
    AGModWallpaperEditor,
    AGModPhone,
    AGModCalculator,
    AGModSafari,
    AGModMusic,
    AGModCount
} AGModuleID;

typedef enum : uint8_t {
    AGModStatusNotApplicable     = 0,
    AGModStatusDisabled          = 1,
    AGModStatusActive            = 2,
    AGModStatusDegraded          = 3,
    AGModStatusIncompatible      = 4,
    AGModStatusSafeModeSuspended = 5,
} AGModuleStatus;

static inline const char *AGModuleName(AGModuleID mod) {
    switch (mod) {
        case AGModGlobalCompat:       return "Global Compatibility";
        case AGModVisualEffects:      return "Visual Effects";
        case AGModClassicSystemIcons: return "Classic System Icons";
        case AGModThirdPartyIcons:    return "Third-party Icons";
        case AGModIconGeometry:       return "Icon Geometry";
        case AGModHomeScreen:         return "Home Screen";
        case AGModDock:               return "Dock";
        case AGModFolders:            return "Folders";
        case AGModAppLibrary:         return "App Library";
        case AGModSpotlight:          return "Spotlight";
        case AGModWidgets:            return "Widgets";
        case AGModLockScreen:         return "Lock Screen";
        case AGModPasscode:           return "Passcode Appearance";
        case AGModNotificationCenter: return "Notification Center";
        case AGModControlCenter:      return "Control Center";
        case AGModWallpaperEditor:    return "Wallpaper Editor";
        case AGModPhone:              return "Phone";
        case AGModCalculator:         return "Calculator";
        case AGModSafari:             return "Safari";
        case AGModMusic:              return "Music";
        case AGModCount:
        default:                      return "Unknown";
    }
}

static inline const char *AGModuleStatusName(AGModuleStatus st) {
    switch (st) {
        case AGModStatusActive:            return "Active";
        case AGModStatusDegraded:          return "Degraded";
        case AGModStatusIncompatible:      return "Incompatible";
        case AGModStatusSafeModeSuspended: return "SafeModeSuspended";
        case AGModStatusDisabled:          return "Disabled";
        case AGModStatusNotApplicable:
        default:                           return "NotApplicable";
    }
}

#ifdef __OBJC__
#import <Foundation/Foundation.h>
#import <os/lock.h>
#import "AGSystemVersion.h"
#import "AGSafeMode.h"

typedef struct {
    AGModuleStatus status;
    char reason[96];
} AGModuleRecord;

static inline AGModuleRecord *AGModuleTableStorage(os_unfair_lock **outLock) {
    static AGModuleRecord sRecords[AGModCount];
    static os_unfair_lock sLock = OS_UNFAIR_LOCK_INIT;
    if (outLock) *outLock = &sLock;
    return sRecords;
}

static inline void AGFeatureRegistrySetStatus(AGModuleID mod, AGModuleStatus status, const char *reason) {
    if (mod >= AGModCount) return;
    os_unfair_lock *lock = NULL;
    AGModuleRecord *records = AGModuleTableStorage(&lock);
    os_unfair_lock_lock(lock);
    records[mod].status = status;
    if (reason && *reason) {
        strlcpy(records[mod].reason, reason, sizeof(records[mod].reason));
    } else {
        records[mod].reason[0] = '\0';
    }
    os_unfair_lock_unlock(lock);
}

static inline AGModuleStatus AGFeatureRegistryGetStatus(AGModuleID mod) {
    if (mod >= AGModCount) return AGModStatusNotApplicable;
    os_unfair_lock *lock = NULL;
    AGModuleRecord *records = AGModuleTableStorage(&lock);
    os_unfair_lock_lock(lock);
    AGModuleStatus st = records[mod].status;
    os_unfair_lock_unlock(lock);
    return st;
}

static inline NSString *AGBuildCompatibilitySummaryReport(NSString *packageVersion,
                                                        NSString *processName,
                                                        uint32_t featureMask,
                                                        BOOL safeModeActive) {
    const AGSystemRuntimeInfo *sys = AGCurrentSystemInfo();
    NSMutableString *out = [NSMutableString stringWithCapacity:1024];
    [out appendFormat:@"Antiglass Compatibility Report\n"];
    [out appendFormat:@"Package Version: %@\n", packageVersion ?: @"unknown"];
    [out appendFormat:@"Process: %@ (pid=%d)\n", processName ?: @"unknown", (int)getpid()];
    [out appendFormat:@"iOS Version: %s (%s)\n", sys->versionString, sys->build];
    [out appendFormat:@"Architecture: %s\n", AGRuntimeArchitectureName()];
    [out appendFormat:@"Support Tier: %s (Supported Range: 26.0.0 - 27.0.1)\n",
                      AGSystemSupportTierName(sys->tier)];
    [out appendFormat:@"Safe Mode: %s\n", safeModeActive ? "Active" : "Inactive"];
    [out appendFormat:@"Feature Mask: 0x%06x\n", featureMask];

    os_unfair_lock *lock = NULL;
    AGModuleRecord *records = AGModuleTableStorage(&lock);
    os_unfair_lock_lock(lock);
    [out appendString:@"Modules:\n"];
    for (int i = 0; i < (int)AGModCount; ++i) {
        AGModuleRecord r = records[i];
        if (r.status == AGModStatusNotApplicable) continue;
        if (r.reason[0] != '\0') {
            [out appendFormat:@"  - %s: %s (%s)\n",
                              AGModuleName((AGModuleID)i),
                              AGModuleStatusName(r.status),
                              r.reason];
        } else {
            [out appendFormat:@"  - %s: %s\n",
                              AGModuleName((AGModuleID)i),
                              AGModuleStatusName(r.status)];
        }
    }
    os_unfair_lock_unlock(lock);
    return out;
}

#endif /* __OBJC__ */
