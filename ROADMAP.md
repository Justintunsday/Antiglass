# Antiglass Roadmap

Priority order across all milestones:

**System Stability > Native Feature Integrity > Device Compatibility > Performance & Power > Visual Fidelity > New Features**

Strict supported OS scope: **iOS 26.0 – iOS 27.0.1** (iPhone only).

## Milestones

### v0.1.2 Beta (Current Development Branch)
- Spotlight stability hardening (re-entry guard, deferred sibling reordering, runtime disable cleanup, generalized display-density fallback)
- Incremental icon mirror synchronization (add, modify, same-size replace, delete, corrupt PNG fallback, `EACCES` preservation) and per-file metadata index signatures
- Unified validated preferences persistence across Liquid Glass and PreferenceLoader panels, plus dynamic Dynamic-Type-safe embedded panel height
- Idempotent hook initialization, runtime toggle recovery, and accurate `iconservicesagent` active-state signaling
- Crash-loop Safe Mode protection (`AGSafeMode`) and strict OS version gating (`iOS 26.0.0 – 27.0.1`)
- Runtime ABI capability verification (`AGCapabilities`), structured English logging (`AGLogger`), and adaptive cross-process cache budgets with event-driven memory/power monitoring

### v0.1.3 Beta
- Full adaptive layout validation across small, standard, and large iPhone screens (SE 2/3, mini, 12/13/14, 15/16/17, Plus/Pro Max, iPhone Air)
- Display Zoom, dynamic safe-area insets, Dynamic Type, RTL layout, and orientation-change live verification

### v0.1.4 Beta
- Runtime validation and build-specific adjustments for **iOS 26.0 – 26.3.x** (pending real system environments)

### v0.1.5 Beta
- Runtime validation and build-specific adjustments for **iOS 26.4 – 26.x** (pending real system environments)

### v0.2.0 Beta
- **iOS 27.0** runtime verification, selector/ABI auditing, and compatibility adjustments

### v0.2.1 Beta
- **iOS 27.0.1** runtime verification and patch compatibility adjustments

### v0.3.0 Beta
- Extended performance, memory, and battery telemetry benchmarks on physical hardware
- Interactive App Exclusions UI editor in Settings
- Further polish for Phone, Calculator, Safari, and Apple Music across form factors

### v0.5.0 Beta
- Broad multi-device, multi-version compatibility matrix verification
- Visual fidelity audit against iOS 18.5 (`22F76`) and regression sweep

### v1.0.0 Stable
- Stable release following sufficient physical-device and multi-version runtime verification
