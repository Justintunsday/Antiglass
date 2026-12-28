# Troubleshooting & Recovery Guide

## 1. Emergency Disable (Restore Native iOS 26 Immediately)

Create an empty flag file and respring:

```sh
touch /private/var/tmp/ios18spec.disable
killall -9 SpringBoard iconservicesagent
```

Remove the file to re-enable Antiglass:

```sh
rm -f /private/var/tmp/ios18spec.disable
killall -9 SpringBoard iconservicesagent
```

You can also disable the master switch directly inside **Settings → Display & Brightness → Liquid Glass → AntiGlass** (or PreferenceLoader → **antiglass**) and tap **Apply Changes and Respring**. Even when the master switch is OFF, Settings remains accessible so you can re-enable it later.

## 2. Safe Mode Recovery

If SpringBoard experiences **3 consecutive unclean boots within 180 seconds** (intentional resprings do not count), Antiglass automatically creates `/private/var/tmp/ios18spec.safemode` and suspends hooks so your device boots safely.

To exit Safe Mode:
1. Open **Settings → Display & Brightness → Liquid Glass → AntiGlass → Customize Appearance → Compatibility**.
2. Tap **Clear Safe Mode State**.
3. Tap **Apply Changes and Respring**.

Or via shell:
```sh
rm -f /private/var/tmp/ios18spec.safemode /private/var/tmp/ios18spec-boot-state.txt
```

## 3. Classic System Icon Assets Setup

Antiglass does not bundle copyrighted Apple icon assets. If you provide your own legally extracted iOS 18.5 PNGs:
- Light icons: `/var/mobile/Library/IOS18Icons/<bundle-identifier>.png`
- Dark icons: `/var/mobile/Library/IOS18Icons/dark/<bundle-identifier>.png`
- Permissions: directory `0755`, PNG files `0644`.
- After adding, replacing, or deleting PNGs, tap **Refresh Icon Cache** (or **Apply Changes and Respring**) so SpringBoard incrementally syncs `/private/var/tmp/ios18spec-icons` and invalidates `com.apple.IconsCache`.
- Corrupted or non-PNG files are automatically skipped and fall back to native system icons.

## 4. Diagnostic Logging & Bug Reports

Diagnostic logging is **OFF by default** (zero disk writes). To capture a troubleshooting log:
1. Enable **Diagnostic Logging** under **Advanced and Diagnostics** (or `touch /private/var/tmp/ios18spec.debug`).
2. Reproduce the issue.
3. Tap **Export Diagnostic Report** to copy the English summary report and write `/private/var/tmp/ios18spec-report.txt`.
4. Collect English logs (if needed):
   - `/private/var/tmp/ios18spec-diagnostics.log`
   - `/private/var/tmp/ios18spec-iconservices.log`
5. Turn **Diagnostic Logging** back OFF and tap **Clear Diagnostic Logs**.

Logs never record search queries, typed text, passcodes, or personal data.

## 5. Clean Uninstall

Uninstall `com.ios18spec.classicui` via your package manager (Sileo / Zebra / dpkg). The `postrm` script automatically removes `/private/var/tmp/ios18spec-*` mirror, cache, log, and Safe Mode files, clears `com.apple.IconsCache`, and restarts `iconservicesagent`. Use `purge` to also remove `/var/mobile/Library/Preferences/com.ios18spec.classicui.plist`.
