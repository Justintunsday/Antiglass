# Compatibility & Verification Matrix

## Verification Level Definitions

- **Compilation Verified**: Compiled and linked cleanly with zero warnings.
- **Packaging Verified**: `.deb` structure, control metadata, permissions, `/var/jb` layout, `arm64`/`arm64e` slices, and `IOS18ClassicIcons.dylib` linkage verified.
- **Automated Tests Passed**: C11, Python, and/or macOS Foundation regression tests passed.
- **vPhone Verified**: Live runtime testing on `vPhone` VM.
- **Physical Device Verified**: Live runtime testing on real iPhone hardware.

## Current Status Matrix (`v0.1.2 Beta` / `development/v0.1.2`)

| Device / Profile | iOS Version | Build | Arch | Bootstrap | Resolution / Scale | Refresh | Modules | Status | Verification Method | Notes |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| Host CI / Linux Devbox | N/A | N/A | `arm64` + `arm64e` | RootHide & Rootless | N/A | N/A | Core, Icons, Prefs, Compat, Perf | **Verified** (Build & Unit Tests) | Compilation Verified, Packaging Verified, Automated Tests Passed | Linux toolchain emits `arm64e` subtype `0x00000002`; run macOS CI for `0x80000002` |
| vPhone (iPhone 16 Profile) | `26.6.2` | `23G90` | `arm64e` | RootHide / Rootless | `393×852 pt` `@3×` | `60Hz` | All Modules | **Partially Verified** | vPhone Verified (v0.1.1 baseline); v0.1.2 pending live re-test | Spotlight dictionary crash unconfirmed pending crash log |
| iPhone SE (2nd / 3rd gen) | `26.0`–`27.0.1` | — | `arm64e` | RootHide / Rootless | `375×667 pt` `@2×` | `60Hz` | Adaptive Layout, Core | **Untested** | Automated Tests Passed (geometry math only) | Requires physical device verification |
| iPhone 12 mini / 13 mini | `26.0`–`27.0.1` | — | `arm64e` | RootHide / Rootless | `375×812 pt` `@3×` | `60Hz` | Adaptive Layout, Core | **Untested** | Automated Tests Passed (geometry math only) | Requires physical device verification |
| iPhone 11 / 12 / 13 / 14 / 16e | `26.0`–`27.0.1` | — | `arm64e` | RootHide / Rootless | `390×844` / `414×896 pt` | `60Hz` | Adaptive Layout, Core | **Untested** | Automated Tests Passed (geometry math only) | Requires physical device verification |
| iPhone 14/15/16/17 Pro & Pro Max / Plus / Air | `26.0`–`27.0.1` | — | `arm64e` | RootHide / Rootless | `402×874` / `430×932` / `440×956 pt` | `60/120Hz` | Adaptive Layout, Core | **Untested** | Automated Tests Passed (geometry math only) | Requires physical device verification |
| iOS `26.0.x` – `26.5.x` | `26.0`–`26.5.x` | — | `arm64`/`arm64e` | RootHide / Rootless | Various | Various | Compatibility Layer | **Untested** | Automated Tests Passed (version gate only) | Conservative runtime mode active |
| iOS `27.0` / `27.0.1` | `27.0`–`27.0.1` | — | `arm64`/`arm64e` | RootHide / Rootless | Various | Various | Compatibility Layer | **Untested** | Automated Tests Passed (version gate only) | Conservative runtime mode active |
| iOS `<= 25.x` / `>= 27.0.2` / iPadOS | Out of range | — | Any | Any | Any | Any | All | **Unsupported** | Automated Tests Passed (version gate rejects) | Hooks skipped cleanly |
