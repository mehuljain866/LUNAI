# LUNAI branding and identity

## Product name

The product name and visible Android application label are **LUNAI**. Use the wordmark spelling **PROJECT LUNAI** in logo lockups; use **LUNAI** in running text, app labels, splash screens, release artifact names and documentation.

The LUNAI crescent, Android figure and green leaf, plus the PROJECT LUNAI wordmark, are based on the two logo images supplied for this project on 13 December 2026. The repository contains editable SVG traces of that artwork and generates the Android vector resources from those SVGs.

## Artwork source and generated resources

| Source or output | Role |
| --- | --- |
| `assets/lunai-app-icon.svg` | Square launcher/splash emblem |
| `assets/lunai-wordmark.svg` | Full PROJECT LUNAI vertical wordmark |
| `assets/lunai-wordmark-text.svg` | Text-only PROJECT LUNAI lockup for Android system splash branding |
| `tools/gen_lunai_branding.py` | Generates Android VectorDrawable resources |
| `app/res/drawable/ic_launcher_foreground.xml` | Adaptive launcher foreground, scaled for the adaptive-icon safe zone |
| `app/res/drawable/ic_launcher_monochrome.xml` | Themed/monochrome launcher icon |
| `app/res/drawable/lunai_splash_emblem.xml` | Full-size mark for Android 12+ system splash |
| `app/res/drawable/lunai_wordmark.xml` | PROJECT LUNAI wordmark used by the in-app guest boot splash |
| `app/res/drawable/lunai_wordmark_text.xml` | Branding image at the bottom of Android's system splash |

Regenerate with:

```sh
python tools/gen_lunai_branding.py
```

The primary colors are slate navy `#1F2A3C` and emerald leaf green `#1DBA84`, on white.

## Stable internal identifiers

The visible product name has changed, but some implementation identifiers remain deliberately unchanged:

- Android package: `dev.xclipse.runner`.
- Java source namespace: `dev.idroid.panel`.
- Internal app service/actions, socket names and native library names containing `idroid` or `xclipse`.
- Guest filesystem directories and daemon/driver bundle paths containing `idroid`.
- The GitHub repository slug `mehuljain866/LUNAI` (renamed from `mehuljain866/iDroid-Xclipse`) and the active Git branch `xclipse-s24fe`.

These are compatibility identifiers, not display branding. Renaming them is a separate migration: package changes can make Android install a second app rather than update the existing app, and path/socket changes can strand an existing guest root or break inter-process communication. Do not perform a global string replacement.

## Repository and website status

The GitHub repository has been renamed to `mehuljain866/LUNAI`, while the branch `xclipse-s24fe` retains its historical name for now. The Android app's display label, UI strings, artwork, splash, update-check target and LUNAI documentation use the LUNAI identity.

The inherited `site/` directory and `idroid.run` Pages workflow are upstream iDroid assets. They have not been modified or republished under LUNAI. A LUNAI website/domain is a separate task and needs its own approved destination before the Pages configuration is changed.

## Attribution and independence

LUNAI is a fork based on [iDroid](https://github.com/tiann/iDroid); the original authorship and source licences remain in the code history and per-file notices. The LUNAI artwork supplied for this fork replaces the upstream project's own branding. The Android robot element remains subject to the applicable Google/Android artwork terms.

LUNAI is not affiliated with or endorsed by Apple, Google or Samsung. See [TRADEMARKS.md](TRADEMARKS.md) for the project's name/artwork and legal notes.

## Local Windows working path

On the development PC, `C:\Users\mehul\D\Projects\LUNAI` is a Windows junction pointing to the existing Git worktree at `C:\Users\mehul\D\Projects\iDroid Xclipse`. Windows would not rename the underlying folder while an active process held it open, so the LUNAI path is the clean entry point without moving or replacing the worktree.
