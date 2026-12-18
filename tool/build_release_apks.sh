#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

VERSION_TAG="${1:-$(grep '^version:' pubspec.yaml | awk '{print "v" $2}' | cut -d+ -f1)}"
DIST_DIR="$ROOT_DIR/build/release_dist"
mkdir -p "$DIST_DIR"

PUBSPEC_BAK="$(mktemp)"
cp pubspec.yaml "$PUBSPEC_BAK"

cleanup() {
  mv -f "$PUBSPEC_BAK" "$ROOT_DIR/pubspec.yaml" 2>/dev/null || true
  rm -rf "$ROOT_DIR/assets/firmware"
}
trap cleanup EXIT

echo "==> Building clean FOSS APK ($VERSION_TAG)"
flutter pub get
flutter build apk --release --no-pub
cp build/app/outputs/flutter-apk/app-release.apk "$DIST_DIR/BurePrint-${VERSION_TAG}-foss.apk"

echo "==> Fetching firmware-assets into assets/firmware/"
mkdir -p "$ROOT_DIR/assets/firmware"
git show origin/firmware-assets:assets/firmware/sihpP1005.dl > "$ROOT_DIR/assets/firmware/sihpP1005.dl"
git show origin/firmware-assets:assets/firmware/sihpP1006.dl > "$ROOT_DIR/assets/firmware/sihpP1006.dl"
printf '\n    - assets/firmware/\n' >> pubspec.yaml

echo "==> Building Full APK with HP P1000-series firmware ($VERSION_TAG)"
flutter pub get
flutter build apk --release --no-pub
cp build/app/outputs/flutter-apk/app-release.apk "$DIST_DIR/BurePrint-${VERSION_TAG}-full.apk"
cp "$ROOT_DIR/assets/firmware/"*.dl "$DIST_DIR/"

echo "==> Done! Artifacts in $DIST_DIR:"
ls -lh "$DIST_DIR"
