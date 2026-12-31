#pragma once

// AGPerformanceProfile.h — Adaptive performance modes & cross-process cache budget sizing.
// Pure C11 core (portable and unit-testable, zero UIKit dependencies).

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef enum : uint8_t {
    AGPerfProfileAutomatic   = 0,
    AGPerfProfilePerformance = 1,
    AGPerfProfileBalanced    = 2,
    AGPerfProfileEfficiency  = 3,
} AGPerformanceProfile;

typedef enum : uint8_t {
    AGProcessRoleApp               = 0,
    AGProcessRoleSpringBoard       = 1,
    AGProcessRoleIconServicesAgent = 2,
    AGProcessRoleSpotlight         = 3,
} AGProcessCacheRole;

typedef enum : uint8_t {
    AGThermalNominal  = 0,
    AGThermalFair     = 1,
    AGThermalSerious  = 2,
    AGThermalCritical = 3,
} AGThermalLevel;

typedef enum : uint8_t {
    AGMemPressureNormal   = 0,
    AGMemPressureWarning  = 1,
    AGMemPressureCritical = 2,
} AGMemoryPressureLevel;

typedef struct {
    size_t decodedPNGBytes;
    size_t decodedPNGCount;
    size_t localImagesBytes;
    size_t localImagesCount;
} AGCacheBudget;

// The renderer serializes this snapshot with its existing cache lock. Compute
// budgets on preference/power/thermal/pressure events rather than each lookup.
// Independent change bits also avoid touching an unchanged NSCache's limits.
typedef struct {
    AGCacheBudget budget;
    bool initialized;
} AGCacheBudgetSnapshot;

enum {
    AGCacheBudgetPNGChanged = 1u << 0,
    AGCacheBudgetLocalChanged = 1u << 1,
};

static inline unsigned AGUpdateCacheBudgetSnapshot(AGCacheBudgetSnapshot *snapshot,
                                                    AGCacheBudget next) {
    unsigned changed = 0;
    if (!snapshot->initialized ||
        snapshot->budget.decodedPNGBytes != next.decodedPNGBytes ||
        snapshot->budget.decodedPNGCount != next.decodedPNGCount) {
        changed |= AGCacheBudgetPNGChanged;
    }
    if (!snapshot->initialized ||
        snapshot->budget.localImagesBytes != next.localImagesBytes ||
        snapshot->budget.localImagesCount != next.localImagesCount) {
        changed |= AGCacheBudgetLocalChanged;
    }
    snapshot->budget = next;
    snapshot->initialized = true;
    return changed;
}

static inline const char *AGPerformanceProfileName(AGPerformanceProfile profile) {
    switch (profile) {
        case AGPerfProfilePerformance: return "Performance";
        case AGPerfProfileBalanced:    return "Balanced";
        case AGPerfProfileEfficiency:  return "Efficiency";
        case AGPerfProfileAutomatic:
        default:                       return "Automatic";
    }
}

static inline AGPerformanceProfile AGClampPerformanceProfile(int32_t raw) {
    if (raw < (int32_t)AGPerfProfileAutomatic || raw > (int32_t)AGPerfProfileEfficiency) {
        return AGPerfProfileAutomatic;
    }
    return (AGPerformanceProfile)raw;
}

// Compute adaptive per-process cache limits taking physical RAM, process role,
// performance profile, Low Power Mode, thermal state, and memory pressure into account.
// Prevents 16 MiB x 2 per process from accumulating excessively across many background apps.
static inline AGCacheBudget AGComputeAdaptiveCacheBudget(uint64_t physicalMemoryBytes,
                                                         AGProcessCacheRole role,
                                                         AGPerformanceProfile profile,
                                                         bool adaptiveEnabled,
                                                         bool lowPowerMode,
                                                         bool followLowPowerMode,
                                                         AGThermalLevel thermal,
                                                         AGMemoryPressureLevel memPressure) {
    const size_t MiB = 1024u * 1024u;
    AGCacheBudget budget = { 16u * MiB, 96u, 16u * MiB, 256u };

    if (memPressure == AGMemPressureCritical) {
        budget.decodedPNGBytes  = 1u * MiB;
        budget.decodedPNGCount  = 8u;
        budget.localImagesBytes = 1u * MiB;
        budget.localImagesCount = 16u;
        return budget;
    }

    if (!adaptiveEnabled && profile == AGPerfProfilePerformance &&
        !(followLowPowerMode && lowPowerMode) &&
        thermal < AGThermalSerious && memPressure == AGMemPressureNormal) {
        return budget;
    }

    // Role-based baseline so background third-party apps use far less memory than SpringBoard/agent.
    switch (role) {
        case AGProcessRoleIconServicesAgent:
            budget.decodedPNGBytes  = 12u * MiB;
            budget.decodedPNGCount  = 96u;
            budget.localImagesBytes = 4u * MiB;
            budget.localImagesCount = 64u;
            break;
        case AGProcessRoleSpringBoard:
            budget.decodedPNGBytes  = 10u * MiB;
            budget.decodedPNGCount  = 80u;
            budget.localImagesBytes = 12u * MiB;
            budget.localImagesCount = 192u;
            break;
        case AGProcessRoleSpotlight:
            budget.decodedPNGBytes  = 6u * MiB;
            budget.decodedPNGCount  = 48u;
            budget.localImagesBytes = 8u * MiB;
            budget.localImagesCount = 128u;
            break;
        case AGProcessRoleApp:
        default:
            budget.decodedPNGBytes  = 4u * MiB;
            budget.decodedPNGCount  = 32u;
            budget.localImagesBytes = 4u * MiB;
            budget.localImagesCount = 64u;
            break;
    }

    // RAM tier scaling (<= 4 GiB devices trim ~35%, >= 8 GiB devices allow +25%).
    const uint64_t GiB = 1024ULL * 1024ULL * 1024ULL;
    if (adaptiveEnabled && physicalMemoryBytes > 0) {
        if (physicalMemoryBytes <= 4ULL * GiB) {
            budget.decodedPNGBytes  = (budget.decodedPNGBytes * 2u) / 3u;
            budget.localImagesBytes = (budget.localImagesBytes * 2u) / 3u;
            budget.decodedPNGCount  = (budget.decodedPNGCount * 2u) / 3u;
            budget.localImagesCount = (budget.localImagesCount * 2u) / 3u;
        } else if (physicalMemoryBytes >= 8ULL * GiB) {
            budget.decodedPNGBytes  = (budget.decodedPNGBytes * 5u) / 4u;
            budget.localImagesBytes = (budget.localImagesBytes * 5u) / 4u;
        }
    }

    // Performance profile multiplier.
    if (profile == AGPerfProfilePerformance) {
        budget.decodedPNGBytes  = (budget.decodedPNGBytes * 4u) / 3u;
        budget.localImagesBytes = (budget.localImagesBytes * 4u) / 3u;
    } else if (profile == AGPerfProfileEfficiency) {
        budget.decodedPNGBytes  /= 2u;
        budget.localImagesBytes /= 2u;
        budget.decodedPNGCount  /= 2u;
        budget.localImagesCount /= 2u;
    }

    // Low Power Mode, thermal throttling, or warning memory pressure halves cache budgets.
    bool throttle = (followLowPowerMode && lowPowerMode) ||
                    (thermal >= AGThermalSerious) ||
                    (memPressure == AGMemPressureWarning);
    if (throttle) {
        budget.decodedPNGBytes  /= 2u;
        budget.localImagesBytes /= 2u;
        budget.decodedPNGCount  /= 2u;
        budget.localImagesCount /= 2u;
    }

    // Enforce sensible floors & ceilings (never 0, never above 16 MiB).
    if (budget.decodedPNGBytes  < 1u * MiB)  budget.decodedPNGBytes  = 1u * MiB;
    if (budget.localImagesBytes < 1u * MiB)  budget.localImagesBytes = 1u * MiB;
    if (budget.decodedPNGBytes  > 16u * MiB) budget.decodedPNGBytes  = 16u * MiB;
    if (budget.localImagesBytes > 16u * MiB) budget.localImagesBytes = 16u * MiB;
    if (budget.decodedPNGCount  < 8u)        budget.decodedPNGCount  = 8u;
    if (budget.localImagesCount < 16u)       budget.localImagesCount = 16u;
    return budget;
}

static inline bool AGShouldReduceNonCriticalWork(AGPerformanceProfile profile,
                                                 bool lowPowerMode,
                                                 bool followLowPowerMode,
                                                 AGThermalLevel thermal) {
    if (profile == AGPerfProfileEfficiency) return true;
    if (followLowPowerMode && lowPowerMode) return true;
    if (thermal >= AGThermalSerious) return true;
    return false;
}
