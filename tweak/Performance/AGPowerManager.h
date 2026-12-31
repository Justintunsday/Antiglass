#pragma once

// AGPowerManager.h — Event-driven Low Power Mode & Thermal State monitor (zero polling timers).
// Pure Foundation (zero UIKit dependency — safe in iconservicesagent and all processes).

#ifdef __OBJC__
#import <Foundation/Foundation.h>
#import <stdatomic.h>
#import "AGPerformanceProfile.h"

typedef void (^AGPowerStateChangedCallback)(BOOL lowPowerMode, AGThermalLevel thermal);

static inline _Atomic(bool) *AGLowPowerStorage(void) {
    static _Atomic(bool) sLowPower = false;
    return &sLowPower;
}

static inline _Atomic(uint8_t) *AGThermalStorage(void) {
    static _Atomic(uint8_t) sThermal = AGThermalNominal;
    return &sThermal;
}

static inline AGThermalLevel AGConvertNSThermalState(NSProcessInfoThermalState st) {
    switch (st) {
        case NSProcessInfoThermalStateFair:     return AGThermalFair;
        case NSProcessInfoThermalStateSerious:  return AGThermalSerious;
        case NSProcessInfoThermalStateCritical: return AGThermalCritical;
        case NSProcessInfoThermalStateNominal:
        default:                                return AGThermalNominal;
    }
}

static inline BOOL AGIsLowPowerModeActive(void) {
    return atomic_load_explicit(AGLowPowerStorage(), memory_order_relaxed) ? YES : NO;
}

static inline AGThermalLevel AGCurrentThermalLevel(void) {
    return (AGThermalLevel)atomic_load_explicit(AGThermalStorage(), memory_order_relaxed);
}

static inline void AGInstallPowerAndThermalMonitor(AGPowerStateChangedCallback callback) {
    static dispatch_once_t once;
    AGPowerStateChangedCallback copied = [callback copy];
    dispatch_once(&once, ^{
        NSProcessInfo *pi = [NSProcessInfo processInfo];
        BOOL initialLP = [pi isLowPowerModeEnabled];
        AGThermalLevel initialThermal = AGConvertNSThermalState(pi.thermalState);
        atomic_store_explicit(AGLowPowerStorage(), initialLP ? true : false, memory_order_relaxed);
        atomic_store_explicit(AGThermalStorage(), (uint8_t)initialThermal, memory_order_relaxed);

        void (^refresh)(NSNotification *) = ^(__unused NSNotification *note) {
            NSProcessInfo *cur = [NSProcessInfo processInfo];
            BOOL lp = [cur isLowPowerModeEnabled];
            AGThermalLevel th = AGConvertNSThermalState(cur.thermalState);
            bool prevLP = atomic_exchange_explicit(AGLowPowerStorage(), lp ? true : false, memory_order_relaxed);
            uint8_t prevTh = atomic_exchange_explicit(AGThermalStorage(), (uint8_t)th, memory_order_relaxed);
            if ((prevLP != (bool)lp || prevTh != (uint8_t)th) && copied) {
                copied(lp, th);
            }
        };

        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserverForName:NSProcessInfoPowerStateDidChangeNotification object:nil queue:nil usingBlock:refresh];
        [nc addObserverForName:NSProcessInfoThermalStateDidChangeNotification object:nil queue:nil usingBlock:refresh];
        // Re-sample after registration to cover a state change between the
        // initial read and installing the observers.
        refresh(nil);
    });
}

#endif /* __OBJC__ */
