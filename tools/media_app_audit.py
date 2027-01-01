"""Summarize local iPhone media bundles without exporting resources or code."""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import struct

APPS = {
    "Photos": ("com.apple.mobileslideshow", {"Photos", "MobileSlideShow"}),
    "Camera": ("com.apple.camera", {"Camera"}),
}
PROBES = {
    "SpringBoardHome": [
        "-[SBIconView _handleTap]",
        "-[SBIconView _handleTapWithModifierFlags:]",
        "-[SBHIconManager iconTapped:]",
        "-[SBHIconManager iconTapped:modifierFlags:]",
        "-[SBHIconManager avocadoHostViewController:requestsLaunchWithAction:]",
        "-[SBHIconManager widgetHostViewController:requestsLaunch:]",
        "-[SBHIconManager launchFromIconView:withActions:]",
        "-[SBHIconManager launchFromIconView:withActions:modifierFlags:]",
    ],
    "SpringBoard": [
        "-[SBIconController _launchFromIconView:withActions:]",
        "-[SBIconController _launchFromIconView:withActions:modifierFlags:]",
        "-[SBIconController _launchWidgetIcon:fromLocation:withContext:]",
        "-[SBFluidSwitcherViewController _iconForWorkspaceEntity:]",
        "-[SBFluidSwitcherViewController homeScreenIconFrameForAppLayout:]",
        "-[SBFluidSwitcherAnimationSettings _setHomeGestureAnimationDefaultValues]",
        "-[SBFluidSwitcherAnimationSettings allowIconZoomFromMediumWidgets]",
        "-[SBFluidSwitcherAnimationSettings allowIconZoomFromLargeWidgets]",
        "-[SBFullScreenToHomeIconZoomSwitcherModifier layoutSettingsForTargetCenter:]",
        "-[SBFullScreenToHomeIconZoomSwitcherModifier _normalizedHomeScreenTargetZoomPercentBetweenCenterAndEdge:]",
        "-[SBHomeToFullScreenCenterZoomSwitcherModifier transitionWillBegin]",
        "-[SBMainWorkspace systemService:handleOpenApplicationRequest:withCompletion:]",
        "-[SBMainWorkspace requestTransitionWithOptions:displayConfiguration:builder:validator:]",
        "-[SBFullScreenToHomeIconZoomSwitcherModifier initWithTransitionID:targetFrame:appLayout:direction:]",
        "-[SBDashBoardApplicationLauncher prewarmCameraHardware:andApplication:]",
        "-[SBDashBoardApplicationLauncher prewarmCameraForIdentifier:prewarmReason:]",
    ],
    "PhotosUICore": [
        "-[PXLemonadeSettings enableTabs]",
        "-[PXLemonadeSettings enableSolariumDetailsView]",
        "+[PXLemonadeViewControllerSwiftFactory viewControllerWithPhotoLibrary:destination:]",
    ],
    "CameraUI": [
        "-[CAMUserPreferences classicModeSwitchingEnabled]",
        "+[CAMUserPreferences shutterPauseResumeButtonGlassEnabled]",
        "+[CAMUserPreferences shutterStillDuringVideoButtonGlassEnabled]",
        "-[CAMViewfinderViewController _createModeDialIfNecessary]",
        "-[CAMViewfinderViewController _shouldCreateAndEmbedControl:]",
        "-[CAMViewfinderViewController isUsingExternalChrome]",
        "-[CAMFullscreenViewfinder externalChromeShutterButtonFrame]",
        "-[CAMViewfinderViewController _handleModeDialValueChanged:]",
        "-[CAMViewfinderViewController _createChromeViewControllerIfNeeded]",
        "-[CAMModeDial initWithLayoutStyle:]",
    ],
}


def dependencies(data):
    """Read only load commands of the thin arm64/arm64e executables in these IPSWs."""
    if len(data) < 32:
        raise ValueError("Missing Mach-O header")
    magic, cpu, _, kind, count, extent, _, _ = struct.unpack_from("<8I", data)
    if (magic, cpu, kind) != (0xFEEDFACF, 0x0100000C, 2) or extent > len(data) - 32:
        raise ValueError("Expected a thin arm64 executable")
    pos, end, names = 32, 32 + extent, set()
    for _ in range(count):
        if pos + 8 > end:
            raise ValueError("Truncated load command")
        cmd, size = struct.unpack_from("<II", data, pos)
        if size < 8 or size % 8 or pos + size > end:
            raise ValueError("Invalid load command length")
        if cmd in (0xC, 0x80000018, 0x8000001F, 0x80000023):
            if size < 24:
                raise ValueError("Truncated dylib command")
            offset, = struct.unpack_from("<I", data, pos + 8)
            if not 24 <= offset < size:
                raise ValueError("Invalid dylib name offset")
            name = data[pos + offset:data.index(b"\0", pos + offset, pos + size)]
            names.add(name.decode().rsplit("/", 1)[-1])
        pos += size
    if pos != end:
        raise ValueError("Mismatched load command extent")
    return names


def audit_app(folder, role):
    bundle, executables = APPS[role]
    info = plistlib.loads((folder / "Info.plist").read_bytes())
    exe = info.get("CFBundleExecutable")
    if info.get("CFBundleIdentifier") != bundle or exe not in executables:
        raise ValueError(f"Unexpected {role} bundle")
    if not (folder / exe).is_file():
        raise ValueError(f"Missing {exe} executable. AppPlaceholders are insufficient.")
    data = (folder / exe).read_bytes()
    links = dependencies(data)
    manifest = info.get("UIApplicationSceneManifest", {})
    scenes = manifest.get("UISceneConfigurations", {}).get("UIWindowSceneSessionRoleApplication", [])
    return {
        "identifier": bundle, "executable": exe, "bytes": len(data),
        "sha256": hashlib.sha256(data).hexdigest(),
        "launchStoryboard": info.get("UILaunchStoryboardName"),
        "sceneDelegates": [s.get("UISceneDelegateClassName") for s in scenes],
        "multipleScenes": manifest.get("UIApplicationSupportsMultipleScenes"),
        "sceneItemProviders": manifest.get("UIApplicationSupportsSceneItemProviders"),
        "directFrameworks": sorted(links & {"PhotosUIPrivate", "PhotosUICore", "CameraUI",
                                           "UIKit", "UIKitCore", "PhotosUI"}),
        "entrySymbolStrings": [s for s in ("_UIApplicationMain", "_CAMApplicationMain")
                               if s.encode() + b"\0" in data],
        "rootSelectors": [s for s in ("_ensureLemonadeRootViewControllerExists",
                                      "_ensureTabbedLibraryViewControllerExists", "enableTabs")
                          if s.encode() + b"\0" in data],
    }


def audit(root, frameworks=None):
    result = {}
    for role, (_, names) in APPS.items():
        candidates = [root / (name + ".app") for name in sorted(names)
                      if (root / (name + ".app")).is_dir()]
        if len(candidates) != 1:
            raise ValueError(f"Expected one {role} bundle in the application directory")
        result[role] = audit_app(candidates[0], role)
    if frameworks:
        result["methodSymbolStrings"] = {}
        for name, symbols in PROBES.items():
            path = frameworks / name
            if path.is_file():
                data = path.read_bytes()
                result["methodSymbolStrings"][name] = {
                    s: s.encode() + b"\0" in data for s in symbols
                }
        if not result["methodSymbolStrings"]:
            raise ValueError("No recognized framework images in the supplied directory")
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("applications", type=Path)
    parser.add_argument("--frameworks", type=Path, help="Directory of ipsw dyld extract --objc outputs")
    args = parser.parse_args()
    try:
        print(json.dumps(audit(args.applications, args.frameworks), indent=2, sort_keys=True))
    except (OSError, ValueError, plistlib.InvalidFileException) as error:
        parser.error(str(error))
