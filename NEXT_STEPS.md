# LUNAI next steps — Galaxy S24 FE

**Updated:** 13 December 2026, 13:36 IST
**Target:** Galaxy S24 FE / Exynos 2400e / Xclipse 940
**Guest:** iOS 27.2.1 (`24B156`) / `iPhone14,7`

This plan supersedes older camera notes where they describe the earlier socket/metadata diagnosis. Preserve the current uncommitted work. Do not commit or push without an explicit request.

## 1. Immediate priority — finish rear dual-wide capture

### 1.1 Build the provider on macOS

The Windows development machine has Go and the Android-side host tooling, but not Xcode or an iOS SDK. The Objective-C provider cannot be truthfully called compiled until it is built for arm64e on a Mac with Xcode 27.2.

- Inspect `guest/camera/provider.m` and the linker flags in `scripts/build-camera.sh`.
- Verify that `FigCaptureSynchronizedStreamsGroupGetClassID` is available to the link.
- Confirm the `CMDerivedObjectCreate` table/vtable layout and storage lifetime for the synchronized-group object.
- Build `ISP.mediacapture`; do not install a binary whose link has not completed cleanly.

### 1.2 Build the profile generator and app

- Run the Go tests for `tools/fwprep` in a supported environment. The real-D27 focused profile tests already pass in a temporary Windows harness; the package-wide Windows failure is the APFS/LZFSE cgo dependency, not the camera test.
- Build the Android app via `scripts/build-apk.sh` with its Android SDK/NDK prerequisites.
- Check the new LUNAI VectorDrawable resources with aapt2 and ensure the app manifest resolves the launcher/system-splash drawable references.
- Do not replace or remove either installed package. Update the existing LUNAI package in place using `adb install -r`.

### 1.3 Runtime proof for the iOS virtual camera

Collect a fresh `ikernel.log` and Android `iDroidCamera` logs. Verify in this order:

1. Provider enumerates Back, BackSuperWide and Front with IDs `0x0703`, `0x0772`, `0x0714`.
2. CMCapture copies ModuleInfo without `-12787`.
3. Focal-length characterization graph builds without `-12783`.
4. Provider creates and publishes the synchronized Back + BackSuperWide group successfully.
5. CMCapture discovers/enables Back Dual Wide Camera; there is no "Could not find sync group" and no fallback-only BackWide discovery.
6. At 0.5× Camera2 selects physical ID `2`; at 1× it selects physical ID `5`. Preview remains live through both transitions.
7. Full still capture returns 4000×3000 at ultra-wide and 4080×3060 at main wide. Do not confuse preview resolution with still resolution.

If one stage fails, use the first failing log boundary rather than changing multiple profile, zoom and provider settings at once.

### 1.4 Diagnose the 2× startup only after 0.5× works

The user sees Photo/Video apparently start at 2×. No general startup-zoom preference was found in `com.apple.camera.plist`; the only explicit 2.0 value found was Portrait-specific. Android/provider zoom defaults are 1.0.

- Capture the actual zoom float that Camera.app sends on initial launch.
- Capture the ratio applied by Camera2 and active physical sensor ID.
- Compare the UI value with the requested logical zoom and physical active camera.
- Only then inspect D27 synchronized base-zoom calibration and camera UI preference state.
- Do not hardcode a startup zoom or change calibrations based on the current fallback hypothesis.

### 1.5 Photo before Video; telephoto stays deferred

Stabilize Photo capture and 0.5×/1× transitions first. Test Video after the stream graph is stable. The dedicated telephoto physical camera (`6`) and 3× switching are explicitly out of scope for this repair.

### 1.6 Cleanup only after successful handset verification

Keep the temporary `keep-camera-plist` marker and `GuestFiles.java` guard until the fixed profile is generated, installed and confirmed in runtime logs. Remove the marker and revert the guard only after the new profile is authoritative.

## 2. LUNAI brand verification

The source artwork and app resources are in place, but no Android APK or phone screen has been checked after the changes.

- Build the app; verify the launcher mark, adaptive mask, monochrome themed icon and white background.
- Verify Android 12+ system splash shows the LUNAI emblem and PROJECT LUNAI text.
- Verify the in-guest startup splash shows the full PROJECT LUNAI wordmark on white, followed by the guest display.
- Check both English and Chinese first-run/settings strings.
- Keep the installed Android package `dev.xclipse.runner` and internal Java namespace `dev.idroid.panel` stable. These are migration-sensitive implementation IDs, not display branding.
- The GitHub slug `mehuljain866/iDroid-Xclipse` and branch `xclipse-s24fe` remain unchanged. Rename those through GitHub/branch migration only as a separate operation; do not rewrite remotes speculatively.
- Do not touch the inherited upstream `site/` and `idroid.run` Pages workflow until a LUNAI domain/site has been approved.

## 3. GPU / Xclipse 940 investigation — separate workstream

Do not mix camera changes with GPU performance experiments. For each GPU experiment:
- establish the same boot, display mode, battery/thermal conditions and test workload;
- record the base frame pacing and logs;
- change only one driver/workaround variable;
- compare average, 1% low, frame-time spikes, GPU queue stalls and thermals;
- keep confirmed correctness/stability fixes, discard tweaks without repeatable evidence.

## 4. Build and regression checks

- `git diff --check` and inspect `git status --short`.
- Java host tests: `TorchLinkTest`, `IpaSpaceTest`, `InstallJobsTest`.
- Camera profile tests, including the test using the actual iPhone14,7 D27 profile.
- On macOS: camera provider, other arm64e guest binaries, and full APK build.
- On-device camera tests for startup, 0.5×, 1×, photo dimensions and video.
- On-device branding tests for launcher, system splash and in-guest startup.
- No release artifact should be named or published until it has been built and tested.

## 5. Definition of done

### Camera
- [ ] ModuleInfo and focal-characterization graph resolve on iOS 27.2.1.
- [ ] CMCapture exposes Back Dual Wide Camera with the provider's actual two streams.
- [ ] 0.5× maps to physical ID 2 and stays live.
- [ ] 1× maps to physical ID 5 and stays live.
- [ ] Full-resolution still captures work on both sensors.
- [ ] Photo and Video startup zoom is measured and no longer misleading.
- [ ] No unrequested telephoto work was mixed into this fix.

### Branding
- [ ] aapt2/APK build passes with LUNAI vector assets and splash resources.
- [ ] Launcher and monochrome icons render correctly on the phone.
- [ ] Android system splash and guest boot splash render correctly.
- [ ] Visible strings are branded LUNAI.
- [ ] Legacy package/protocol/path identifiers remain compatible.
- [ ] A LUNAI site/repository slug change is handled separately and intentionally.

### Project hygiene
- [ ] OneiOS MIT research reference remains acknowledged in `docs/THIRD_PARTY_NOTICES.md`.
- [ ] Temporary research files and any invalid logo scratch files are not accidentally committed.
- [ ] `git diff --check` passes and changes are reviewed.
- [ ] No commit or push without the user's explicit request.
