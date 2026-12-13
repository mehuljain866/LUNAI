# LUNAI Rebrand — Complete Implementation Record

> **Purpose:** This file is the handover document for the LUNAI identity/rebrand work. It records the supplied artwork, every file included in the rebrand commit, what each file was changed to do, the compatibility decisions, checks performed, and what has not yet been built or deployed.
>
> **Primary rebrand commit:** `ec161200a5e901cfbf44fea7a3fe52ad79edddae`
> **Commit message:** `feat: rebrand S24 FE fork as LUNAI`
> **Branch:** `xclipse-s24fe`
> **Repository URL:** https://github.com/mehuljain866/LUNAI (renamed from `mehuljain866/iDroid-Xclipse`)
> **Target device:** Samsung Galaxy S24 FE, SM-S721B, Exynos 2400e / Xclipse 940
> **Documentation created:** 13 December 2026

---

## 1. LUNAI identity

The product-facing name of this fork is **LUNAI**. The logo lockup uses **PROJECT LUNAI**. The project artwork supplied for this rebrand consists of:

- A slate-navy crescent with an Apple-inspired curve, a tilted Android figure and an emerald leaf.
- A vertical PROJECT LUNAI lockup using the updated emblem.
- A text-only PROJECT LUNAI lockup for the system splash screen.

The artwork was converted into editable SVG source files and then into Android VectorDrawable resources. The SVGs are the source of truth; generated Android XML files should be regenerated rather than edited by hand.

### 1.1 Supplied emblem / app icon

![LUNAI app emblem: slate-navy crescent, Android figure and emerald leaf](https://raw.githubusercontent.com/mehuljain866/LUNAI/xclipse-s24fe/assets/lunai-app-icon.svg)

Source: [assets/lunai-app-icon.svg](https://github.com/mehuljain866/LUNAI/blob/xclipse-s24fe/assets/lunai-app-icon.svg)

### 1.2 PROJECT LUNAI vertical wordmark

![PROJECT LUNAI vertical wordmark](https://raw.githubusercontent.com/mehuljain866/LUNAI/xclipse-s24fe/assets/lunai-wordmark.svg)

Source: [assets/lunai-wordmark.svg](https://github.com/mehuljain866/LUNAI/blob/xclipse-s24fe/assets/lunai-wordmark.svg)

### 1.3 PROJECT LUNAI text lockup

![PROJECT LUNAI text lockup](https://raw.githubusercontent.com/mehuljain866/LUNAI/xclipse-s24fe/assets/lunai-wordmark-text.svg)

Source: [assets/lunai-wordmark-text.svg](https://github.com/mehuljain866/LUNAI/blob/xclipse-s24fe/assets/lunai-wordmark-text.svg)

**Image note:** These are embedded SVG previews of the supplied brand artwork, not photographs of the app running on the phone. The SVG image URLs point to the repository branch so the previews render when this Markdown is viewed online.

### 1.4 Brand palette

| Use | Value |
|---|---|
| Main slate navy | `#1F2A3C` |
| Leaf green | `#1DBA84` |
| Splash / icon background | White (`#FFFFFF`) |

---

## 2. What the rebrand changes

The rebrand covers the visible Android app identity and project-facing materials:

1. App display name is **LUNAI**.
2. Launcher icon uses the supplied crescent / Android / leaf emblem.
3. Adaptive launcher foreground is generated with a safe-zone scale for Android icon masking.
4. Monochrome launcher artwork is provided for themed icons.
5. Android 12+ system splash uses the LUNAI emblem on white with the text branding image.
6. The app's in-guest boot splash uses the PROJECT LUNAI wordmark on white.
7. English and Chinese UI strings identify the fork as LUNAI.
8. Settings/About, device report and exit/crash report labels use LUNAI.
9. Update checks identify the LUNAI fork's GitHub repository rather than upstream iDroid.
10. CI version labels, downloaded artifact names and release titles use LUNAI.
11. The top-level README, agent instructions, technical docs, trademarks note, handoff and engineering log describe LUNAI.
12. The previous upstream logo artwork and its generator were removed from this fork.

This was not a blind global replacement. Some legacy strings remain deliberately as described in section 5.

---

## 3. Complete file-by-file inventory

The following is the complete **48-file** name/status inventory from rebrand commit `ec16120`. Status is relative to the parent of that commit.

### 3.1 Repository identity, README and agent documentation

| Status | File | What changed |
|---|---|---|
| Modified | `.github/workflows/apk.yml` | CI fallback version name changed from `0.6-xclipse-...` to `0.6-lunai-...`; generated APK artifact filenames changed from `XclipseRunner-...` to `LUNAI-...`; release titles changed to `LUNAI ...`. The APK's internal output filename remains an implementation detail. |
| Modified | `AGENTS.md` | Coding-agent entry point now describes LUNAI as the device-specific fork, explains the visible product identity, points agents to the LUNAI branding assets/generator, and warns against renaming compatibility-sensitive package/path/socket identifiers. |
| Added | `BRANDING.md` | New brand guide: identity, asset inventory, palette, regeneration instructions, stable internal identifiers, repository/website boundary and attribution. |
| Added | `LUNAI_Exynos_Research_Log.md` | Persistent S24 FE research record under the LUNAI name. The latest appended section records the brand work, OneiOS camera-contract research, real D27 profile test results and current build limitations. |
| Added | `NEXT_STEPS.md` | Ordered next actions for the rear dual-wide camera repair, brand verification, GPU workstream and build/regression checks. |
| Modified | `README.md` | Rewritten as the LUNAI project overview: new logo, target device, current camera status, build entry points, repository map, credits and known limitations. It explicitly states that this is not yet a finished release and that camera changes are not handset-verified. |
| Modified | `TRADEMARKS.md` | Rewritten for LUNAI's product name/artwork and upstream attribution. Notes that Android robot artwork remains subject to Google's terms and that LUNAI is not endorsed by Apple, Google or Samsung. |

### 3.2 Android manifest and resources

| Status | File | What changed |
|---|---|---|
| Modified | `app/AndroidManifest.xml` | Application display label changed from `XclipseRunner` to `LUNAI`; the IPA-sharing comment now refers to LUNAI. The manifest package remains `dev.xclipse.runner`. |
| Modified | `app/res/drawable/ic_launcher_foreground.xml` | Replaced old geometric placeholder with the generated LUNAI emblem VectorDrawable, scaled for the adaptive icon safe area. |
| Modified | `app/res/drawable/ic_launcher_monochrome.xml` | Replaced old monochrome placeholder with the generated LUNAI silhouette for themed launcher icons. |
| Added | `app/res/drawable/lunai_splash_emblem.xml` | Full-size LUNAI emblem drawable for Android's system splash screen. |
| Added | `app/res/drawable/lunai_wordmark.xml` | PROJECT LUNAI full wordmark drawable used by the app's in-guest boot splash. |
| Added | `app/res/drawable/lunai_wordmark_text.xml` | Text-only PROJECT LUNAI drawable used as Android system splash branding image. |
| Modified | `app/res/mipmap-anydpi-v26/ic_launcher.xml` | Adaptive icon now references the LUNAI foreground, white background and monochrome artwork. |
| Modified | `app/res/values-v31/themes.xml` | Android 12+ system splash changed to white, with the LUNAI emblem and PROJECT LUNAI branding image. |
| Modified | `app/res/values/colors.xml` | Launcher background changed to white; accent/success green changed to the LUNAI leaf green (`#1DBA84`). |
| Modified | `app/res/values/strings.xml` | English visible copy updated: LUNAI identity, About/trademark wording, upstream website label, update prompt, and related app text. |
| Modified | `app/res/values-zh/strings.xml` | Corresponding Chinese visible strings updated, including the LUNAI name, trademark wording, upstream website label and update prompt. |
| Modified | `app/res/values/brightness.xml` | Legacy product-name wording in brightness-related UI text changed to LUNAI. |
| Modified | `app/res/values/clipboard.xml` | Legacy product-name wording in clipboard-related UI text changed to LUNAI. |
| Modified | `app/res/values/phone_display.xml` | Legacy product-name wording in phone-display UI text changed to LUNAI. |
| Modified | `app/res/values-zh/brightness.xml` | Chinese brightness UI wording changed to the LUNAI identity. |
| Modified | `app/res/values-zh/clipboard.xml` | Chinese clipboard UI wording changed to the LUNAI identity. |
| Modified | `app/res/values-zh/phone_display.xml` | Chinese phone-display UI wording changed to the LUNAI identity. |

### 3.3 Android application source

| Status | File | What changed |
|---|---|---|
| Modified | `app/src/dev/idroid/panel/BootAnimation.java` | Replaced the old geometric circle/X animation with a drawable-based PROJECT LUNAI wordmark animation. It now receives a `Context` and loads `R.drawable.lunai_wordmark`. |
| Modified | `app/src/dev/idroid/panel/PanelView.java` | In-guest splash changed from black to white, splash artwork width increased, and `BootAnimation` is constructed with the view context so it can load the LUNAI drawable. Splash text colour is adjusted for the white background. |
| Modified | `app/src/dev/idroid/panel/SettingsActivity.java` | Settings/About heading and the app identity in the shared device report changed to LUNAI. The upstream website link is labelled as an upstream website, not a LUNAI website. |
| Modified | `app/src/dev/idroid/panel/ExitReport.java` | Shared exit/crash report header now identifies the app as LUNAI. |
| Modified | `app/src/dev/idroid/panel/UpdateCheck.java` | Release lookup now targets `mehuljain866/LUNAI` rather than upstream `tiann/iDroid`; HTTP User-Agent changed to `LUNAI/<version>`. The URL still has the old repository slug because the GitHub repository itself has not yet been renamed. |
| Modified | `app/src/dev/idroid/panel/CameraLink.java` | This file is included because the same working tree contained the ongoing camera work: Camera2 reader lifecycle ordering, stale callback protection, full-resolution still handling and diagnostic logging for zoom / active physical-camera selection. These are camera engineering changes, not brand-only changes. |
| Modified | `app/src/dev/idroid/panel/GuestFiles.java` | Retains the temporary `keep-camera-plist` safeguard for camera-profile experimentation. This is a camera debugging/compatibility change, not visual branding. Keep it until the regenerated profile is integrated and verified on-device. |

### 3.4 Artwork sources and obsolete artwork removal

| Status | File | What changed |
|---|---|---|
| Deleted | `assets/idroid-boot.svg` | Removed the previous fork artwork source so it is not accidentally reused as the LUNAI boot splash. |
| Deleted | `assets/idroid-logo.svg` | Removed the previous iDroid logo source from this fork's active brand assets. |
| Added | `assets/lunai-app-icon.svg` | Editable SVG source for the square crescent / Android / leaf emblem. |
| Added | `assets/lunai-wordmark-text.svg` | Editable SVG source for the horizontal text-only PROJECT LUNAI lockup. |
| Added | `assets/lunai-wordmark.svg` | Editable SVG source for the full vertical PROJECT LUNAI lockup. |
| Deleted | `tools/gen_logo.py` | Removed the previous 450-line iDroid geometric-logo/boot-animation generator; replaced by `tools/gen_lunai_branding.py`. |

### 3.5 Technical documentation and third-party attribution

| Status | File | What changed |
|---|---|---|
| Modified | `docs/README.md` | Developer documentation index renamed/described for LUNAI and points to the branding guide, handoff, next steps and engineering log. |
| Modified | `docs/S24FE_FORK_LOG.md` | Added the current LUNAI brand and rear dual-wide camera status, including full-resolution Android sensor evidence and the unverified iOS-provider caveat. |
| Added | `docs/THIRD_PARTY_NOTICES.md` | Records OneiOS as an MIT-licensed research reference, the pinned revision and the areas whose iOS 27 camera-provider contract were cross-checked. States that OneiOS's kernel transport/HAL/binaries/firmware were not imported. |
| Modified | `docs/architecture.md` | Architecture overview now describes the LUNAI boot screen and generated logo resources rather than the old logo generator/animation; app and inherited upstream site identity are clarified. |
| Added | `handoff.md` | Detailed engineering handoff for the current camera repair, runtime evidence, exact D27 sensor IDs, build blockers, LUNAI branding and next verification sequence. |

### 3.6 Camera provider and firmware profile work included in the same commit

These changes are **not branding-only**. They were already in progress in the working tree and were committed with the rebrand so that the full project state was preserved.

| Status | File | What changed |
|---|---|---|
| Modified | `guest/camera/provider.m` | Candidate iOS 27 CMCapture provider update: D27 ModuleInfo/sensor identity, focal-length characterization, expanded stream output negotiation, passive sensor-raw property handling, and a custom synchronized-group object for rear main + ultra-wide streams. The custom group ABI/vtable/class-ID path has not yet been proven by an Xcode build or runtime test. |
| Modified | `scripts/build-camera.sh` | Adds the linker reference for `FigCaptureSynchronizedStreamsGroupGetClassID`. This must be confirmed against the actual Xcode/iOS SDK link. |
| Modified | `tools/fwprep/camera.go` | Camera profile generator now preserves original D27 per-format dictionaries and root `MultiStream` metadata, uses the D27 format names, maps Photo/Video presets to the relevant profile entries, and retains dual-wide/depth metadata while applying S24 FE sensor dimensions. |
| Modified | `tools/fwprep/camera_test.go` | Adds fixture metadata and assertions for the profile formats, full sensor dimensions, depth metadata, virtual dual-wide capabilities and presets. |

### 3.7 Build naming

| Status | File | What changed |
|---|---|---|
| Modified | `scripts/build-apk.sh` | Debug signing certificate common name changed from `iDroid debug` to `LUNAI debug`. Output package filename remains an internal build convention. |
| Modified | `.github/workflows/apk.yml` | See section 3.1: CI version, artifact and release presentation now says LUNAI. |

**Inventory count:** 48 paths (modified, added or deleted) in the original rebrand commit.

---

## 4. Logo generation and resource mapping

The SVG assets are the editable source. Run:

```powershell
python tools/gen_lunai_branding.py
```

The generator writes these resources:

| Generated Android resource | Source | Purpose |
|---|---|---|
| `app/res/drawable/ic_launcher_foreground.xml` | `assets/lunai-app-icon.svg` | Adaptive launcher foreground, safe-zone scaled |
| `app/res/drawable/ic_launcher_monochrome.xml` | `assets/lunai-app-icon.svg` | Monochrome/themed icon |
| `app/res/drawable/lunai_splash_emblem.xml` | `assets/lunai-app-icon.svg` | Android 12+ system splash emblem |
| `app/res/drawable/lunai_wordmark.xml` | `assets/lunai-wordmark.svg` | In-guest boot splash wordmark |
| `app/res/drawable/lunai_wordmark_text.xml` | `assets/lunai-wordmark-text.svg` | Android system splash branding image |

Do not edit the generated vector drawables manually unless fixing a generator defect; edit the SVG source or the generator and regenerate.

---

## 5. Names intentionally not globally renamed

The LUNAI rebrand changes the public/display identity, not every internal identifier. These names remain intentionally unchanged because they are tied to Android package identity, IPC, paths, existing installations or upstream source layout.

| Identifier | Current value | Why it remains |
|---|---|---|
| Android manifest package / application ID | `dev.xclipse.runner` | Keeps the existing installed app identity so an update can replace it in place rather than install a second app or strand app-private data. |
| Java source namespace | `dev.idroid.panel` | A source/package migration would touch the Android source tree, manifest component names, JNI/native references and tests. It is not necessary for visible branding. |
| Java source directory | `app/src/dev/idroid/panel/` | Matches the current package namespace. |
| Internal resource style names | e.g. `Theme.Idroid`, `Idroid.Dialog` | Internal Android resource identifiers; safe to migrate separately after checking all references. |
| Guest device paths | e.g. `/dev/idroid-camera-stream` | Provider/guest/kernel bridge contracts; renaming one side alone breaks IPC. |
| Socket names, native library names, service/action IDs | Existing `idroid` / `xclipse` names | Protocol and native-loading compatibility identifiers. |
| Build output filename | `build/apk/idroid.apk` | Script-internal output path; CI-facing copied artifact names are LUNAI. |
| GitHub repository slug | `mehuljain866/LUNAI` | Renamed from `mehuljain866/iDroid-Xclipse` after `a44a830`. |
| Git branch | `xclipse-s24fe` | Historical working branch; not a user-facing product name. |
| Upstream site | `site/` and `idroid.run` | This is inherited upstream website infrastructure, not a launched LUNAI website. It was deliberately not republished or rebranded. |

**Important:** do not run a global find-and-replace of `iDroid` or `xclipse`. First identify whether each occurrence is user-visible text, source attribution, a package name, a resource identifier, a filesystem path, a socket/protocol identifier or a GitHub URL.

The About screen labels the existing website as the **upstream website** to avoid presenting `idroid.run` as LUNAI's own site.

---

## 6. Update checker and GitHub release behaviour

The app update checker now points to:

`mehuljain866/LUNAI`

Updated after the GitHub repository rename from `mehuljain866/iDroid-Xclipse` to `mehuljain866/LUNAI`. Its HTTP User-Agent is `LUNAI/<version>`.

The CI workflow now uses:
- fallback version names prefixed with `0.6-lunai-`;
- artifact filenames prefixed with `LUNAI-`;
- release titles prefixed with `LUNAI`.

Checklist used when migrating the repository slug (completed for `mehuljain866/LUNAI`):
- `app/src/dev/idroid/panel/UpdateCheck.java` repository constant;
- README source-repository URL;
- Branding documentation and rebrand document repository links;
- local `origin` Git remote URL;
- any CI links, badges, documentation URLs and references outside the repository.

Do not point the update checker to a guessed future slug before the GitHub repository rename is complete.

---

## 7. Camera work bundled with this rebrand commit

The main reason the commit includes camera source changes as well as branding is that they were part of the same unfinished worktree and were preserved rather than discarded.

### 7.1 Known Android-side physical stream capability

| Sensor | Camera2 physical ID | Full-resolution still size |
|---|---:|---:|
| Main wide | `5` | 4080×3060 |
| Ultra-wide | `2` | 4000×3000 |
| Front | Logical Camera2 ID `1` | 3648×2736 |
| Telephoto | `6` | 3264×2448 (deferred) |

The 1440×1080 stream mentioned in earlier logs is the viewfinder preview; it is not the full-resolution still output.

### 7.2 iOS-side failure that remains under investigation

The installed guest log previously showed CMCapture failing to obtain `ModuleInfo` and failing to find a synchronized group for the rear main + ultra-wide streams. The iOS virtual **Back Dual Wide Camera** was disabled and Camera.app fell back to the main wide camera.

The provider patch attempts to satisfy the iOS 27 metadata/output contract and publish a synchronized group. The profile generator also preserves D27 format/depth information instead of replacing it with empty dictionaries.

This is still **candidate source code**:
- the Objective-C provider has not been built for arm64e with Xcode;
- the custom synchronized-group object/class ID/vtable has not been validated by the actual linker and guest runtime;
- no APK containing these latest changes has been installed;
- 0.5× and 1× switching and full-resolution still capture have not been reverified through Camera.app.

The current camera target remains stable main + ultra-wide Photo/Video operation. Telephoto is intentionally out of scope until dual-wide is stable.

---

## 8. Validation performed for this rebrand/source state

The following checks were performed on the Windows development machine:

| Check | Result | Notes |
|---|---|---|
| Parse Android XML resources and SVG files | Passed | 35 XML/SVG files parsed successfully at the final pre-commit validation point. |
| Run the LUNAI vector generator | Passed | Generated all five expected Android vector resources. |
| Verify generated artwork files exist | Passed | All source SVGs and generated drawable resources were present. |
| Java host tests | Passed | `TorchLinkTest`, `IpaSpaceTest`, `InstallJobsTest`. |
| `git diff --check` | Passed | Re-run against the staged tree before the commit. |
| Go camera-profile focused tests | Passed earlier | Ran in a temporary focused test harness against the actual extracted iPhone14,7 D27 profile. This did not build the entire fwprep package. |
| Full Go package test on Windows | Not passed / blocked | APFS/LZFSE cgo dependency does not provide the Windows native symbols required by the full package. |
| iOS arm64e camera-provider build | Not performed | Requires macOS, Xcode and the corresponding iOS SDK. |
| Android APK build after rebrand | Not performed | This Windows session did not have the complete Android SDK/NDK/aapt2 build path available. |
| Install to S24 FE | Not performed | ADB reported no connected devices. |
| On-device launcher/splash appearance | Not verified | No new APK was installed. |
| On-device Camera.app 0.5×/1× and full still verification | Not verified | Provider has not been installed or exercised. |

Do not describe the iOS camera repair as fixed, and do not describe the new launcher/splash as deployed to the phone. The source/resources are committed; deployment still requires builds and handset tests.

---

## 9. Git and commit record

### Main rebrand commit

- Commit: `ec161200a5e901cfbf44fea7a3fe52ad79edddae`
- Short SHA: `ec16120`
- Subject: `feat: rebrand S24 FE fork as LUNAI`
- Signed-off-by: `mehuljain866`
- Changed paths: 48
- Push: successful to `origin/xclipse-s24fe`
- Post-push fetch verification: local HEAD and `origin/xclipse-s24fe` both resolved to `ec161200a5e901cfbf44fea7a3fe52ad79edddae`
- Worktree: clean immediately after the push verification.

### Repository location

Current GitHub repository: https://github.com/mehuljain866/LUNAI (renamed from `mehuljain866/iDroid-Xclipse`)
Current branch: `xclipse-s24fe`

The Windows working path is:

`C:\Users\mehul\D\Projects\LUNAI`

This is a Windows junction alias to the existing worktree at `C:\Users\mehul\D\Projects\iDroid Xclipse`. Windows would not rename the underlying directory while an active process held it open, so the junction was created to provide the new LUNAI path without moving or replacing the Git worktree.

---

## 10. Follow-up work for a complete LUNAI migration

### Priority A — Build and visually verify the app
1. Build the Android APK with the required SDK/NDK/aapt2 toolchain.
2. Confirm the APK resolves the adaptive icon and Android 12+ splash drawables.
3. Install over the existing `dev.xclipse.runner` package with `adb install -r`.
4. Check the launcher icon, themed icon, system splash, in-app guest splash and English/Chinese strings on the actual phone.

### Priority B — Validate the camera candidate
1. Build `guest/camera/provider.m` for arm64e on macOS with Xcode.
2. Confirm `FigCaptureSynchronizedStreamsGroupGetClassID` resolves at link time.
3. Validate the custom synchronized group ABI/vtable and storage lifecycle.
4. Build firmware profile tooling and the Android APK.
5. Install and inspect fresh guest/provider logs.
6. Confirm CMCapture discovers Back Dual Wide Camera.
7. Confirm 0.5× selects Android physical camera ID `2`, and 1× selects physical ID `5`.
8. Confirm full-resolution still captures of 4000×3000 and 4080×3060 respectively.
9. Measure the apparent 2× startup state only after the dual-wide device is enabled.
10. Leave telephoto deferred until this is complete.

### Priority C — Optional deeper identifier migration
If a truly literal no-legacy-name tree is desired later, treat it as a separate breaking migration:
- move Java files from `dev.idroid.panel` to a new namespace;
- update manifest component names, JNI/native bindings, tests and references;
- consider a package ID migration only with a deliberate app-data migration/backup strategy;
- migrate guest paths, kernel mappings, sockets and daemons together as one protocol change;
- rename resource styles and internal constants after reference scans;
- rename GitHub repository and branch only through the corresponding GitHub settings and Git ref migration;
- configure a new LUNAI website separately; do not republish upstream `idroid.run`.

### Priority D — Keep the docs current
When any of the above work is completed, update:
- `rebrand.md` — this complete identity/file inventory;
- `BRANDING.md` — stable branding rules and asset generation;
- `README.md` — public project overview and honest status;
- `handoff.md` — exact state at the next engineering handoff;
- `NEXT_STEPS.md` — remaining ordered engineering tasks;
- `LUNAI_Exynos_Research_Log.md` and `docs/S24FE_FORK_LOG.md` — measured device evidence and results.

---

## 11. Quick reference for the next agent

**Product name:** LUNAI
**Wordmark:** PROJECT LUNAI
**Primary logo source:** `assets/lunai-app-icon.svg`
**Wordmark source:** `assets/lunai-wordmark.svg`
**Text lockup source:** `assets/lunai-wordmark-text.svg`
**Android vector generator:** `tools/gen_lunai_branding.py`
**App label:** `LUNAI`
**Stable Android package:** `dev.xclipse.runner`
**Stable Java namespace:** `dev.idroid.panel`
**Git branch:** `xclipse-s24fe`
**GitHub repository slug:** `mehuljain866/LUNAI`
**Rebrand commit:** `ec161200a5e901cfbf44fea7a3fe52ad79edddae`
**Main unfinished engineering task:** iOS 27 CMCapture synchronized rear dual-wide camera, full-resolution Photo/Video path
**Deployment status:** source committed and pushed; APK not built/installed after rebrand

**Rule for this handover:** LUNAI is the visible product identity. Do not globally rename compatibility-sensitive identifiers without tracing and migrating every side of their contract.
