# BurePrint Mobile QA with Appium (Learning Track)

## Why Appium + Flutter?
- **Unit & widget tests (`flutter test`)** verify Dart logic and widget trees quickly in a VM.
- **Appium** runs external **black-box end-to-end UI tests** over the W3C WebDriver protocol against the real APK installed on your Android phone (`CPH2527` / `a07262ed`).
- Because Flutter renders pixels on a canvas, Android sees Flutter widgets through **Semantics / Accessibility labels (`content-desc`)**. In Appium:
  - Prefer `AppiumBy.ACCESSIBILITY_ID` or `UiSelector().descriptionContains("...")`
  - Use `xpath` only as a last resort (slow & brittle on mobile).

## Step 1: Start Appium & Run the Smoke Test
1. Make sure `ANDROID_HOME` is exported (Appium requires it to locate `adb` & platform-tools):
   ```bash
   export ANDROID_HOME="$HOME/Android/Sdk"
   export PATH="$PATH:$ANDROID_HOME/platform-tools"
   ```
2. Terminal 1 — start the Appium 2 server:
   ```bash
   appium --address 127.0.0.1 --port 4723
   ```
3. Terminal 2 — run the pytest smoke suite:
   ```bash
   cd /home/abe-z/Projects/bureprint/qa/appium
   ./.venv/bin/pytest -v test_01_smoke.py
   ```
