// cc -std=c11 -O2 -Wall -Wextra -Werror tools/test_compatibility_and_perf.c -lm -o test-compat
// Portable C11 test suite verifying:
//   - Strict iOS 26.0.0 .. 27.0.1 version parsing, comparison & support tier classification
//   - Adaptive device profiles, form factors, safe areas, display zoom & layout metrics
//   - Incremental icon mirror add, modify, same-size edit, delete, corrupt PNG, ENOENT & EACCES handling
//   - Crash-loop Safe Mode state machine (clean boot, intentional respring, crash threshold, window expiry)
//   - Structured English logging format & bounded log file rotation
//   - Adaptive cross-process cache budgets across RAM tiers, roles, Low Power Mode, thermal & memory pressure

#ifdef __APPLE__
#define _DARWIN_C_SOURCE 1
#else
#define _POSIX_C_SOURCE 200809L
#endif
#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#include "../tweak/Compatibility/AGSystemVersion.h"
#include "../tweak/Compatibility/AGDeviceProfile.h"
#include "../tweak/Compatibility/AGLayoutMetrics.h"
#include "../tweak/Compatibility/AGSafeMode.h"
#include "../tweak/Compatibility/AGLogger.h"
#include "../tweak/Performance/AGPerformanceProfile.h"
#include "../tweak/IconMirror.h"

#define CHECK(cond) do { \
    if (!(cond)) { \
        fprintf(stderr, "FAILED at line %d: %s\n", __LINE__, #cond); \
        exit(EXIT_FAILURE); \
    } \
} while (0)

static void write_file_bytes(const char *path, const void *buf, size_t len, time_t sec, long nsec) {
    int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    CHECK(fd >= 0);
    ssize_t w = write(fd, buf, len);
    CHECK(w == (ssize_t)len);
    struct timespec ts[2] = { { sec, nsec }, { sec, nsec } };
    CHECK(futimens(fd, ts) == 0);
    close(fd);
}

static void test_system_version_gating(void) {
    AGOSVersion v;
    CHECK(AGOSVersionParse("26.0", &v) && v.major == 26 && v.minor == 0 && v.patch == 0);
    CHECK(AGOSVersionInSupportedRange(v));
    CHECK(AGSystemEvaluateSupportTier(v, "23A100") == AGSystemSupportUnverified);

    CHECK(AGOSVersionParse("26.6.2", &v));
    CHECK(AGOSVersionInSupportedRange(v));
    CHECK(AGSystemEvaluateSupportTier(v, "23G90") == AGSystemSupportVerified);
    CHECK(AGSystemEvaluateSupportTier(v, "23G99") == AGSystemSupportCompatible);

    CHECK(AGOSVersionParse("26.6.0", &v));
    CHECK(AGSystemEvaluateSupportTier(v, "23G10") == AGSystemSupportCompatible);

    CHECK(AGOSVersionParse("26.10.3", &v));
    CHECK(AGOSVersionInSupportedRange(v));
    CHECK(AGOSVersionCompare((AGOSVersion){26, 2, 0}, v) < 0); // numeric compare, not lexicographic!

    CHECK(AGOSVersionParse("27.0", &v));
    CHECK(AGOSVersionInSupportedRange(v));
    CHECK(AGSystemEvaluateSupportTier(v, "24A100") == AGSystemSupportUnverified);

    CHECK(AGOSVersionParse("27.0.1", &v));
    CHECK(AGOSVersionInSupportedRange(v));
    CHECK(AGSystemEvaluateSupportTier(v, "24A120") == AGSystemSupportUnverified);

    // Strictly outside supported scope
    CHECK(AGOSVersionParse("25.9.9", &v) && !AGOSVersionInSupportedRange(v));
    CHECK(AGSystemEvaluateSupportTier(v, "22Z99") == AGSystemSupportUnsupported);
    CHECK(AGOSVersionParse("18.5", &v) && !AGOSVersionInSupportedRange(v));
    CHECK(AGOSVersionParse("27.0.2", &v) && !AGOSVersionInSupportedRange(v));
    CHECK(AGOSVersionParse("27.1.0", &v) && !AGOSVersionInSupportedRange(v));
    CHECK(AGOSVersionParse("28.0.0", &v) && !AGOSVersionInSupportedRange(v));

    // Malformed strings rejected safely
    CHECK(!AGOSVersionParse(NULL, &v));
    CHECK(!AGOSVersionParse("", &v));
    CHECK(!AGOSVersionParse("26.6.2.1", &v));
    CHECK(!AGOSVersionParse("26.x", &v));
    CHECK(!AGOSVersionParse("0.0.0", &v));
}

static void test_device_profiles_and_layout(void) {
    // 1. iPhone SE 3 (Home button, 375x667 @2x)
    AGDeviceMetrics se = {
        .portraitWidth = 375, .portraitHeight = 667,
        .currentWidth = 375, .currentHeight = 667,
        .displayScale = 2.0, .nativeScale = 2.0,
        .nativeWidthPx = 750, .nativeHeightPx = 1334,
        .safeTop = 20, .safeBottom = 0, .displayCornerRadius = 0,
        .physicalMemory = 4ULL * 1024 * 1024 * 1024, .maxRefreshRateHz = 60,
        .isPhone = true, .isLandscape = false, .isDisplayZoomed = false
    };
    CHECK(AGClassifyDeviceFormFactor(&se) == AGFormFactorHomeButton);
    CHECK(AGComputeScreenSizeCategoryFallback(&se, 0) == 2);
    CHECK(AGTargetPortraitClockFontSize(&se) == 0.0);
    CHECK(AGDoubleApproxEqual(AGComputeExpandedSliderCornerRadius(&se, 64.0), 38.0, 0.01));
    CHECK(AGDoubleApproxEqual(AGComputeDockCornerRadius(351, 90, 0, 0, 12, 12, 0, 2.0, true), 28.0, 0.01));
    CHECK(AGDoubleApproxEqual(AGHairlineThickness(se.displayScale), 0.5, 0.001));
    CHECK(!AGComputePhoneKeypadMetrics(&se, 65.0, 4.0, 4.0).shouldOverride); // Small screen preserves native keypad

    // 2. iPhone 13 mini (375x812 @3x)
    AGDeviceMetrics mini = se;
    mini.portraitHeight = 812; mini.currentHeight = 812;
    mini.displayScale = 3.0; mini.nativeScale = 3.0;
    mini.nativeWidthPx = 1080; mini.nativeHeightPx = 2340;
    mini.safeTop = 50; mini.safeBottom = 34; mini.displayCornerRadius = 44.0;
    CHECK(AGClassifyDeviceFormFactor(&mini) == AGFormFactorNotchCompact);
    CHECK(AGComputeScreenSizeCategoryFallback(&mini, 0) == 4);
    CHECK(AGDoubleApproxEqual(AGComputeExpandedSliderCornerRadius(&mini, 64.0), 41.0, 0.01));

    // 3. iPhone 16 (393x852 @3x, Dynamic Island)
    AGDeviceMetrics ip16 = mini;
    ip16.portraitWidth = 393; ip16.portraitHeight = 852;
    ip16.currentWidth = 393; ip16.currentHeight = 852;
    ip16.nativeWidthPx = 1179; ip16.nativeHeightPx = 2556;
    ip16.safeTop = 59; ip16.safeBottom = 34; ip16.displayCornerRadius = 55.0;
    CHECK(AGClassifyDeviceFormFactor(&ip16) == AGFormFactorIslandStd);
    CHECK(AGComputeScreenSizeCategoryFallback(&ip16, 0) == 5);
    CHECK(AGComputePhoneScreenSizeFallback(&ip16, 0) == 12);
    CHECK(AGDoubleApproxEqual(AGTargetPortraitClockFontSize(&ip16), 100.0, 0.01));
    CHECK(AGDoubleApproxEqual(AGComputeExpandedSliderCornerRadius(&ip16, 64.0), 40.0, 0.01));
    CHECK(AGDoubleApproxEqual(AGComputeDockCornerRadius(369, 98, 0, 55.0, 12, 12, 12, 3.0, true), 41.0, 0.5));
    AGPhoneKeypadMetrics kp = AGComputePhoneKeypadMetrics(&ip16, 65.0, 4.0, 4.0);
    CHECK(kp.shouldOverride && AGDoubleApproxEqual(kp.outerCircleDiameter, 75.0, 0.01));
    CHECK(AGDoubleApproxEqual(kp.horizontalPadding, 13.6, 0.01));
    CHECK(AGDoubleApproxEqual(kp.verticalPadding, 7.5, 0.01));

    // Landscape must not apply portrait clock calibration
    AGDeviceMetrics ip16Land = ip16;
    ip16Land.isLandscape = true;
    CHECK(AGTargetPortraitClockFontSize(&ip16Land) == 0.0);

    // 4. iPhone 16 Pro Max (440x956 @3x) & 15 Pro Max (430x932 @3x)
    AGDeviceMetrics pm = ip16;
    pm.portraitWidth = 430; pm.portraitHeight = 932;
    pm.nativeWidthPx = 1290; pm.nativeHeightPx = 2796;
    CHECK(AGClassifyDeviceFormFactor(&pm) == AGFormFactorIslandLarge);
    CHECK(AGComputeScreenSizeCategoryFallback(&pm, 0) == 10);
    CHECK(AGComputePhoneScreenSizeFallback(&pm, 0) == 14);
    CHECK(AGDoubleApproxEqual(AGTargetPortraitClockFontSize(&pm), 108.0, 0.01));
    CHECK(AGDoubleApproxEqual(AGComputeExpandedSliderCornerRadius(&pm, 64.0), 46.0, 0.01));

    // 5. Spotlight _nativePointsPerMillimeter fallback (vPhone bug vs real hardware)
    CHECK(AGDoubleApproxEqual(AGComputeNativePointsPerMillimeterFallback(6.03, 3.0, true), 6.03, 0.001));
    double norm3x = AGComputeNativePointsPerMillimeterFallback(0.984, 3.0, true);
    CHECK(norm3x > 6.0 && norm3x < 6.1);
    double norm2x = AGComputeNativePointsPerMillimeterFallback(0.984, 2.0, true);
    CHECK(norm2x > 6.4 && norm2x < 6.5);
    CHECK(AGDoubleApproxEqual(AGComputeNativePointsPerMillimeterFallback(0.984, 3.0, false), 0.984, 0.001));

    // 6. Quick action diameters
    CHECK(AGDoubleApproxEqual(AGComputeQuickActionDiameter(58.0, true, true), 50.0, 0.01));
    CHECK(AGDoubleApproxEqual(AGComputeQuickActionDiameter(64.0, true, true), 55.0, 0.01));
    CHECK(AGDoubleApproxEqual(AGComputeQuickActionDiameter(58.0, true, false), 50.0, 0.01));
    CHECK(AGDoubleApproxEqual(AGComputeQuickActionDiameter(58.0, false, true), 58.0, 0.01));
}

static void test_icon_mirror_sync(void) {
    char root[] = "/tmp/ag-mirror-test-XXXXXX";
    CHECK(mkdtemp(root) != NULL);

    char src[512], srcDark[512], dst[512], dstDark[512];
    snprintf(src, sizeof(src), "%s/src", root);
    snprintf(srcDark, sizeof(srcDark), "%s/src/dark", root);
    snprintf(dst, sizeof(dst), "%s/dst", root);
    snprintf(dstDark, sizeof(dstDark), "%s/dst/dark", root);
    CHECK(mkdir(src, 0755) == 0);
    CHECK(mkdir(srcDark, 0755) == 0);

    // Valid minimal PNG payload (signature + header bytes >= 24)
    uint8_t pngA[32] = { 0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n', 0,0,0,13, 'I','H','D','R', 1 };
    uint8_t pngB[32] = { 0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n', 0,0,0,13, 'I','H','D','R', 2 };
    uint8_t corrupt[32] = "NOT_A_VALID_PNG_FILE_AT_ALL!!!!";

    char f1[600], f2[600], fd1[600], fBad[600];
    char d1[600], d2[600], dd1[600], dBad[600];
    snprintf(f1, sizeof(f1), "%s/com.apple.Safari.png", src);
    snprintf(f2, sizeof(f2), "%s/com.apple.Music.png", src);
    snprintf(fd1, sizeof(fd1), "%s/com.apple.Safari.png", srcDark);
    snprintf(fBad, sizeof(fBad), "%s/com.apple.Corrupt.png", src);
    snprintf(d1, sizeof(d1), "%s/com.apple.Safari.png", dst);
    snprintf(d2, sizeof(d2), "%s/com.apple.Music.png", dst);
    snprintf(dd1, sizeof(dd1), "%s/com.apple.Safari.png", dstDark);
    snprintf(dBad, sizeof(dBad), "%s/com.apple.Corrupt.png", dst);

    write_file_bytes(f1, pngA, sizeof(pngA), 1700000000, 100);
    write_file_bytes(f2, pngA, sizeof(pngA), 1700000000, 100);
    write_file_bytes(fd1, pngA, sizeof(pngA), 1700000000, 100);
    write_file_bytes(fBad, corrupt, sizeof(corrupt), 1700000000, 100);

    // Initial sync: copies 3 valid PNGs, skips 1 corrupt PNG
    AGIconMirrorResult r = AGSyncIconMirrorDirectories(src, dst);
    CHECK(r.updated == 3 && r.removed == 0 && r.skippedCorrupt == 1);
    CHECK(access(d1, R_OK) == 0 && access(d2, R_OK) == 0 && access(dd1, R_OK) == 0);
    CHECK(access(dBad, F_OK) != 0);

    // Second sync with nothing changed: zero writes!
    r = AGSyncIconMirrorDirectories(src, dst);
    CHECK(r.updated == 0 && r.removed == 0 && r.skippedCorrupt == 1);

    // Same-size content modification with nanosecond mtime bump -> detected & updated!
    write_file_bytes(f1, pngB, sizeof(pngB), 1700000000, 200);
    r = AGSyncIconMirrorDirectories(src, dst);
    CHECK(r.updated == 1 && r.removed == 0);

    // Delete light f2 and dark fd1 -> mirror prunes both!
    CHECK(unlink(f2) == 0 && unlink(fd1) == 0);
    r = AGSyncIconMirrorDirectories(src, dst);
    CHECK(r.updated == 0 && r.removed == 2);
    CHECK(access(d2, F_OK) != 0 && access(dd1, F_OK) != 0 && access(d1, R_OK) == 0);

    // Replace valid f1 with corrupt bytes -> mirror removes stale d1 so system fallback applies!
    write_file_bytes(f1, corrupt, sizeof(corrupt), 1700000001, 0);
    r = AGSyncIconMirrorDirectories(src, dst);
    CHECK(r.removed == 1 && r.skippedCorrupt == 2);
    CHECK(access(d1, F_OK) != 0);

    // Restore valid f1
    write_file_bytes(f1, pngA, sizeof(pngA), 1700000002, 0);
    r = AGSyncIconMirrorDirectories(src, dst);
    CHECK(r.updated == 1 && access(d1, R_OK) == 0);

    // Temporary permission denial (EACCES) must preserve existing mirror (non-root only)
    if (geteuid() != 0) {
        CHECK(chmod(src, 0000) == 0);
        r = AGSyncIconMirrorDirectories(src, dst);
        CHECK(r.sourceInaccessible && r.removed == 0);
        CHECK(access(d1, R_OK) == 0);
        CHECK(chmod(src, 0755) == 0);
    }

    // Genuine source removal (ENOENT) prunes managed mirror PNGs
    CHECK(unlink(f1) == 0 && unlink(fBad) == 0 && rmdir(srcDark) == 0 && rmdir(src) == 0);
    r = AGSyncIconMirrorDirectories(src, dst);
    CHECK(r.sourceMissing && r.removed == 1);
    CHECK(access(d1, F_OK) != 0);

    // Cleanup temp tree
    rmdir(dstDark);
    rmdir(dst);
    rmdir(root);
}

static void test_safe_mode_state_machine(void) {
    char root[] = "/tmp/ag-safemode-test-XXXXXX";
    CHECK(mkdtemp(root) != NULL);

    char safeFlag[512], bootState[512], cleanFlag[512];
    snprintf(safeFlag, sizeof(safeFlag), "%s/safemode", root);
    snprintf(bootState, sizeof(bootState), "%s/boot.txt", root);
    snprintf(cleanFlag, sizeof(cleanFlag), "%s/clean", root);

    // Boot 1: clean initial boot
    CHECK(!AGBeginSpringBoardBootAtPaths(safeFlag, bootState, cleanFlag, true, 1000));
    AGMarkSpringBoardBootHealthyAtPath(bootState, 1020);

    // Intentional resprings must NEVER trigger Safe Mode even back-to-back
    for (int i = 0; i < 5; i++) {
        CHECK(AGCreateFlagFile(cleanFlag));
        CHECK(!AGBeginSpringBoardBootAtPaths(safeFlag, bootState, cleanFlag, true, 1100 + i * 5));
    }
    AGMarkSpringBoardBootHealthyAtPath(bootState, 1150);

    // Simulate 2 unclean crashes then recovery on boot 3 if settled
    CHECK(!AGBeginSpringBoardBootAtPaths(safeFlag, bootState, cleanFlag, true, 2000)); // unclean #1
    CHECK(!AGBeginSpringBoardBootAtPaths(safeFlag, bootState, cleanFlag, true, 2010)); // unclean #2
    AGMarkSpringBoardBootHealthyAtPath(bootState, 2030);                               // recovered!
    CHECK(!AGBeginSpringBoardBootAtPaths(safeFlag, bootState, cleanFlag, true, 2040)); // fresh #1

    // 3 consecutive unclean boots within window -> enters Safe Mode!
    CHECK(!AGBeginSpringBoardBootAtPaths(safeFlag, bootState, cleanFlag, true, 2050)); // #2
    CHECK(AGBeginSpringBoardBootAtPaths(safeFlag, bootState, cleanFlag, true, 2060));  // #3 -> SAFE MODE!
    CHECK(access(safeFlag, F_OK) == 0);

    // Subsequent boot remains in Safe Mode until cleared
    CHECK(AGBeginSpringBoardBootAtPaths(safeFlag, bootState, cleanFlag, true, 2070));

    // Clearing Safe Mode resumes normal boot
    AGClearSafeModeStateAtPaths(safeFlag, bootState, cleanFlag);
    CHECK(access(safeFlag, F_OK) != 0);
    CHECK(!AGBeginSpringBoardBootAtPaths(safeFlag, bootState, cleanFlag, true, 2080));

    // Stale crash outside 180s window resets counter instead of false-triggering
    CHECK(!AGBeginSpringBoardBootAtPaths(safeFlag, bootState, cleanFlag, true, 2500)); // >180s later -> resets to 1
    CHECK(!AGBeginSpringBoardBootAtPaths(safeFlag, bootState, cleanFlag, true, 2510)); // 2
    CHECK(AGBeginSpringBoardBootAtPaths(safeFlag, bootState, cleanFlag, true, 2520));  // 3 -> Safe Mode

    AGClearSafeModeStateAtPaths(safeFlag, bootState, cleanFlag);
    rmdir(root);
}

static void test_english_logger(void) {
    char line[256];
    size_t len = AGFormatLogLine(line, sizeof(line), AGLogLevelInfo, "Core", "Initialization completed.");
    CHECK(len > 0 && strcmp(line, "[Antiglass][INFO][Core] Initialization completed.") == 0);
    AGFormatLogLine(line, sizeof(line), AGLogLevelWarn, "Spotlight", "Required class unavailable.");
    CHECK(strcmp(line, "[Antiglass][WARN][Spotlight] Required class unavailable.") == 0);
    AGFormatLogLine(line, sizeof(line), AGLogLevelError, "Preferences", "Failed to save preferences.");
    CHECK(strcmp(line, "[Antiglass][ERROR][Preferences] Failed to save preferences.") == 0);

    char root[] = "/tmp/ag-log-test-XXXXXX";
    CHECK(mkdtemp(root) != NULL);
    char logPath[512];
    snprintf(logPath, sizeof(logPath), "%s/diag.log", root);

    // Bounded rotation check (tiny cap = 128 bytes)
    for (int i = 0; i < 10; i++) {
        CHECK(AGAppendBoundedLogLine(logPath, "[Antiglass][INFO][Core] Entry line for rotation test.", 128));
    }
    struct stat st;
    CHECK(stat(logPath, &st) == 0 && st.st_size < 256);

    AGClearDiagnosticLogsAtPaths(logPath, NULL);
    CHECK(access(logPath, F_OK) != 0);
    rmdir(root);
}

static void test_performance_and_memory_budgets(void) {
    const uint64_t GiB = 1024ULL * 1024ULL * 1024ULL;
    // Regular app on 4 GiB phone uses far less cache than 16 MiB
    AGCacheBudget app4g = AGComputeAdaptiveCacheBudget(
        4 * GiB, AGProcessRoleApp, AGPerfProfileAutomatic, true, false, true, AGThermalNominal, AGMemPressureNormal);
    AGCacheBudget sb8g = AGComputeAdaptiveCacheBudget(
        8 * GiB, AGProcessRoleSpringBoard, AGPerfProfileAutomatic, true, false, true, AGThermalNominal, AGMemPressureNormal);
    CHECK(app4g.decodedPNGBytes < sb8g.decodedPNGBytes);
    CHECK(app4g.localImagesBytes < sb8g.localImagesBytes);

    // Low Power Mode shrinks budget when followLowPowerMode=true
    AGCacheBudget sbLP = AGComputeAdaptiveCacheBudget(
        8 * GiB, AGProcessRoleSpringBoard, AGPerfProfileAutomatic, true, true, true, AGThermalNominal, AGMemPressureNormal);
    CHECK(sbLP.decodedPNGBytes < sb8g.decodedPNGBytes);
    CHECK(AGShouldReduceNonCriticalWork(AGPerfProfileAutomatic, true, true, AGThermalNominal));
    CHECK(!AGShouldReduceNonCriticalWork(AGPerfProfileAutomatic, true, false, AGThermalNominal));
    CHECK(AGShouldReduceNonCriticalWork(AGPerfProfileAutomatic, false, false, AGThermalSerious));
    CHECK(AGShouldReduceNonCriticalWork(AGPerfProfileEfficiency, false, false, AGThermalNominal));

    // Critical memory pressure drops budget to minimal 1 MiB floor
    AGCacheBudget crit = AGComputeAdaptiveCacheBudget(
        8 * GiB, AGProcessRoleIconServicesAgent, AGPerfProfilePerformance, true, false, false, AGThermalNominal, AGMemPressureCritical);
    CHECK(crit.decodedPNGBytes == 1024u * 1024u && crit.localImagesBytes == 1024u * 1024u);

    // The first snapshot initializes both caches; repeating an identical
    // budget is a no-op; independent count/byte changes are not lost.
    AGCacheBudgetSnapshot snapshot = {0};
    const unsigned both = AGCacheBudgetPNGChanged | AGCacheBudgetLocalChanged;
    CHECK(AGUpdateCacheBudgetSnapshot(&snapshot, sb8g) == both);
    CHECK(AGUpdateCacheBudgetSnapshot(&snapshot, sb8g) == 0);
    AGCacheBudget altered = sb8g;
    altered.localImagesCount--;
    CHECK(AGUpdateCacheBudgetSnapshot(&snapshot, altered) == AGCacheBudgetLocalChanged);
    altered.decodedPNGBytes--;
    CHECK(AGUpdateCacheBudgetSnapshot(&snapshot, altered) == AGCacheBudgetPNGChanged);
    CHECK(AGUpdateCacheBudgetSnapshot(&snapshot, sbLP) == both);
    CHECK(AGUpdateCacheBudgetSnapshot(&snapshot, crit) == both);
    CHECK(AGUpdateCacheBudgetSnapshot(&snapshot, crit) == 0);
    CHECK(AGUpdateCacheBudgetSnapshot(&snapshot, sb8g) == both);
    CHECK(snapshot.initialized && snapshot.budget.localImagesBytes == sb8g.localImagesBytes);
}

int main(void) {
    test_system_version_gating();
    test_device_profiles_and_layout();
    test_icon_mirror_sync();
    test_safe_mode_state_machine();
    test_english_logger();
    test_performance_and_memory_budgets();
    puts("Compatibility, layout, icon mirror, safe mode, logging, and performance tests passed.");
    return 0;
}
