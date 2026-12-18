# Printer Compatibility Matrix

Physical printer validation should only be marked as **Hardware Verified** after successful real-device print tests. Most drivers below are currently **Driver Implemented** (covered by unit/protocol tests) and still need per-model validation on physical hardware.

---

## Supported (Standards-Based — Recommended)

| Model / Brand | Connection | Protocol | Input format | Status |
|---|---|---|---|---|
| Any Mopria / AirPrint / IPP Everywhere Printer | Wi-Fi / LAN | IPP/IPPS (RFC 8010/8011) | `application/pdf`, `image/pwg-raster` | Standards-based (`Get-Printer-Attributes` negotiated) |
| Any IPP-over-USB Printer (USB Class 7/1/4) | USB OTG | HTTP/1.1 + IPP (`RaS2`) | PDF, DOCX, Images | Standards-based (`PwgRasterizer`) |

---

## Driver Implemented (Model Validation Pending)

| Model / Brand | Connection | Protocol | Input format | Status |
|---|---|---|---|---|
| HP LaserJet P1008 (0x03F0:0x4917) | USB OTG | XQX (ZjStream) + `sihpP1006.dl` firmware | PDF, DOCX, TXT, Images | Driver implemented (firmware bundled; remove/externalize for F-Droid) |
| HP LaserJet P1006 (0x03F0:0x3E17) | USB OTG | XQX (ZjStream) + `sihpP1006.dl` firmware | PDF, DOCX, TXT, Images | Driver implemented (firmware bundled; remove/externalize for F-Droid) |
| HP LaserJet P1005 (0x03F0:0x3D17) | USB OTG | XQX (ZjStream) + `sihpP1005.dl` firmware | PDF, DOCX, TXT, Images | Driver implemented (firmware bundled; remove/externalize for F-Droid) |
| HP LaserJet P1007 (0x03F0:0x4817) | USB OTG | XQX (ZjStream) + `sihpP1005.dl` firmware | PDF, DOCX, TXT, Images | Driver implemented (firmware bundled; remove/externalize for F-Droid) |
| HP LaserJet M1005 / M1120 MFP (0x03F0:0x3B17) | USB OTG | XQX (ZjStream) (onboard ROM firmware) | PDF, DOCX, TXT, Images | Driver implemented |
| HP LaserJet P1505 / P1505n | USB OTG | XQX (ZjStream) | PDF, DOCX, TXT, Images | Driver implemented |
| HP OfficeJet / DeskJet / Envy / Smart Tank / LaserJet (PCL models) | USB OTG / Wi-Fi | PCL3 / PCL5e or IPP-over-USB (`RaS2`) | PDF, DOCX, TXT, Images | Driver implemented |
| Brother HL-L2320D / HL-L2321D / HL-2200 / DCP / MFC series | USB OTG / Wi-Fi | Brother PJL / GDI (`brlaser` 1030m) | PDF, DOCX, TXT, Images | Driver implemented (PJL/OOM fixed; duplex sheet padding fixed) |
| Canon PIXMA / MAXIFY / i-SENSYS / MF / imageRUNNER | USB OTG / Wi-Fi | IPP-over-USB (`RaS2`) or PCL5e | PDF, DOCX, TXT, Images | Driver implemented (CAPT models safely blocked below) |
| Epson EcoTank (L-series, ET-series), WorkForce, Stylus, XP | USB OTG / Wi-Fi | Epson ESC/P-R (360/720 DPI `ESC .`) | PDF, DOCX, TXT, Images | Driver implemented |
| Samsung ML / SCX / CLP / CLX / SL-M (0x04E8) | USB OTG / Wi-Fi | Samsung QPDL / SPL (JBIG bands) | PDF, DOCX, TXT, Images | Driver implemented |
| Xerox, Lexmark, Kyocera, Ricoh, Konica Minolta, Dell, OKI, Sharp, Toshiba, Pantum | USB OTG / Wi-Fi | PCL5e / PostScript / IPP-over-USB | PDF, DOCX, TXT, Images | Driver implemented (requires PCL5e, PS, or IPP support on model) |
| Zebra Label Printers (ZD, ZT, GK420, GX420, ZP450, LP2844) | USB OTG | ZPL II (`^GFA` 203 DPI) | PDF, Images | Driver implemented |
| TSPL Thermal Label Printers (TSC, Munbyn, Rollo, Xprinter, Phomemo) | USB OTG | TSPL / TSPL2 (203 DPI `BITMAP`) | PDF, Images | Driver implemented |
| ESC/POS Receipt Printers (Epson TM, Bixolon, Star, Citizen, Rongta, Sunmi) | USB OTG | ESC/POS (203 DPI `GS v 0`, 256-dot bands) | PDF, Images | Driver implemented |

---

## Not Supported (Safely Blocked or Out of Scope)

| Printer / Category | Reason | Behavior in BurePrint |
|---|---|---|
| Canon CAPT / CARPS lasers (`LBP2900`, `LBP3000`, `LBP3010`, `LBP3018`, `LBP3100`, `LBP3250`, `LBP6000`, `LBP6018`) | Proprietary closed host-based CAPT protocol | Explicitly blocked before USB transfer to prevent garbage output |
| HP LaserJet `1018` / `1020` | Proprietary ZjStream/ARM variant requiring external firmware flow | Explicitly blocked for hardware safety |
| Strict URF-only Wi-Fi AirPrint printers (lacking `application/pdf` and `image/pwg-raster`) | Apple URF (`UNIRAST`) raster encoder is not yet implemented | Not supported; may be rejected if printer rejects PWG-Raster |
| Budget USB-only host-based GDI / PCL3GUI / PCLm printers without IPP-over-USB | Proprietary raster compression instead of PCL5e | Unknown USB devices fail safely; VID-matched models lacking PCL5e may not print |
| Bluetooth SPP / BLE thermal or portable printers | No Bluetooth print transport implemented yet | Not discovered/supported (tracked on roadmap) |
| Cloud-only or vendor-account printers | Zero cloud dependencies by design | Not supported |

---

## HP LaserJet P1005 – P1505 Firmware (`.dl`)

Cold-booted HP LaserJet `P1005`, `P1006`, `P1007`, `P1008`, and `P1505` printers require a host `.dl` firmware upload once per power-on:

- **F-Droid build:** Firmware blobs are excluded from the F-Droid package to satisfy strict source-only build rules.
- **How to load `.dl` firmware on F-Droid:**
  1. Download `sihpP1005.dl`, `sihpP1006.dl`, or `sihpP1505.dl` from the [GitHub Releases](https://github.com/Abez-B/bureprint/releases) page.
  2. Open **Settings → Open Source & Community → HP USB Firmware (`.dl`) → Import `.dl` File** inside BurePrint and pick the file once.
  3. BurePrint caches it locally on your device and uploads it automatically whenever you print after powering on the printer.
