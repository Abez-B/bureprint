# F-Droid Deployment Plan for BurePrint

F-Droid builds every app strictly from clean FOSS source inside an isolated Debian container (`fdroidserver`) and rejects non-free binaries, placeholder IDs, or proprietary dependencies. Below is the exact checklist of current blockers in this repository and the concrete steps to publish BurePrint cleanly.

---

## 1. Current Repository Blockers (Must Fix Before Submission)

### 1.1 Proprietary Firmware Blobs in `assets/firmware/` (Critical Blocker)
- **Current state:**
  - `lib/platform/usb/hp_firmware_store.dart` and **Settings → HP USB Firmware (.dl)** now support loading user-imported `.dl` firmware from app-private storage (`<appDir>/files/hp_firmware/`) first, falling back to `assets/firmware/` only if present.
  - However, `assets/firmware/sihpP1005.dl` (~223 KB) and `assets/firmware/sihpP1006.dl` (~223 KB) are still committed in the repository and listed in `pubspec.yaml`.
- **Why F-Droid blocks this:** Proprietary closed-source binary firmware images violate F-Droid's Inclusion Policy (`NonFreeNet` / `NonFreeAssets`), even when the repository itself is MIT-licensed.
- **Required release setup:**
  - Strip `assets/firmware/` (and remove `- assets/firmware/` from `pubspec.yaml`) on the FOSS tag / branch submitted to F-Droid — `HpFirmwareStore` will gracefully skip bundled assets and use user-imported `.dl` files.
  - Keep attaching a `-full.apk` (with `assets/firmware/` bundled) to GitHub Releases if desired.
  - Note: HP LaserJet M1005 / M1120 MFP models carry onboard ROM firmware and work without `.dl` files.

### 1.2 Placeholder Application ID (`com.example.bureprint`)
- **Current state:** `android/app/build.gradle.kts` sets `applicationId = "com.example.bureprint"` and `namespace = "com.example.bureprint"`.
- **Why F-Droid blocks this:** F-Droid rejects `com.example.*` package IDs.
- **Required fix:**
  - Rename `applicationId` and `namespace` to a permanent reverse-domain ID you own (for example, `com.abezb.bureprint`, matching your published F-Droid package convention).
  - Update `AndroidManifest.xml`, `MainActivity.kt` package declaration/directory, and `qa/appium/conftest.py` (`APP_PACKAGE`).
  - *Warning:* Changing `applicationId` creates a distinct Android app ID; uninstall any earlier `com.example.bureprint` debug build on test devices before installing the new ID.

### 1.3 Release Signing & Dependency Audit
- **Current state:** `android/app/build.gradle.kts` configures `buildTypes.release` with `signingConfig = signingConfigs.getByName("debug")`.
- **Required fix:**
  - Use conditional release signing (`key.properties` when present locally/CI, omitted otherwise so F-Droid can build unsigned and sign with its repository key).
  - Keep `dependenciesInfo { includeInApk = false; includeInBundle = false }` in `android {}` so Android Gradle Plugin does not embed encrypted dependency metadata into APKs (required for reproducible F-Droid builds).
  - Run `./gradlew :app:dependencies --configuration releaseRuntimeClasspath` to confirm none of the Flutter plugins (`pdfx`, `file_picker`, `flutter_riverpod`, `go_router`, `image`, `archive`) pull Google Play Services or proprietary closed AARs.

---

## 2. Fastlane Metadata & Reproducible Build Prep

`fastlane/metadata/android/en-US/` already exists with:
- `title.txt`
- `short_description.txt`
- `full_description.txt`

Complete the remaining F-Droid metadata files before tagging a release:
1. **`fastlane/metadata/android/en-US/changelogs/1.txt`** (matching `versionCode` in `pubspec.yaml` `0.1.0+1`; keep under 500 characters per changelog).
2. **`fastlane/metadata/android/en-US/images/icon.png`** (already present!).
3. **`fastlane/metadata/android/en-US/images/phoneScreenshots/`** (add 2+ clean portrait PNG screenshots showing Documents, Print Preview, and Print Settings — can be exported directly from `qa/appium/artifacts/`).

---

## 3. Release Tagging & `fdroiddata` YAML Template (Modeled on `com.abezb.thirukuraldaily.yml`)

> **Important difference vs native Kotlin (`thirukuraldaily`):**
> BurePrint is a **Flutter** app, so the F-Droid `Builds:` block must declare `srclibs: - flutter@<exact-tag>`, run `$$flutter$$/bin/flutter build apk --release`, and match `pubspec.yaml` (`versionName` + `versionCode`). And because `v0.1.0` already exists on GitHub, **every F-Droid tag must advance monotonically (`v0.1.1`, `v0.2.0`, etc.)**.

### Exact F-Droid Metadata Draft (`metadata/com.abezb.bureprint.yml`)

```yaml
Categories:
  - System
  - Office
License: MIT
AuthorName: Bharath
AuthorWebSite: https://bharath.is-cool.dev/
SourceCode: https://github.com/Abez-B/bureprint
IssueTracker: https://github.com/Abez-B/bureprint/issues
Changelog: https://github.com/Abez-B/bureprint/releases

AutoName: BurePrint

RepoType: git
Repo: https://github.com/Abez-B/bureprint.git

# Optional (only if you enable Reproducible Builds with your release keystore, matching thirukuraldaily):
# Binaries:
#   https://github.com/Abez-B/bureprint/releases/download/v%v/BurePrint-v%v.apk
# AllowedAPKSigningKeys: <your_sha256_signing_key_hex>

Builds:
  - versionName: 0.2.0
    versionCode: 3
    commit: v0.2.0
    output: build/app/outputs/flutter-apk/app-release.apk
    srclibs:
      - flutter@<exact_flutter_tag_e.g._3.41.5>
    prebuild:
      - $$flutter$$/bin/flutter config --no-analytics
      - $$flutter$$/bin/flutter pub get
    build:
      - $$flutter$$/bin/flutter build apk --release --no-pub

AutoUpdateMode: Version
UpdateCheckMode: Tags
CurrentVersion: 0.2.0
CurrentVersionCode: 3
```

---

## 4. Exact Step-by-Step Deployment Process (Zero Guesswork)

1. **Switch away from `com.example.bureprint`** (one-time breaking change before F-Droid MR):
   - Change `applicationId` & `namespace` in `android/app/build.gradle.kts` to `com.abezb.bureprint`.
   - Move `android/app/src/main/kotlin/com/example/bureprint/*` → `.../kotlin/com/abezb/bureprint/` and update `package com.abezb.bureprint` inside `MainActivity.kt` & `NsdDiscoveryManager.kt`.
   - Update `APP_PACKAGE` in `qa/appium/conftest.py`.
2. **Strip `assets/firmware/` from the FOSS source commit & configure release signing:**
   - Remove `assets/firmware/*.dl` from git (`git rm -r assets/firmware`) and remove `- assets/firmware/` from `pubspec.yaml`.
   - In `android/app/build.gradle.kts`, load `key.properties` only if present (never hardcode `debug` signing for `release`), and disable `dependenciesInfo { includeInApk = false; includeInBundle = false }`.
3. **Add `phoneScreenshots/` and changelog (`fastlane/metadata/android/en-US/changelogs/3.txt`):**
   - Put 2–4 clean portrait PNGs into `fastlane/metadata/android/en-US/images/phoneScreenshots/`.
4. **Build & upload GitHub Release (`v0.2.0`):**
   - Bump `pubspec.yaml` to `version: 0.2.0+3`, commit, tag `v0.2.0`, and push `main` + `--tags`.
   - Run `flutter build apk --release`, verify the signed `app-release.apk`, and attach **`BurePrint-v0.2.0.apk`** plus `sihpP1005.dl`, `sihpP1006.dl`, and `sihpP1505.dl` as **GitHub Release assets** on `v0.2.0`.
   - *(If using `Binaries:` + `AllowedAPKSigningKeys:` for reproducible builds, also copy your signing cert SHA-256 via `keytool -list -v -keystore <your.jks>` without colons, lowercase — wait to enable `Binaries:` until `fdroid verify` confirms bit-for-bit match!)*
5. **Test locally with `fdroidserver` & open MR to `fdroid/fdroiddata`:**
   - Run `fdroid readmeta`, `fdroid lint com.abezb.bureprint`, and `fdroid build --verbose --latest com.abezb.bureprint`.
   - Fork `https://gitlab.com/fdroid/fdroiddata`, add `metadata/com.abezb.bureprint.yml`, and open an RFP / Merge Request.

