"""Shared Pytest fixtures and failure artifact hooks for BurePrint Appium QA.

Key Appium + QA concepts demonstrated here:
- Session-scoped WebDriver fixture (`driver`) using W3C `UiAutomator2Options`
- `pytest_runtest_makereport` hook that automatically saves a PNG screenshot and
  Android UI XML hierarchy (`page_source`) whenever any test fails
- Clean helper functions comparing `ACCESSIBILITY_ID` (exact match, fastest) vs
  `XPATH` (`contains(@content-desc, ...)` for dynamic/multiline Flutter Semantics)
"""

import os
from pathlib import Path

import pytest
from appium import webdriver
from appium.options.android import UiAutomator2Options
from appium.webdriver.common.appiumby import AppiumBy
from selenium.webdriver.support import expected_conditions as EC
from selenium.webdriver.support.ui import WebDriverWait

APPIUM_SERVER_URL = os.environ.get("APPIUM_URL", "http://127.0.0.1:4723")
ANDROID_UDID = os.environ.get("ANDROID_UDID", "a07262ed")
APP_PACKAGE = "com.example.bureprint"
ARTIFACTS_DIR = Path(__file__).parent / "artifacts"


@pytest.hookimpl(tryfirst=True, hookwrapper=True)
def pytest_runtest_makereport(item, call):
    """Attach a screenshot + UI XML dump automatically when a test fails."""
    outcome = yield
    rep = outcome.get_result()
    if rep.when == "call" and rep.failed:
        drv = item.funcargs.get("driver")
        if drv is not None:
            ARTIFACTS_DIR.mkdir(parents=True, exist_ok=True)
            safe_name = item.name.replace("/", "_")
            try:
                drv.save_screenshot(str(ARTIFACTS_DIR / f"FAIL_{safe_name}.png"))
                (ARTIFACTS_DIR / f"FAIL_{safe_name}.xml").write_text(
                    drv.page_source, encoding="utf-8"
                )
            except Exception:
                pass


@pytest.fixture(scope="session")
def driver():
    options = UiAutomator2Options()
    options.platform_name = "Android"
    options.automation_name = "UiAutomator2"
    options.udid = ANDROID_UDID
    options.app_package = APP_PACKAGE
    options.app_activity = ".MainActivity"
    options.no_reset = True
    options.force_app_launch = True
    options.uiautomator2_server_launch_timeout = 60000

    session = webdriver.Remote(APPIUM_SERVER_URL, options=options)
    session.activate_app(APP_PACKAGE)
    WebDriverWait(session, 15).until(lambda d: d.current_package == APP_PACKAGE)

    if session.orientation != "PORTRAIT":
        session.orientation = "PORTRAIT"

    yield session
    session.quit()


def wait_accessibility_id(driver: webdriver.Remote, exact_label: str, timeout: int = 10):
    """Fastest locator: exact match on Android `content-desc` (Flutter Semantics)."""
    return WebDriverWait(driver, timeout).until(
        EC.presence_of_element_located((AppiumBy.ACCESSIBILITY_ID, exact_label))
    )


def wait_desc_contains(driver: webdriver.Remote, substring: str, timeout: int = 10):
    """Fallback XPath locator when Flutter merges multiple lines into one `content-desc`."""
    return WebDriverWait(driver, timeout).until(
        EC.presence_of_element_located(
            (AppiumBy.XPATH, f'//*[contains(@content-desc, "{substring}")]')
        )
    )
