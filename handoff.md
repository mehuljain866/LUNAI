# LUNAI engineering handoff — Galaxy S24 FE

**Updated:** 13 December 2026, 13:36 IST
**Product:** LUNAI
**Target:** Samsung Galaxy S24 FE (`SM-S721B`, Exynos 2400e / `s5e9945`, Xclipse 940, 8 GB RAM)
**Branch:** `xclipse-s24fe`
**Guest:** iOS 27.2.1 (`24B156`), identity `iPhone14,7`
**Working repository:** `C:\Users\mehul\D\Projects\LUNAI` (Windows junction alias to the existing worktree at `C:\Users\mehul\D\Projects\iDroid Xclipse`; the underlying folder could not be renamed while Windows had it open)
**Remote:** `https://github.com/mehuljain866/iDroid-Xclipse.git`

This is the continuation point for the next development session. Preserve uncommitted work. No commit or push has been made.

---

## 1. LUNAI identity and branding

The project is now visibly named **LUNAI**. The icon and wordmark supplied on 13 December are now represented by editable SVG artwork and generated Android vector resources.

- `assets/lunai-app-icon.svg` — crescent, Android figure and green leaf.
- `assets/lunai-wordmark.svg` — complete PROJECT LUNAI vertical wordmark.
- `assets/lunai-wordmark-text.svg` — text lockup used by Android's system splash.
- `tools/gen_lunai_branding.py` — generator for Android VectorDrawables.
- `app/res/drawable/ic_launcher_foreground.xml`, `ic_launcher_monochrome.xml` — adaptive launcher layers.
- `app/res/drawable/lunai_splash_emblem.xml`, `lunai_wordmark.xml`, `lunai_wordmark_text.xml` — system/in-app splash artwork.
- `app/res/mipmap-anydpi-v26/ic_launcher.xml` — adaptive launcher references.
- `app/res/values-v31/themes.xml` — Android 12+ white splash, LUNAI emblem and wordmark.
- `app/src/dev/idroid/panel/BootAnimation.java` and `PanelView.java` — in-guest startup wordmark and white splash.
- Android app label is `LUNAI`; English and Chinese resource strings now use LUNAI.
- Accent/leaf colour is `#74BF26`; launcher/splash background is white.

The Android vector XML resources were generated and parsed successfully with Python's XML parser. This is source/resource validation only; no APK has been built or inspected on-device since the branding change.

Read [BRANDING.md](BRANDING.md) before changing names or identifiers. In particular, keep the already-installed app package `dev.xclipse.runner`, Java package `dev.idroid.panel`, internal service IDs/socket names and guest filesystem conventions stable. They are implementation identifiers and are not the visible brand. The GitHub slug and branch also still carry their historical names. The upstream `site/` folder/`idroid.run` workflow were deliberately not changed.

## 2. Current objective

Make iOS 27 CMCapture expose the S24 FE's main and ultra-wide rear sensors as one working virtual **Back Dual Wide Camera**. The target user-visible result is stable 0.5× and 1× Photo and Video operation, followed by diagnosis of the apparent 2× startup value. Dedicated telephoto is out of scope until the dual-wide path is stable.

## 3. Verified Android camera hardware path

Camera2 logical rear ID `0` is a logical multi-camera device with physical cameras:

| Physical ID | Sensor | Focal length / aperture | Full still size |
| --- | --- | --- | --- |
| `5` | Main wide | 5.40 mm / f/1.8 | 4080×3060 |
| `2` | Ultra-wide | 1.74 mm / f/2.2 | 4000×3000 |
| `6` | Telephoto (deferred) | 7.00 mm / f/2.4 | 3264×2448 |

Front logical Camera2 ID `1` is 3.21 mm / f/2.4, with full still size 3648×2736.

The Android bridge has already been exercised:
- main wide mode (`005`) produced 1440×1080 preview and 4080×3060 still;
- ultra-wide mode (`006`) pinned to physical ID `2` produced 1440×1080 preview and 4000×3000 still;
- simultaneous main + ultra-wide streams configured successfully (the previous probe reported 109,642,039 bytes per stream);
- front mode (`007`) works.

The 1440×1080 sizes above are preview sizes, not the full-resolution still sizes. The Android sensor discovery and socket bridge are not the current root blocker.

## 4. iOS CMCapture failure — runtime evidence

The installed guest's `ikernel.log` showed this sequence:

1. Provider stream enumeration reports `PortTypeBack` and `PortTypeBackSuperWide`.
2. CMCapture fails to copy `ModuleInfo` (`-12787`); the streams then have unresolved/unknown D27 sensor identities.
3. It cannot find a synchronized group for `Back + BackSuperWide`.
4. CMCapture disables `Back Dual Wide Camera` and falls back to `BackWide`.

This matches the app symptom: 0.5× can appear in the UI, but selecting it stalls/blur-blacks the preview; returning to 1× eventually restores the main feed.

### D27 sensor IDs (not Android Camera2 IDs)

From this guest's `CameraSetup.plist` `TuningParameters.DefaultSensorIDs`:

- `PortTypeBack` → `0x0703`
- `PortTypeBackSuperWide` → `0x0772`
- `PortTypeFront` → `0x0714`

Do not conflate these D27 IDs with Camera2 physical IDs `5` and `2`.

### Original profile metadata regression

The original D27 `Back Dual Wide Camera` contains mode-specific capability data in `AVCaptureDeviceFormats`, depth references in `DepthDataFormats`, and session presets. The earlier generator replaced too much of this structure with empty dictionaries. That could prevent the virtual device from resolving its formats even when a provider group exists.

The current generator patch clones original format dictionaries and preserves other root-level MultiStream metadata, while overriding only the dimensions/stream mapping the Android provider actually supplies. It preserves the dual-wide depth formats and builds a Photo preset for the virtual device.

## 5. External implementation research and adaptation

The OneiOS project was cloned to the Windows machine's temporary research folder (not into the LUNAI repository):

- Repository: [akshaynexus/OneiOS](https://github.com/akshaynexus/OneiOS)
- Pinned checkout: `c801314e0f97ca7f1fbd4cc4446667c5462ecf19`
- Licence: MIT
- Local path: `%TEMP%\xclipse-camera-research\OneiOS`

OneiOS is a particularly relevant iOS 27 CMCapture provider reference, and documents real device-side failures around ModuleInfo, ModuleFocusID, stream output dictionaries and sensor-raw Photo graph negotiation. Its README/source also says its current camera transport runs one camera at a time and it does not implement synchronized multi-camera groups. It is a contract reference, not a complete dual-wide solution for this project.

The current LUNAI provider adapts the relevant provider contract independently:
- D27 sensor identity is placed in ModuleInfo and module IDs.
- ModuleFocusID is nonzero, following OneiOS's recorded iOS 27 graph behavior.
- FocalLengthCharacterization is exposed using the D27 sensor IDs.
- Video output dictionaries and the wider set of supported output keys are exposed.
- Sensor-raw output negotiation is passive only. No Bayer frames are fabricated; actual photos remain full-resolution processed YUV from Android Camera2 through `StillImage`.
- A real CoreMedia derived synchronized-group object is published for the main and ultra-wide streams. It answers SupportedStreams, SynchronizationMaster, ActiveStreams and MasterConfiguration.

Attribution is in [docs/THIRD_PARTY_NOTICES.md](docs/THIRD_PARTY_NOTICES.md). No OneiOS kernel transport, Android HAL, firmware or binaries were imported.

## 6. Zoom / 2× startup

Observed by the user:
- Photo and Video can start at an apparent 2×.
- 1× can be selected and uses the main sensor.
- 0.5× appears in several modes but fails to maintain preview.
- 5× is digital and is not part of the current target.

The app's `com.apple.camera.plist` had no general Photo/Video startup-zoom preference. A 2.0 preference existed only for Portrait mode. Android Client.zoom and provider StreamState.zoom both defaulted to 1.0.

The leading hypothesis is that the CMCapture failure disables the dual-wide camera and leaves Camera.app's UI/zoom state inconsistent with the main-wide fallback. This is not yet proven. Do not force a startup zoom or change the D27 base zoom calibrations before the group works. Capture the guest zoom request, Android requested/clamped zoom ratio, active physical camera ID and the visible Camera.app value in the next device run.

## 7. Current uncommitted source work

The existing dirty camera changes must be preserved:

- `app/src/dev/idroid/panel/CameraLink.java` — Camera2 stream lifecycle fixes and zoom/active-physical-ID diagnostics.
- `app/src/dev/idroid/panel/GuestFiles.java` — temporary keep-camera-plist guard; retain until the regenerated profile has been integrated and verified.
- `guest/camera/provider.m` — ModuleInfo, focal characterization, output negotiation, passive raw contract and synchronized-group implementation.
- `scripts/build-camera.sh` — linker reference for the synchronized-group class ID.
- `tools/fwprep/camera.go`, `camera_test.go` — D27 format preservation and focused tests.
- `docs/THIRD_PARTY_NOTICES.md` — OneiOS MIT research attribution.

The provider's custom synchronized-group ABI/vtable and exported class-ID symbol are still speculative until an Xcode link and device runtime confirm them. Check the whole diff before further edits.

## 8. Checks completed

- Java host tests passed: `TorchLinkTest`, `IpaSpaceTest`, `InstallJobsTest`.
- A focused temporary Go harness ran the camera generator and its tests against the actual extracted iPhone14,7 D27 `AVCaptureSession.plist`; both `TestCameraProfileAgainstActualD27` and `TestCameraInstallAndUpgrade` passed.
- The full `go test ./...` does not build on this Windows host because the APFS dependency's `lzfse-cgo` native symbols are unavailable for Windows. The focused harness bypassed only the unrelated APFS/LZFSE path.
- `gofmt` was run on `camera.go` and `camera_test.go`.
- Android branding XML resources were generated and XML-parsed successfully.
- `git diff --check` passed earlier; rerun after this branding/documentation pass.

## 9. Not yet done

- No arm64e provider build: this Windows host has no Xcode/iOS SDK. A macOS host with Xcode 27.2/iOS SDK is required.
- No APK build after the latest source/branding changes.
- No updated app installed on the phone.
- ADB was disconnected at the end of the prior camera work.
- No live verification that ModuleInfo reads succeed, synchronized group is accepted, or 0.5× selects Camera2 physical ID `2`.
- No verification of the new Android icon, system splash or in-app wordmark on the handset.
- No commit or push.

## 10. Exact next verification sequence

1. On a macOS/Xcode 27.2 host, inspect the diff and build `scripts/build-camera.sh`; verify the group class-ID symbol and provider ABI link.
2. Run the fwprep camera tests in a supported host environment and build the Android APK with the Android SDK/NDK.
3. Install the APK with `adb install -r` (do not uninstall either the LUNAI package or the official iDroid reference package).
4. Boot and inspect logs: successful ModuleInfo copy, D27 sensor IDs, sync-group creation, CMCapture discovery of Back Dual Wide Camera, no "Could not find sync group".
5. Select 0.5× and confirm physical camera ID `2`; select 1× and confirm ID `5`; ensure frames continue. Verify full-size stills remain 4000×3000 / 4080×3060.
6. Measure the actual startup zoom before changing calibration. Test Photo first; then Video.
7. Once the regenerated profile is authoritative and verified, remove the temporary keep-profile marker and revert its preservation guard.
8. Verify the launcher, themed icon, Android system splash and LUNAI guest boot splash on-device.
9. Re-run all available host tests, `git diff --check`, inspect `git status`, then prepare a clean review. Do not commit/push without an explicit request.

---

**Handoff rule:** keep telephoto deferred; fix the iOS main + ultra-wide synchronized path first. Treat all provider changes as candidates until compiled, installed and observed in the guest.
