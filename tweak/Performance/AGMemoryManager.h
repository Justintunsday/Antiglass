#pragma once

// AGMemoryManager.h — Event-driven system memory pressure listener (zero polling timers).
// Pure Foundation + libdispatch (zero UIKit dependency — safe in iconservicesagent and all apps).

#ifdef __OBJC__
#import <Foundation/Foundation.h>
#import <dispatch/dispatch.h>
#import <stdatomic.h>
#import "AGPerformanceProfile.h"

typedef void (^AGMemoryPressureCallback)(AGMemoryPressureLevel level);

static inline _Atomic(uint8_t) *AGMemoryPressureLevelStorage(void) {
    static _Atomic(uint8_t) sLevel = AGMemPressureNormal;
    return &sLevel;
}

static inline AGMemoryPressureLevel AGCurrentMemoryPressureLevel(void) {
    return (AGMemoryPressureLevel)atomic_load_explicit(AGMemoryPressureLevelStorage(), memory_order_relaxed);
}

static inline void AGInstallMemoryPressureMonitor(AGMemoryPressureCallback callback) {
    if (!callback) return;
    static dispatch_source_t sSource = nil;
    static dispatch_once_t once;
    AGMemoryPressureCallback copied = [callback copy];
    dispatch_once(&once, ^{
        dispatch_queue_t q = dispatch_get_global_queue(QOS_CLASS_UTILITY, 0);
        sSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_MEMORYPRESSURE,
                                         0,
                                         DISPATCH_MEMORYPRESSURE_NORMAL |
                                         DISPATCH_MEMORYPRESSURE_WARN |
                                         DISPATCH_MEMORYPRESSURE_CRITICAL,
                                         q);
        if (!sSource) return;
        dispatch_source_set_event_handler(sSource, ^{
            unsigned long flags = dispatch_source_get_data(sSource);
            AGMemoryPressureLevel lvl = AGMemPressureNormal;
            if (flags & DISPATCH_MEMORYPRESSURE_CRITICAL) {
                lvl = AGMemPressureCritical;
            } else if (flags & DISPATCH_MEMORYPRESSURE_WARN) {
                lvl = AGMemPressureWarning;
            }
            atomic_store_explicit(AGMemoryPressureLevelStorage(), (uint8_t)lvl, memory_order_relaxed);
            copied(lvl);
        });
        dispatch_resume(sSource);
    });
}

#endif /* __OBJC__ */
