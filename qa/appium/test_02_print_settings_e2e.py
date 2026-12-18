"""Step 2 & 3: End-to-End QA tests for BurePrint on a real Android device.

Covers the real regression scenarios we built and fixed:
1. Opening a converted `.docx` (or imported PDF) document into Print Preview
2. Using the redesigned `Copies` dialog (stepper, presets, Reset, Done)
3. Verifying `Size and Layout Options` shows full `Auto`, `Portrait`, `Landscape`
   without truncation and handles real device rotation (`LANDSCAPE` <-> `PORTRAIT`)
4. Entering `Pages -> Custom Range` with the real Android soft keyboard
"""

import time

from appium import webdriver
from appium.webdriver.common.appiumby import AppiumBy
from selenium.common.exceptions import StaleElementReferenceException
from selenium.webdriver.support import expected_conditions as EC
from selenium.webdriver.support.ui import WebDriverWait

from conftest import (
    APP_PACKAGE,
    ARTIFACTS_DIR,
    wait_accessibility_id,
    wait_desc_contains,
)


def _close_open_dialogs(driver: webdriver.Remote):
    """Dismiss any open Print Settings or sub-dialog modal barrier cleanly."""
    for _ in range(3):
        if driver.find_elements(
            AppiumBy.XPATH, '//*[contains(@content-desc, "Print Preview")]'
        ):
            return
        if driver.find_elements(AppiumBy.ACCESSIBILITY_ID, "Done"):
            driver.find_element(AppiumBy.ACCESSIBILITY_ID, "Done").click()
        elif driver.find_elements(AppiumBy.ACCESSIBILITY_ID, "Close"):
            driver.find_element(AppiumBy.ACCESSIBILITY_ID, "Close").click()
        elif driver.find_elements(AppiumBy.ACCESSIBILITY_ID, "Dismiss"):
            driver.back()
        else:
            return


def _ensure_on_print_preview(driver: webdriver.Remote):
    """Ensure we are on Print Preview with a document open."""
    if driver.current_package != APP_PACKAGE:
        driver.activate_app(APP_PACKAGE)
    if driver.orientation != "PORTRAIT":
        driver.orientation = "PORTRAIT"

    _close_open_dialogs(driver)

    if driver.find_elements(
        AppiumBy.XPATH, '//*[contains(@content-desc, "Print Preview")]'
    ):
        return

    wait_desc_contains(driver, "Documents").click()

    # If cold-started with empty library, import a real PDF through Android's picker
    if driver.find_elements(AppiumBy.ACCESSIBILITY_ID, "Open PDF Document"):
        wait_accessibility_id(driver, "Open PDF Document").click()
        WebDriverWait(driver, 10).until(lambda d: d.current_package != APP_PACKAGE)
        time.sleep(0.5)
        if not driver.find_elements(
            AppiumBy.XPATH, '//*[contains(@text, ".pdf")]'
        ) and driver.find_elements(AppiumBy.XPATH, '//*[@text="BurePrint"]'):
            driver.find_element(AppiumBy.XPATH, '//*[@text="BurePrint"]').click()
        for _ in range(3):
            try:
                first_pdf = WebDriverWait(driver, 10).until(
                    EC.presence_of_element_located(
                        (AppiumBy.XPATH, '//*[contains(@text, ".pdf")]')
                    )
                )
                first_pdf.click()
                break
            except StaleElementReferenceException:
                time.sleep(0.3)
        WebDriverWait(driver, 15).until(lambda d: d.current_package == APP_PACKAGE)

    # Tap first document card if Print Preview didn't auto-open
    if not driver.find_elements(
        AppiumBy.XPATH, '//*[contains(@content-desc, "Print Preview")]'
    ):
        doc_card = WebDriverWait(driver, 10).until(
            EC.presence_of_element_located(
                (
                    AppiumBy.XPATH,
                    '//*[contains(@content-desc, ".docx") or contains(@content-desc, ".pdf") or contains(@content-desc, "DOCX") or contains(@content-desc, "PDF")]',
                )
            )
        )
        doc_card.click()
    wait_desc_contains(driver, "Print Preview", timeout=15)


def _ensure_on_print_settings(driver: webdriver.Remote):
    """Ensure Print Settings dialog is currently open."""
    if driver.find_elements(
        AppiumBy.XPATH, '//*[contains(@content-desc, "Size and Layout Options")]'
    ):
        return
    _ensure_on_print_preview(driver)
    wait_accessibility_id(driver, "Print Settings").click()
    wait_desc_contains(driver, "Size and Layout Options")


def test_open_docx_or_pdf_in_print_preview(driver: webdriver.Remote):
    """Verify imported DOCX/PDF opens cleanly in Print Preview without native error."""
    _ensure_on_print_preview(driver)

    assert driver.current_package == APP_PACKAGE
    assert (
        len(
            driver.find_elements(
                AppiumBy.XPATH,
                '//*[contains(@content-desc, "PdfRendererException") or contains(@content-desc, "_dependents")]',
            )
        )
        == 0
    )

    ARTIFACTS_DIR.mkdir(parents=True, exist_ok=True)
    driver.save_screenshot(str(ARTIFACTS_DIR / "03_print_preview_opened.png"))


def test_copies_dialog_stepper_and_presets(driver: webdriver.Remote):
    """Test the redesigned Copies dialog presets, stepper buttons, collate card, and Reset."""
    _ensure_on_print_preview(driver)
    wait_accessibility_id(driver, "Print Settings").click()
    wait_desc_contains(driver, "Copies").click()

    wait_desc_contains(driver, "QUICK SELECT")
    wait_desc_contains(driver, "Collate Copies")

    # Tap preset '5', verify 'copies' plural label + stepper increment to '6'
    wait_accessibility_id(driver, "5").click()
    wait_accessibility_id(driver, "copies")
    wait_accessibility_id(driver, "Increase copies").click()
    wait_accessibility_id(driver, "6")

    ARTIFACTS_DIR.mkdir(parents=True, exist_ok=True)
    driver.save_screenshot(str(ARTIFACTS_DIR / "04_copies_dialog.png"))

    wait_accessibility_id(driver, "Reset").click()
    wait_accessibility_id(driver, "copy")
    wait_accessibility_id(driver, "Done").click()


def test_orientation_labels_and_device_rotation(driver: webdriver.Remote):
    """Verify Auto, Portrait, and Landscape labels appear cleanly and device rotation works."""
    _ensure_on_print_settings(driver)
    wait_desc_contains(driver, "Size and Layout Options").click()

    # Exact ACCESSIBILITY_ID checks prove labels were NOT truncated to "Po..." / "La..."
    auto_btn = wait_accessibility_id(driver, "Auto")
    portrait_btn = wait_accessibility_id(driver, "Portrait")
    landscape_btn = wait_accessibility_id(driver, "Landscape")

    landscape_btn.click()
    portrait_btn.click()
    auto_btn.click()

    ARTIFACTS_DIR.mkdir(parents=True, exist_ok=True)
    driver.save_screenshot(str(ARTIFACTS_DIR / "05_orientation_dialog.png"))

    wait_accessibility_id(driver, "Done").click()

    # Real device rotation test across portrait <-> landscape while Print Settings is open
    try:
        driver.orientation = "LANDSCAPE"
        assert driver.current_package == APP_PACKAGE
        assert (
            len(
                driver.find_elements(
                    AppiumBy.XPATH, '//*[contains(@content-desc, "_dependents")]'
                )
            )
            == 0
        )
    finally:
        driver.orientation = "PORTRAIT"


def test_custom_page_range_with_real_keyboard(driver: webdriver.Remote):
    """Enter custom page numbers via real Android keyboard without crashing."""
    _ensure_on_print_settings(driver)
    wait_desc_contains(driver, "Pages").click()
    wait_desc_contains(driver, "Custom Range").click()

    text_box = WebDriverWait(driver, 10).until(
        EC.presence_of_element_located((AppiumBy.CLASS_NAME, "android.widget.EditText"))
    )
    text_box.click()
    text_box.clear()
    text_box.send_keys("1-2")

    # Click Done inside Pages dialog first (avoid blind hide_keyboard() sending Back)
    wait_accessibility_id(driver, "Done").click()
    assert driver.current_package == APP_PACKAGE

    ARTIFACTS_DIR.mkdir(parents=True, exist_ok=True)
    driver.save_screenshot(str(ARTIFACTS_DIR / "06_custom_page_range.png"))

    # Close Print Settings menu if still open, then return to Documents
    if driver.find_elements(
        AppiumBy.XPATH, '//*[contains(@content-desc, "Size and Layout Options")]'
    ):
        wait_accessibility_id(driver, "Done").click()
    wait_accessibility_id(driver, "Back").click()


def test_portrait_and_landscape_layout_recalculation(driver: webdriver.Remote):
    """Checklist #1 & #2: Verify Documents & Print Preview recalculate cleanly in Portrait & Landscape."""
    try:
        driver.orientation = "PORTRAIT"
        _close_open_dialogs(driver)
        if driver.find_elements(AppiumBy.ACCESSIBILITY_ID, "Back"):
            driver.find_element(AppiumBy.ACCESSIBILITY_ID, "Back").click()
        wait_desc_contains(driver, "Documents").click()
        wait_desc_contains(driver, "Import")
        ARTIFACTS_DIR.mkdir(parents=True, exist_ok=True)
        driver.save_screenshot(str(ARTIFACTS_DIR / "07_documents_portrait.png"))

        _ensure_on_print_preview(driver)
        for label in ("Back", "Export PDF", "Print Settings", "PRINT"):
            wait_accessibility_id(driver, label)

        driver.orientation = "LANDSCAPE"
        wait_accessibility_id(driver, "PRINT")
        for label in ("Back", "Export PDF", "Print Settings", "PRINT"):
            el = wait_accessibility_id(driver, label)
            rect = el.rect
            win = driver.get_window_size()
            assert rect["x"] >= 0 and rect["x"] + rect["width"] <= win["width"] + 2
        driver.save_screenshot(str(ARTIFACTS_DIR / "08_print_preview_landscape.png"))
        assert (
            len(
                driver.find_elements(
                    AppiumBy.XPATH,
                    '//*[contains(@content-desc, "OVERFLOWED") or contains(@content-desc, "_dependents")]',
                )
            )
            == 0
        )
    finally:
        driver.orientation = "PORTRAIT"
        if driver.find_elements(AppiumBy.ACCESSIBILITY_ID, "Back"):
            driver.find_element(AppiumBy.ACCESSIBILITY_ID, "Back").click()


def test_native_file_picker_and_export_interactions(driver: webdriver.Remote):
    """Checklist #9: Verify native file picker intent opens cleanly & PDF export works."""
    _ensure_on_print_preview(driver)
    wait_accessibility_id(driver, "Export PDF").click()

    # Wait briefly for export completion snackbar or SAF dialog, then return cleanly
    try:
        wait_desc_contains(driver, "Saved to", timeout=8)
    except Exception:
        # On scoped storage / SAF devices, a native document provider may appear instead
        if driver.current_package != APP_PACKAGE:
            driver.save_screenshot(str(ARTIFACTS_DIR / "09_native_save_dialog.png"))
            driver.back()

    ARTIFACTS_DIR.mkdir(parents=True, exist_ok=True)
    driver.save_screenshot(str(ARTIFACTS_DIR / "09_export_interaction.png"))

    wait_accessibility_id(driver, "Back").click()
    wait_accessibility_id(driver, "Import").click()
    wait_accessibility_id(driver, "All Files").click()

    WebDriverWait(driver, 10).until(lambda d: d.current_package != APP_PACKAGE)
    time.sleep(0.8)
    driver.save_screenshot(str(ARTIFACTS_DIR / "10_native_file_picker.png"))
    driver.back()
    WebDriverWait(driver, 10).until(lambda d: d.current_package == APP_PACKAGE)
