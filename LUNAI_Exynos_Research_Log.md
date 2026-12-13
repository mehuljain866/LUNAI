# LUNAI on Galaxy S24 FE — Exynos / Xclipse Research Log

**Last updated:** 2026-12-13 13:36 IST
**Primary device:** Samsung Galaxy S24 FE — SM-S721B — Exynos 2400e (S5E9945) — Xclipse 940 — 8 GB RAM
**Android environment:** Android 17 / API 37; kernel 6.1.162-android14-11
**Guest environment:** iOS 27.2.1 (24B156), iPhone14,7 identity
**Project fork:** [mehuljain866/LUNAI](https://github.com/mehuljain866/LUNAI)
**Active branch:** `xclipse-s24fe`
**Upstream:** [tiann/iDroid](https://github.com/tiann/iDroid)

> This is the persistent research record for the S24 FE / Xclipse 940 work. Keep it factual: distinguish observed symptoms, source-code findings, measurements, hypotheses and verified fixes. Update this document and [NEXT_STEPS.md](NEXT_STEPS.md) as work progresses. Read [handoff.md](handoff.md) first for the latest live debugging context, and follow [AGENTS.md](AGENTS.md), [CONTRIBUTING.md](CONTRIBUTING.md) and [TRADEMARKS.md](TRADEMARKS.md) before changing source or committing.

---

## 1. Project objective and workstreams

The immediate target is a stable, usable LUNAI experience on the Galaxy S24 FE. Work is split into independent tracks so that camera faults do not get confused with graphics faults.

1. **Camera integration (current highest priority):** make the S24 FE main + ultra-wide pair work as one iOS Back Dual Wide Camera, with a working front camera. Resolve the CMCapture ModuleInfo and synchronized-group failures. Dedicated telephoto support is deliberately deferred.
2. **Xclipse 940 GPU stability and performance:** establish a repeatable baseline against official iDroid 0.6; diagnose frame drops, long GPU waits, pipeline compilation and cache behavior; tune Xclipse-specific workarounds only with controlled tests.
3. **Build and firmware integration:** keep the fork packaging, firmware preparation, CI and side-by-side installation reliable.
4. **Apple Account / App Store / FaceTime:** later investigation. Device identity alone does not provide missing Apple hardware credentials or services; FaceTime also needs a working microphone path.
5. **Broader Exynos/Xclipse support:** defer until the S24 FE is stable. Avoid device-specific hacks until a generic path is ruled out.

## 2. Current repository and worktree state

### Git state checked on 2026-12-13

- Branch: `xclipse-s24fe`
- HEAD: `dd4dedf` — `ci: supply fallback VERSION_NAME when fork has no release tags`
- Previous fork commit: `7cf7ad0` — `camera: add rear ultra-wide, zoom/3x telephoto, and fork packaging`
- Base: `cf4c80a` on `upstream/main`
- Remotes: `origin` = this fork; `upstream` = `tiann/iDroid`.
- At the latest local status check, `app/src/dev/idroid/panel/CameraLink.java` was modified but uncommitted, and `handoff.md` was untracked. Both predate this documentation update and must be preserved.
- No source code, APK, firmware, device configuration or Git history was changed while creating this log and the next-steps file.

### Existing local CameraLink changes (from handoff.md)

The local worktree contains changes not yet present in `dd4dedf`:

1. Removed the `constrainedMemory()` still-resolution cap for the 8 GB phone.
2. Corrected `startOrReconfigure()` ordering so the old camera is released before preparing new `ImageReader` instances when switching CameraDevice IDs. The previous order could close newly created readers.
3. Hardened `onDisconnected()` / `onError()` handling against stale CameraDevice callbacks.

These changes are important and should be reviewed and tested before any further CameraLink refactor. Do not reset, overwrite, stash-drop or checkout over them. Inspect `git diff -- app/src/dev/idroid/panel/CameraLink.java` before editing.

### Installed app separation

- Official app: `dev.idroid.panel` (iDroid 0.6), retained as the reference/rollback app.
- Fork app: `dev.xclipse.runner` (now displayed as `LUNAI`), with its own app-private firmware root and GPU cache. The package ID is retained for update-in-place compatibility.
- Do not uninstall the official app.
- Do not uninstall the fork to iterate. Use `adb install -r` with the persistent local signing key when rebuilding the fork.
- Different package IDs mean different app data directories and potentially different GPU pipeline caches; this is a hypothesis to test, not yet a proven cause of the performance gap.

## 3. Device and camera hardware inventory

The S24 FE exposes logical rear camera ID `0`, whose physical camera IDs are `2`, `5` and `6`.

| Logical / physical ID | Role | Hardware / reported format | Notes |
|---|---|---|---|
| Logical `0` | Rear logical multi-camera | Zoom ratio range `[0.57, 10.0]` | Correct device to open for rear physical sensor routing |
| Physical `5` | Main wide | 5.40 mm, f/1.8, 4080×3060, AF + OIS | Main 1× camera |
| Physical `2` | Ultra-wide | 1.74 mm, f/2.2, 4000×3000, fixed focus | 0.5× camera; also appears as a standalone camera ID but conflicts with logical ID 0 |
| Physical `6` | 3× telephoto | 7.00 mm, f/2.4, 3264×2448, AF + OIS | Reachable through logical ID 0; not to be opened as an independent CameraDevice |
| Logical `1` | Front | 3.21 mm, f/2.4, 3648×2736 | Main front sensor |
| Logical `2` | Standalone rear UW | 1.74 mm, 4000×3000 | Conflicts with logical rear ID 0 |
| Logical `3` | Alternate front | 3.21 mm, 3280×2268 | Secondary front entry |

The inventory and direct Camera2 checks are recorded in the local [S24 FE fork audit](docs/S24FE_FORK_LOG.md) and [engineering handoff](handoff.md).

### Direct Camera2 tests recorded in the project notes

- Logical ID `0` with `CONTROL_ZOOM_RATIO = 0.57f` selected physical ID `2`.
- Logical ID `0` with `CONTROL_ZOOM_RATIO = 1.0f` selected physical ID `5`.
- Concurrent outputs pinned to physical IDs `5` and `2` configured successfully in the probe.
- An output pinned to physical ID `6` configured successfully; probe reported active physical ID `6`, focal length 7.0 mm.

This validates the basic Android HAL capability. It does not validate the iOS provider, Camera.app device selection, socket 006 or end-to-end camera switching.

## 4. Camera architecture in this fork

The camera path is:

1. Android `CameraLink.java` discovers Camera2 characteristics and opens the logical / physical camera.
2. The Android app creates preview and still `ImageReader` surfaces, converts frames to NV12 and sends them through a local socket.
3. `kernel/bsd.cpp` maps guest device paths to modes:
   - `/dev/idroid-camera-stream` → mode `5` (rear main/logical)
   - `/dev/idroid-camera-ultrawide-stream` → mode `6` (rear ultra-wide)
   - `/dev/idroid-camera-front-stream` → mode `7` (front)
4. Guest `provider.m` creates iOS-facing camera/stream objects and sends still / zoom commands through the socket.
5. `tools/fwprep/camera.go` edits the iOS D27 `AVCaptureSession.plist` to expose the available sensors and profile entries.

Relevant files:
- `app/src/dev/idroid/panel/CameraLink.java`
- `app/src/dev/idroid/panel/CameraYuv.java`
- `guest/camera/provider.m`
- `kernel/bsd.cpp`
- `tools/fwprep/camera.go`
- `tools/fwprep/camera_test.go`
- `spikes/camera/test-stream.py`

### Protocol details currently in source

- Modes: `5 = BACK`, `6 = BACK_ULTRAWIDE`, `7 = FRONT`.
- Commands: `1 = STILL`, `2 = ZOOM`.
- Zoom command carries a little-endian 32-bit float.
- Android stores the requested rear zoom in `Client.zoom`; the guest stores it in `StreamState.zoom`.
- The guest provider advertises `Back Camera`, `Back Ultra Wide Camera` and `Front Camera` as streams.
- The Go firmware preparation code also reactivates a `Back Dual Wide Camera` logical profile entry from the iPhone template.

## 5. Camera findings: actual symptoms and profile clues

### Observed in the running fork (from handoff.md)

1. Direct socket test for mode `005` (rear main) delivered 1440×1080 preview and 4080×3060 still frames.
2. Direct socket test for mode `007` (front) delivered 1440×1080 preview and 3648×2736 still frames.
3. An earlier direct socket test for mode `006` (rear ultra-wide) returned zero bytes. This was superseded by later on-device Camera2/socket probes: mode `006` subsequently delivered the ultra-wide preview and full-resolution still stream, and simultaneous wide + ultra-wide sessions configured successfully.
4. Current user report: Photo and Video appear to start at about 2×; selecting 1× uses the main sensor. 0.5× appears in some modes but selecting it stalls/blurs/blacks the preview; returning to 1× restores the main feed after about 3–4 seconds. The 5× control is digital. Telephoto is not part of the current repair.
5. An earlier Android log showed `CameraService::binderDied` for a process, followed later by `lmkd` reclaiming processes after a low-memory watermark event. The preceding log buffer had rolled over, so the cause of the death is unknown. Do not call this a confirmed cause of the black preview.

### Firmware D27 profile calibration clue

The existing iPhone D27 template's `Back Dual Wide Camera` entry is recorded in `handoff.md` with:

- `synchronizedStreamsBaseZoomFactorOverrides`:
  - `PortTypeBack = 1.9358`
  - `PortTypeBackSuperWide = 1.0`
- `scaleAdjustmentsByGDCStrength["50"] = 0.9907`
- Recorded ratio: `0.9907 / 1.9358 = 0.51178`.

This is highly relevant to the initial 0.5× / 1× / 2× UI behavior. It suggests that the iPhone camera profile applies a wide-camera calibration/base zoom factor rather than using the Android bridge's initial zoom value directly. It is a clue, not yet a proven explanation for the steady 2× UI. Inspect the exact generated profile inside the installed fork root and observe the runtime-selected logical device and port before changing calibration fields.

### Camera zoom defaults

- Android `Client.zoom` initializes to `1.0f`.
- Guest `StreamState.zoom` initializes to `1.0f`.
- Therefore, the bridge source reviewed so far does not intentionally start at 2×.
- Do not force 0.5× by changing either default. That could make the wrong stream appear under an iOS zoom label and would hide the real problem.

### Telephoto (deferred)

The S24 FE exposes a telephoto sensor as Camera2 physical ID `6`, but the user explicitly asked to ignore telephoto while the rear wide + ultra-wide path is repaired. Do not spend time validating or changing the 3× physical-camera switching path during this work. iPhone14,7 itself has no dedicated native telephoto camera. Keep the existing code/data as-is until the dual-wide repair is complete.

### Do not confuse the two ultra-wide tests

- The Camera2 probe's ability to pin physical ID `2` on logical ID `0` is verified.
- The later on-device mode `006` probes show Android sensor streaming is available. The outstanding failure is the iOS CMCapture virtual dual-wide graph: ModuleInfo lookup and synchronized-group discovery.

## 6. GPU / Xclipse 940 findings

### Confirmed hardware rendering

Earlier device diagnostics and `gpu-host.log` establish that the S24 FE's Samsung Vulkan driver was opened by the GPU host and that guest iOS processes submitted command buffers. The logs include GPU execution timings, render passes, draws, blits and compute dispatches. Hardware GPU use was therefore confirmed in that captured session; the current problem is stability and performance, not simply proving that a GPU exists.

The diagnostic notes identify Samsung XGL/SUMD driver 25.3.3 (hash `9d9e5e5dc2`) and PAL backend `SPAL`. Use the current device logs to reconfirm driver versions before comparing a later run.

### What the fork-specific commits changed

The fork's camera / packaging commits do not introduce a new GPU translator or GPU-host implementation. The GPU runtime is inherited from upstream. The normal app startup still uses Samsung's system Vulkan driver first.

- Do not force Qualcomm Turnip on Xclipse. The bundled Turnip path in this project is for Adreno devices and is not the Xclipse fix.
- The independent [Xclipse RADV driver project](https://github.com/aaditya-v-more/xclipse-driver) was identified as a research candidate, not a drop-in iDroid driver. Evaluate only after a clean stock-driver baseline and an explicit compatibility/build investigation.
- iDroid PR [#706](https://github.com/tiann/iDroid/pull/706) concerns shader compilation stalls on Exynos. It is relevant background, not a complete fix. Test the exact current branch/patch and the current driver rather than assuming a timeout addresses every wait path.

### Runtime guest workarounds in Gpu.java

The app currently sets the following guest environment workarounds:

- `CA_DISABLE_PRECOMPILED_PIPELINES=1`
- `CA_DISABLE_COMPRESSED_CG_IMAGES=1`
- `RB_DISABLE_GPU=1`
- `CA_DISABLE_COMPUTE_BLUR=1`
- `CA_DISABLE_BACKDROP_COMPUTE=1`

The normal APK allows `cameracaptured` on the GPU when the ISP provider file is installed; it only excludes the process when the provider is absent. The app source says the refusal-cache handles repeated camera pipeline creation attempts. This is distinct from the separate development script's older Adreno-oriented comments.

Treat each workaround as a separate experiment. Preserve the current default baseline and change only one flag per run, with a rollback path and a correctness check.

### Performance hypotheses to test (not confirmed)

- The original app and fork have separate private directories and therefore separate pipeline caches. First launch may be cold; performance may improve after shader / pipeline work warms the cache.
- Frame drops may be affected by GPU queue completion waits, refused Metal pipelines, resource-copy paths, CPU frequency management, display refresh mismatch or thermal state.
- The camera bridge's session reconfiguration and NV12 conversion may affect camera transitions and preview frame rate.
- The two fork commits do not themselves alter the GPU translation patches, so do not assume the new GPU code is at fault without comparing actual source / runtime options.

### Benchmark requirements

Use a fixed baseline and record:
- app package (official vs fork)
- iOS zoom/render scale (use 1× as the main-camera baseline; 0.5× is the failing ultra-wide selection; capture the apparent 2× startup state separately)
- screen refresh rate
- battery / thermal condition and time since boot
- cold vs warm pipeline cache
- same scene / UI action
- FPS or frame timings, GPU-host log, ikernel log, Android logcat

## 7. Build / CI status

- Commit `7cf7ad0` originally built the GPU library, Metal bundle, GPU host, Turnip package, ikernel and camera provider, then failed at APK version naming because the branch had no tag and generated `0.0-unknown`.
- Commit `dd4dedf` added a fallback version name for non-tag fork builds.
- GitHub Actions run [49068303638](https://github.com/mehuljain866/LUNAI/actions/runs/49068303638) completed successfully.
- A successful CI build establishes build/package success, not end-to-end Camera.app or Xclipse performance success.

## 8. Other known workstreams (deferred)

### Apple Account / App Store / FaceTime

Earlier research found that several Apple services are pruned or disabled in the prepared environment. Restoring individual daemons may be testable, but login success also depends on services and device credentials. FaceTime additionally needs microphone capture; the inspected audio path currently covers speaker playback, not a complete microphone route. Keep this separate from camera and GPU fixes.

### Language choices

Keep the existing division:
- Android app and Camera2: Java
- kernel / host integration: C++
- firmware preparation: Go
- guest camera provider: Objective-C / Objective-C++
- GPU runtime / Metal-to-Vulkan translation: Rust plus C/C++ host integration

There is no measured reason for a wholesale language rewrite.

## 9. Evidence quality and testing cautions

- A reported physical camera ID in Camera2 capture results is stronger evidence than the UI zoom label.
- A successful session configure is not proof that frames reach the guest socket.
- A non-empty socket stream is not proof Camera.app selected that device correctly.
- A GPU host starting is not proof every Metal pipeline is supported.
- A smooth UI impression is not a frame-rate benchmark.
- `adb shell -T` can corrupt binary frame bytes in the Windows test workflow (CR/LF / PTY handling). Perform socket byte-level validation inside the device using `run-as dev.xclipse.runner sh -c ...`; do not pipe the binary stream through a PTY.
- Save the logcat, GPU-host and ikernel logs before restarting / reopening the app if the event may be lost on the next boot.
- Do not commit or upload extracted Apple firmware binaries, plists, shared caches, keys, certificates or other prohibited materials. Keep firmware-derived artifacts local and git-ignored, following [CONTRIBUTING.md](CONTRIBUTING.md).

## 10. Source and project reference index

- [Fork repository](https://github.com/mehuljain866/LUNAI)
- [Fork branch](https://github.com/mehuljain866/LUNAI/tree/xclipse-s24fe)
- [Upstream iDroid](https://github.com/tiann/iDroid)
- [S24 FE fork audit](docs/S24FE_FORK_LOG.md)
- [Current engineering handoff](handoff.md)
- [Next steps](NEXT_STEPS.md)
- [CameraLink.java](app/src/dev/idroid/panel/CameraLink.java)
- [CameraYuv.java](app/src/dev/idroid/panel/CameraYuv.java)
- [Guest camera provider](guest/camera/provider.m)
- [Kernel camera paths](kernel/bsd.cpp)
- [Camera firmware preparation](tools/fwprep/camera.go)
- [GPU app startup](app/src/dev/idroid/panel/Gpu.java)
- [GPU architecture](gpu/README.md)
- [GPU development boot](scripts/boot-gpu.sh)
- [S24 FE-specific RADV research project](https://github.com/aaditya-v-more/xclipse-driver)
- [Exynos shader stall PR](https://github.com/tiann/iDroid/pull/706)

---

## 11. Update history

### 2026-12-13 — Initial research and fork review
- Recorded the S24 FE / Exynos 2400e / Xclipse 940 identity and the iDroid GPU architecture.
- Recorded existing GPU evidence and the requirement to distinguish hardware acceleration from stable/fast rendering.
- Audited the `xclipse-s24fe` public branch and its two fork-specific commits.
- Recorded the CI version-name failure and subsequent successful build.
- Inspected the Java Camera2 bridge, guest camera provider, firmware preparation logic and GPU runtime options.

### 2026-12-13 — Merged local engineering handoff findings
- Added the actual socket test result: main mode 005 and front mode 007 return frames; ultra-wide mode 006 returns zero bytes.
- Added the live Camera.app symptom: briefly shows 0.5× / 1×, then changes to 2× and black preview across modes.
- Added the D27 dual-wide base zoom override and GDC scale adjustment as a key calibration clue.
- Recorded local uncommitted CameraLink fixes and the requirement to preserve them.
- Updated the immediate priority from general camera mapping to the isolated mode-006 data path and Camera.app black-preview failure.
- Added the warning about binary socket tests via `adb shell -T`.


## 12. Camera follow-up — dual-wide profile is now the primary blocker (2026-12-13)

### Superseded socket status

The earlier note that mode 006 returned zero bytes has been superseded by the updated `handoff.md`. Newer tests record:
- mode 005 main: physical ID 5; 1440×1080 preview and 4080×3060 still.
- mode 006 ultra-wide: logical camera 0 / physical ID 2; 1440×1080 preview and 4000×3000 still.
- modes 005 and 006 concurrently: 109,642,039 bytes per stream with no `onConfigureFailed`.
- mode 007 front: 1440×1080 preview and 3648×2736 still, with a successful rapid rear-to-front switch.

Therefore the current issue is not basic Android Camera2 sensor access or the local mode-006 socket transport.

### Current D27 Camera.app failure

The newest handoff contains two traces. Trace 1 reported a missing ultra-wide format name and then `defaultActiveFormat != NULL` while creating `BuiltInDualWideCamera`, followed by fallback to `BackWide`. Trace 2 aligned the format names (12MP plus 1080p30 / 720p30), removed the missing-format message, but retained the active-format assertion, a FormatDescription `-12710` error, and the dual-wide fallback.

Static inspection of `tools/fwprep/camera.go` found that the generator gives the virtual `Back Dual Wide Camera` only an `AVCaptureDeviceFormats` dictionary whose format values are empty. It currently omits virtual dual-wide session presets and does not copy through the original format-level metadata. The test `tools/fwprep/camera_test.go` validates the presence/count of four devices, but not the content or completeness of the virtual dual-wide format. This is the strongest source-level candidate found for the active-format failure; it must still be checked against the real D27 template and on-device experiment.

Experiment A (`task-845`) reportedly adds `MultiCamSupported: true` to the 12MP format and restores `WideAsStatsMasterEnabled: true` and `SpatialOverCaptureSupported: true`. The outcome and generated plist were not present in the offline worktree or recent Desktop Commander history, so the experiment remains **unknown**, not passed or failed.

### User's latest camera observations

- Photo/video open at apparent 2×, with 1× selectable; 1× selects the main rear camera, not ultra-wide.
- 0.5× is visible in panorama, slow-motion and time-lapse. Selecting it stalls/blurs the picture; returning to 1× restores the feed after about 3–4 seconds.
- 5× appears to be a digital crop, not the dedicated 3× telephoto.
- Cinematic does not have a relevant zoom selector.

The D27 profile's recorded wide / super-wide synchronized base zoom factors (1.9358 / 1.0) and GDC scale adjustment (0.9907) may affect the apparent 2× mapping. They do not prove why the app starts there. The Android `Client.zoom` and provider `StreamState.zoom` both initialize to 1.0, so the host bridge does not hardcode a 2× initial zoom; the zoom value Camera.app sends at startup must be captured. The immediate verified failure is the virtual dual-wide default-format discovery and fallback.

### iPhone14,7 identity assessment

Apple's iPhone 14 specification lists a main and ultra-wide rear camera, 2× optical zoom out and up to 5× digital zoom; it has no dedicated telephoto module. The identity therefore matches the guest UI's lack of a native separate 3× camera and is consistent with a 5× digital zoom control. However, iPhone 14 supports ultra-wide, so the identity itself is not a sufficient explanation for the failed 0.5× path.

The Android bridge does contain code to pin rear output configurations to physical camera ID 6 once a sufficiently large zoom request reaches `setZoom()`. No live evidence yet confirms that Camera.app sends the expected value or that the active physical ID becomes 6. Test at 1×, 3× and 5× and correlate provider logs with Camera2 capture results.

References: [Apple iPhone 14 specifications](https://support.apple.com/en-in/111850); [Samsung Galaxy S24 FE specifications](https://www.samsung.com/in/smartphones/galaxy-s/galaxy-s24-fe-graphite-128gb-sm-s721bzkbins/).

### Review limitations and next action

At the time of review, ADB listed no connected devices. The named on-device artifacts (`task-845`, `trace_test2.txt`, generated camera profile) could not be retrieved; the visible local project folder also did not contain those files. No source code or device configuration was changed. The next step is to reconnect the S24 FE, retrieve those exact artifacts, and only then modify `camera.go` / `camera_test.go` based on the experiment result.
## 13. Camera root cause and local source patch — 2026-12-13

### Installed runtime evidence

The current installed guest log confirms the following CMCapture failure chain: ModuleInfo property reads fail with -12787; D27 sensor IDs resolve null; CMCapture cannot find a synchronized group for Back + BackSuperWide; Back Dual Wide Camera is disabled; Camera.app falls back to BackWide. Runtime CaptureSourceInfo contains individual Back, Back Ultra Wide, and Front sources but no virtual Back Dual Wide source. The provider also rejects Apply3AWindowSettings, AEWindowParams, and AFWindowParams writes with -12787.

This is direct evidence for why 0.5x fails even though Android Camera2 mode 006 can deliver ultra-wide frames. The problem is the iOS-facing ISP provider contract and virtual dual-wide group, not the initial Android sensor discovery.

### Sensor IDs

Android physical IDs: logical rear camera 0 / physical 5 = main; logical rear camera 0 / physical 2 = ultra-wide. D27 CameraSetup DefaultSensorIDs are different: Back 0x0703, BackSuperWide 0x0772, Front 0x0714. The source patch adds those D27 IDs to ModuleInfo and keeps Camera2 IDs unchanged.

### Profile generator bug

The original D27 Back Dual Wide profile includes useful metadata and DepthDataFormats. The generated profile discarded this by replacing format entries with empty dictionaries. The generator patch now retains original metadata for the common formats, retains depth format definitions, adds the validated dual-wide 12MP flags, and supplies the generated wide-camera session presets.

### Provider changes

The guest provider now contains a derived CoreMedia synchronized group with the Back and BackSuperWide streams and Back as its synchronization master. It publishes the group through SupportedSynchronizedStreamsGroups. It also exposes ModuleInfo, FocalLengthCharacterization, WhiteBalanceGain, MaxZoomFactor, ZoomFactor/VideoZoomFactor, and the three observed iOS 27 3A properties. Provider logs now print D27 sensor IDs, sync-group creation, and zoom values.

CameraLink logs the received guest zoom, the ratio applied to Camera2, and changes in LOGICAL_MULTI_CAMERA_ACTIVE_PHYSICAL_ID. This will prove whether 0.5x/1x actually selects physical 2/5 and what value Camera.app sends on startup.

### 2x default

The installed camera preference file contains no general Photo/Video startup 2x preference. The explicit 2.0 value found was CAMUserPreferencePortraitModeRearZoomValue, which is Portrait-specific. Both provider and Android zoom states initialise to 1.0. The D27 base zoom overrides remain Back=1.9358 and BackSuperWide=1.0. The most likely current explanation is the failed virtual dual-wide source and fallback to BackWide; confirm with the new runtime zoom logs before changing calibrations.

### External references

Apple WWDC19 session 249 distinguishes a virtual camera from synchronized camera outputs: https://developer.apple.com/videos/play/wwdc2019/249/.

OneiOS has useful iOS 27 ModuleInfo and FocalLengthCharacterization work, but its public camera README says synchronized multi-camera groups are not implemented. It is a metadata/provider reference, not a finished Android dual-camera port: https://github.com/akshaynexus/OneiOS/tree/main/userland/camera.

### Validation status

Local edits: guest/camera/provider.m, scripts/build-camera.sh, tools/fwprep/camera.go, tools/fwprep/camera_test.go, and diagnostic logging in CameraLink.java. The prior CameraLink lifecycle changes and temporary GuestFiles marker remain intact.

No build or device test was run for these edits. This Windows workstation lacks xcrun/iOS SDK, clang, Go, WSL and Docker; ADB disconnected before validation. The delimiter check and git diff --check passed. The synchronized-group/provider implementation remains an uncompiled candidate patch, not a confirmed fix. No commit or push was made.
### 2026-12-13 12:14 IST — final source review refinement

Cross-checking OneiOS's later iOS 27 ModuleInfo fix showed ModuleFocusID and ModuleIRFilterID should both be zero; ModuleLensID, ModuleActuatorID, and ModuleIntegratorID match the D27 sensorID. The provider patch has been corrected accordingly. The fwprep test now also asserts that the two 12MP depth companions are retained.

The group implementation follows the iOS CMCapture wrapper's observed contract: SupportedStreams and SynchronizationMaster are read during BWFigCaptureSynchronizedStreamsGroup initialization, and the group is matched by its member FigCaptureStream objects. This still requires build/device validation; the class-ID symbol and property vtable have not been compiled on this Windows machine.

## 14. LUNAI identity, OneiOS contract review and current validation — 2026-12-13 13:36 IST

### Product branding

The fork's visible product name is now LUNAI. The supplied crescent/Android/leaf icon and PROJECT LUNAI wordmark are stored as SVG sources in assets/ and rendered to Android VectorDrawables by tools/gen_lunai_branding.py. The Android manifest label, English/Chinese visible strings, adaptive launcher layers, Android 12+ system splash, and in-app guest boot splash now use LUNAI. Android vector XML resources were regenerated and parsed successfully.

The installed Android package dev.xclipse.runner and Java namespace dev.idroid.panel were deliberately retained. Internal service identifiers, guest filesystem paths and sockets remain unchanged for compatibility. In the subsequent repository-rename pass, the GitHub slug was renamed from `mehuljain866/iDroid-Xclipse` to `mehuljain866/LUNAI` (branch `xclipse-s24fe` kept). The inherited site/ and idroid.run Pages workflow have not been touched.

### OneiOS implementation comparison

The OneiOS checkout at c801314e0f97ca7f1fbd4cc4446667c5462ecf19 (MIT) was inspected on the Windows development machine. Its iOS 27 camera provider documents that ModuleFocusID must be nonzero for the CMCapture focal-length lookup path; its implementation uses ModuleLensID, ModuleActuatorID and ModuleIntegratorID matching sensorID, ModuleFocusID=1 and ModuleIRFilterID=0. This supersedes the earlier 12:14 note that interpreted ModuleFocusID as zero. The local LUNAI provider has been changed to match this observed contract while retaining the S24 FE's own D27 sensor IDs.

OneiOS also documents the SensorRawOutputBufferPoolRequirements and VideoOutputConfigurations/VideoOutputsEnabled/VideoOutputHandlers negotiation expected by iOS 27. LUNAI now advertises those settable properties, reports the CoreVideo raw-pool dictionary shape and exposes the broader output contract. RAW outputs remain passive; actual photos continue to be processed NV12/YUV from the Android full-resolution StillImage path. OneiOS does not provide the synchronized dual-wide implementation needed here, so the CoreMedia group object remains LUNAI's own candidate code.

### Camera generator verification

The camera profile generator now preserves the original D27 per-format metadata, variants, depth-format definitions and non-overridden MultiStream fields. It overrides only the device geometry and stream format mapping that must correspond to the S24 FE sensors. The virtual Back Dual Wide Camera retains its 12MP/1080p30/720p30 feature metadata, depth formats and Photo preset.

Go 1.27.5 was installed from the official go.dev archive after SHA-256 verification. The repository-wide Go command cannot build fully on this Windows host because the APFS/LZFSE cgo dependency lacks its Windows native symbols. A focused temporary test harness ran the actual camera generator, camera tests, plist code and the extracted real iPhone14,7 D27 profile; TestCameraProfileAgainstActualD27 and TestCameraInstallAndUpgrade both passed. This focused harness does not claim that the full fwprep package builds on Windows.

Java host tests TorchLinkTest, IpaSpaceTest and InstallJobsTest passed. The Objective-C arm64e provider remains uncompiled; Xcode/iOS SDK is required. No APK was rebuilt, installed or tested after the current provider and branding edits. ADB was disconnected at the end of the work session. The 0.5x/1x runtime path, CMCapture group acceptance, full still capture and new branding on the handset remain pending.
