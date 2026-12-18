# F-Droid & GitHub Release Guide for BurePrint

BurePrint publishes two cleanly separated APK variants from the same codebase:

- **F-Droid (`-foss.apk`)**: Built straight from `main` / release tags (`v0.2.0`+) with zero binary firmware blobs, `com.abezb.bureprint` package ID, `dependenciesInfo` disabled, and full user-import support for HP `.dl` files.
- **GitHub Releases (`-full.apk`)**: Built automatically by [`.github/workflows/release.yml`](../.github/workflows/release.yml) on every `v*` tag push (or locally via [`tool/build_release_apks.sh`](../tool/build_release_apks.sh)) by pulling `sihpP1005.dl` & `sihpP1006.dl` from the orphan `firmware-assets` branch — attaching `-full.apk`, `-foss.apk`, and the `.dl` files to the GitHub Release page.

---

## 1. Repository Readiness Status

- **Package ID:** `com.abezb.bureprint` (`android/app/build.gradle.kts`, `MainActivity.kt`, `NsdDiscoveryManager.kt`).
- **FOSS Source Tree:** `assets/firmware/` is kept on `origin/firmware-assets` (excluded from `main` and release tags).
- **Reproducible APK Flags:** `dependenciesInfo { includeInApk = false; includeInBundle = false }` configured in `android/app/build.gradle.kts`.
- **Release Signing:** Uses `android/key.properties` when present locally/in CI (`ANDROID_KEYSTORE_BASE64`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`, `ANDROID_STORE_PASSWORD` secrets), and stays clean/unsigned in source checkouts so F-Droid can sign cleanly.
- **Fastlane Metadata (`fastlane/metadata/android/en-US/`):** `title.txt`, `short_description.txt`, `full_description.txt`, `images/icon.png`, `images/phoneScreenshots/1.png..4.png`, and `changelogs/3.txt` are populated.

---

## 2. Draft `fdroiddata` Recipe (`metadata/com.abezb.bureprint.yml`)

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

Builds:
  - versionName: 0.2.0
    versionCode: 3
    commit: v0.2.0
    output: build/app/outputs/flutter-apk/app-release.apk
    srclibs:
      - flutter@3.47.7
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

*(If you later want Reproducible Builds like `com.abezb.thirukuraldaily.yml` where F-Droid distributes your exact GitHub-signed APK, add `ANDROID_KEYSTORE_BASE64` + key secrets in GitHub Settings, verify bit-for-bit match with `fdroid verify`, then add `Binaries:` and `AllowedAPKSigningKeys:` to the YAML.)*

---

## 3. Submitting to `fdroid/fdroiddata`

1. Verify locally with `fdroidserver`:
   ```bash
   fdroid readmeta
   fdroid lint com.abezb.bureprint
   fdroid build --verbose --latest com.abezb.bureprint
   ```
2. Fork `https://gitlab.com/fdroid/fdroiddata`, add `metadata/com.abezb.bureprint.yml`, and open a Merge Request / RFP.
