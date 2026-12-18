"""Step 1: First Appium smoke test against BurePrint on a real Android phone.

Uses the shared `driver` session and locator helpers from `conftest.py`.
"""

from appium import webdriver
from appium.webdriver.common.appiumby import AppiumBy

from conftest import APP_PACKAGE, ARTIFACTS_DIR, wait_desc_contains


def test_app_launches_on_real_device(driver: webdriver.Remote):
    """Verify BurePrint opens in foreground on Android and exposes top AppBar."""
    assert driver.current_package == APP_PACKAGE

    app_title = wait_desc_contains(driver, "BurePrint")
    assert app_title is not None

    ARTIFACTS_DIR.mkdir(parents=True, exist_ok=True)
    driver.save_screenshot(str(ARTIFACTS_DIR / "01_app_foreground.png"))


def test_bottom_navigation_tabs_work(driver: webdriver.Remote):
    """Navigate through all 5 ShellRoute destinations cleanly using Appium."""
    for _ in range(2):
        if driver.find_elements(AppiumBy.ACCESSIBILITY_ID, "Close"):
            driver.find_element(AppiumBy.ACCESSIBILITY_ID, "Close").click()
        elif driver.find_elements(AppiumBy.ACCESSIBILITY_ID, "Done"):
            driver.find_element(AppiumBy.ACCESSIBILITY_ID, "Done").click()
        elif driver.find_elements(AppiumBy.ACCESSIBILITY_ID, "Dismiss"):
            driver.back()

    for tab_label in ("Documents", "Printers", "Queue", "Settings", "Home"):
        tab = wait_desc_contains(driver, tab_label)
        tab.click()

    assert driver.current_package == APP_PACKAGE
    ARTIFACTS_DIR.mkdir(parents=True, exist_ok=True)
    driver.save_screenshot(str(ARTIFACTS_DIR / "02_navigation_done.png"))
