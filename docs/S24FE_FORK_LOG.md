# LUNAI / Galaxy S24 FE — Xclipse 940 Engineering Log

Target hardware: **Samsung Galaxy S24 FE (`SM-S721B` / `s5e9945` / Xclipse 940)**, 8 GB RAM, Android 17 (API 37), kernel `6.1.162-android14-11`.
Base fork branch: `xclipse-s24fe` (branched from `upstream/main` at `cf4c80a`, 33 commits ahead of `v0.6`).
Android package: `dev.xclipse.runner` (display name `LUNAI`; stable for the existing installation), per [BRANDING.md](../BRANDING.md).

---

## 1. Audit of `upstream` Commits Between `v0.6` and `cf4c80a`

Every commit between `v0.6` and `upstream/main` (`cf4c80a`) was audited for artificial limits or resolution/performance downgrades:

| Commit | Summary | Decision | Notes / Rationale |
|---|---|---|---|
| `61f181a` | `app/camera: reuse preview stream for stills on 8 GB devices (#907)` | **REMOVED** | Added `constrainedMemory()` (`<= 9 GiB`), which downgraded still captures on 8 GB devices from sensor resolution (`4080×3060`) to `1440×1080` preview size. S24 FE already ran full `4080×3060` / `3648×2736` in `v0.6`. Restored full `BURST_CAPTURE` still resolution (`4080×3060` wide, `4000×3000` ultra-wide, `3648×2736` front), keeping `handleConfigureFailure()` fallback if a multi-stream session rejects paired still readers. |
| `2578e0c` | `gpu: keep frame-critical threads ahead in a capped hint session (#1176)` | **KEPT** | Performance upgrade: ranks `reims-vgpu.wind`, `m2v-submit`, `m2v-complete`, `gpu-service`, `display-link` ahead of background shader-compile workers, and rate-limits `/proc/self/task` scans to 500 ms. |
| `26d5f75` | `gpu: cap the frame hint session at 32 threads (#1047)` | **KEPT** | Safety fix, not a GPU throttle: prevents PowerHAL 128-byte (32-TID) buffer overflow kernel panics (#983). |
| `fe56b72` | `gpu-host: keep page reclamation off the queue completion lock (#1039)` | **KEPT** | Performance upgrade: removes page reclamation from the queue completion lock. |
| `105fea0` | `gpu-host: reduce texture size cache lookup and promotion costs (#1028)` | **KEPT** | Performance upgrade: lowers texture size cache overhead. |
| `36e35e3` | `gpu-host: return context slots and resource IDs before reclaiming pages (#1188)` | **KEPT** | Stability/memory lifecycle fix in `gpu-host`. |
| `bab8d81` | `gpu-host: measure how long a completion takes to be seen (#707)` | **KEPT** | Instrumentation only; helpful for diagnosing Xclipse `0x107` (`WaitCompletions`) stalls. |
| `29a119f` | `app: pack Camera2 preview and still frames into NV12 in fewer passes (#1019)` | **KEPT** | Performance upgrade (`CameraYuv.java`) for faster YUV→NV12 packing/rotation. |
| `e997ae2`, `5fb93d9` | Backdrop landscape sampling & `metal2vulkan` narrow unsigned-to-float fix | **KEPT** | Correctness fixes in GPU rendering. |
| `2c7fbb6`, `eb13af7`, `df69235`, `ea0fcc8`, `2abe162`, `a48ca9c`, `0210e26`, `34f9844`, `40eeb00` | App/panel/fwprep fixes (screen timeout only when iOS screen is off, faster `fwprep`, crash summaries, IPA space checks) | **KEPT** | No active-performance downgrades found. |
| `cf4c80a`, `527da26`, `4ccb628`, `1f8fd85`, `3bf3777`, `5775efd`, `1400566`, `f227a0b`, `4ec9cf9`, `83e14d8`, `7b154ad`, `a2b7a0b`, `4036c75`, `0eb1224` | Kernel (`setitimer`, `NECP`, `EV_CLEAR`, `AppleKeyStore`, `/.nofollow/`, haptics) & on-demand daemon fixes | **KEPT** | XNU parity & daemon readiness improvements. |

### Pre-`v0.6` Camera Item Noted for Future Testing
* `23bca69` (already in `v0.6`): trims `AVCaptureDeviceCommonSettings.initialMemoryPoolSizeDistributionsMB` (`Default: 8, RealTime: 24, WriteCombine: 4`) and disables Apple Neural/SoftISP flags (`softISPSupported`, `smartCameraSupported`, `BackgroundBlurSupported`, etc.) in `tools/fwprep/camera.go`. Kept for now because Camera2 supplies already-ISP-processed NV12 frames; revisit only if portrait/effects pipelines are needed later.

---

## 2. S24 FE Camera Hardware Measurements (`SM-S721B`)

Measured directly via `dumpsys media.camera`, `CameraManager`, and live `CamProbe` on device:

* `getCameraIdList()` exposes `[0, 1, 2, 3]` (`20, 21, 23, 52, 56, 58` are hidden/vendor-only):
  * `ID 0` (`BACK`, `LOGICAL_MULTI_CAMERA`): `zoomRatioRange = [0.57, 10.0]`, `getPhysicalCameraIds() = [2, 5, 6]`:
    * `2`: `1.74 mm`, f/2.2, `4000×3000` (`4.48×3.36 mm`), fixed focus (`af=0`) — **12 MP Ultra-Wide**
    * `5`: `5.40 mm`, f/1.8, `4080×3060` (`8.16×6.12 mm`), AF + OIS — **12.5 MP Main Wide**
    * `6`: `7.00 mm`, f/2.4, `3264×2448` (`3.65×2.74 mm`), AF + OIS — **8 MP 3× Telephoto** (only reachable via `ID 0`)
  * `ID 1` (`FRONT`): `3.21 mm`, f/2.4, `3648×2736` (`4.45×3.34 mm`) — **10 MP Front**
  * `ID 2` (`BACK`): standalone Ultra-Wide (`1.74 mm`, `4000×3000`); conflicts with `ID 0` if opened as a separate `CameraDevice`.
  * `ID 3` (`FRONT`): `3.21 mm`, f/2.4, `3280×2268`.
* Live `CamProbe` verification on `ID 0`:
  * `CONTROL_ZOOM_RATIO = 0.57f` → `LOGICAL_MULTI_CAMERA_ACTIVE_PHYSICAL_ID = "2"` (frame 1).
  * `CONTROL_ZOOM_RATIO = 1.0f` → `ACTIVE_PHYSICAL_ID = "5"`.
  * Concurrent `OutputConfiguration`s `setPhysicalCameraId("5")` + `setPhysicalCameraId("2")` on `ID 0` → `CONCURRENT_PHYS 5+2 CONFIGURED OK!`.
  * `OutputConfiguration.setPhysicalCameraId("6")` on `ID 0` → `PHYS_6 CONFIGURED OK!`, `activePhysicalId=6 focal=7.0`.

---

## 3. Changes on `xclipse-s24fe` & Verification Status

* **Multi-camera & zoom:** `app/src/dev/idroid/panel/CameraLink.java`, `kernel/bsd.cpp`, `tools/fwprep/camera.go`, `tools/fwprep/camera_test.go`, `guest/camera/provider.m`, `spikes/camera/test-stream.py`.
* **LUNAI branding & CI:** visible label `LUNAI` with the supplied crescent/Android/leaf icon and PROJECT LUNAI wordmark; `dev.xclipse.runner` is retained as the installed package ID. Launcher, themed icon, Android system splash, in-app splash, app strings and workflow artifact labels use LUNAI.
* **Verified locally:**
  * `aapt2` + `javac --release 8` + `d8` (`classes.dex` built cleanly, exit `0`).
  * Host Java unit tests (`TorchLinkTest`, `IpaSpaceTest`, `InstallJobsTest`) passed.
  * `CameraLink.capabilities()` executed live on S24 FE returning `4080×3060` (`Back Camera`), `4000×3000` (`Back Ultra Wide Camera`), `3648×2736` (`Front Camera`).
* **Pending GitHub Actions (`xcode-27`) + device test:**
  * `tools/fwprep/camera.go` (`go test`), `kernel/bsd.cpp` (`ikernel`), `guest/camera/provider.m` (`ISP.mediacapture`), and end-to-end iOS `Camera.app` testing on S24 FE.


## 4. LUNAI brand and current dual-wide status (2026-12-13)

The visible app name is now LUNAI. The launcher, monochrome icon, Android system splash and in-app guest boot splash use the new supplied crescent/Android/leaf icon and PROJECT LUNAI wordmark. Editable source artwork is under assets/lunai-*.svg and the Android vector resources are generated by tools/gen_lunai_branding.py. The manifest label is LUNAI. Internal package dev.xclipse.runner and Java namespace dev.idroid.panel have been retained to preserve the current installation and guest compatibility. See BRANDING.md.

The Camera2 path is verified independently of CMCapture: main physical ID 5 delivers full stills at 4080×3060; ultra-wide physical ID 2 delivers 4000×3000; simultaneous logical-camera physical streams were previously configured successfully. The installed guest log showed ModuleInfo -12787 and a missing synchronized group, which disables Back Dual Wide Camera and forces a BackWide fallback.

The current source patch uses S24 FE D27 IDs (Back 0x0703, BackSuperWide 0x0772, Front 0x0714), an iOS 27 ModuleInfo/ModuleFocusID contract cross-checked against OneiOS (MIT), additional output graph negotiation and a candidate synchronized CoreMedia group. The profile generator now preserves original D27 format/depth metadata. The focused generator tests against the real D27 profile passed, as did Java host tests. The provider and APK have not been built/installed since these edits; runtime dual-wide operation remains unverified. Do not describe 0.5× as fixed. Telephoto remains deferred.
