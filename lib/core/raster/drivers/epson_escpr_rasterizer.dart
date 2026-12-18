import 'dart:math' as math;
import 'dart:typed_data';

import '../../../domain/models/print_request.dart';
import '../../../domain/models/printer_device.dart';
import '../printer_rasterizer.dart';

/// Driver for Epson inkjet printers using Epson ESC/P-R / ESC/P2 Raster commands.
/// Compatible with Epson EcoTank (L-series, ET-series), WorkForce (WF-series),
/// Stylus, Expression (XP-series), Artisan, and Ink Tank printers.
class EpsonEscprRasterizer implements PrinterRasterizer {
  const EpsonEscprRasterizer();

  @override
  String get id => 'driver.epson.escpr';

  @override
  String get displayName => 'Epson ESC/P-R (EcoTank / WorkForce)';

  @override
  bool canHandle(PrinterDevice device) {
    // Epson USB Vendor ID is 0x04B8 (1208 in decimal)
    if (device.vendorId == 0x04B8 || device.vendorId == 1208) {
      final name = '${device.name} ${device.model ?? ''}'.toLowerCase();
      // Receipt POS models (TM-T, TM-M) use ESC/POS, not ESC/P-R
      if (name.contains('tm-t') ||
          name.contains('tm-m') ||
          name.contains('tm-u') ||
          name.contains('receipt')) {
        return false;
      }
      return true;
    }
    final name = '${device.name} ${device.model ?? ''}'.toLowerCase();
    return name.contains('epson') &&
            !name.contains('tm-t') &&
            !name.contains('tm-m') &&
            !name.contains('receipt') ||
        name.contains('ecotank') ||
        name.contains('workforce') ||
        name.contains('stylus') ||
        name.contains('artisan') ||
        name.contains('xp-') ||
        name.contains('et-') ||
        name.contains('wf-') ||
        name.contains('l3110') ||
        name.contains('l3150') ||
        name.contains('l3210') ||
        name.contains('l3250') ||
        name.contains('l380') ||
        name.contains('l805') ||
        name.contains('l130');
  }

  @override
  List<int> createJobHeader(PrintSettings settings, String jobName) {
    final buffer = BytesBuilder();

    // 1. Initial Reset (ESC @)
    buffer.add([0x1B, 0x40]);

    // 2. Enter Graphics Mode: ESC ( G [len_low] [len_high] [mode]
    buffer.add([0x1B, 0x28, 0x47, 0x01, 0x00, 0x01]);

    // 3. Set Unit: ESC ( U [len_l] [len_h] [unit]
    // Base grid 3600 DPI: 0x0A = 360 DPI, 0x05 = 720 DPI
    final unit = settings.quality == PrintQuality.high ? 0x05 : 0x0A;
    buffer.add([0x1B, 0x28, 0x55, 0x01, 0x00, unit]);

    // 4. Page length and margins at chosen DPI
    final geom = _resolvePageGeometry(
      settings.paperSize,
      highDpi: settings.quality == PrintQuality.high,
    );
    final pageLengthDots = geom.lengthDots;
    final pLLow = pageLengthDots & 0xFF;
    final pLHigh = (pageLengthDots >> 8) & 0xFF;

    // ESC ( C [2] [0] [length_l] [length_h]
    buffer.add([0x1B, 0x28, 0x43, 0x02, 0x00, pLLow, pLHigh]);

    // Page top/bottom margins: ESC ( c [4] [0] [top_l] [top_h] [bottom_l] [bottom_h]
    buffer.add([0x1B, 0x28, 0x63, 0x04, 0x00, 0x00, 0x00, pLLow, pLHigh]);

    return buffer.toBytes();
  }

  @override
  List<int> encodePage({
    required Uint8List pixelBytes,
    required int widthPixels,
    required int heightPixels,
    required int linesize,
    required PrintSettings settings,
    required int pageIndex,
    required int totalPages,
  }) {
    final buffer = BytesBuilder();

    // Raster transfer unit matching canvas DPI (360 DPI or 720 DPI)
    final vUnit = settings.quality == PrintQuality.high ? 0x05 : 0x0A;
    final hUnit = vUnit;

    // In ESC ., nL/nH specifies the number of PIXELS (dots) per scanline, NOT bytes!
    final nL = widthPixels & 0xFF;
    final nH = (widthPixels >> 8) & 0xFF;

    int pendingSkipRows = 0;

    for (int y = 0; y < heightPixels; y++) {
      final offset = y * linesize;
      if (offset >= pixelBytes.length) break;

      final copyLen = math.min(linesize, pixelBytes.length - offset);
      final line = Uint8List.sublistView(pixelBytes, offset, offset + copyLen);

      bool isBlank = true;
      for (int i = 0; i < line.length; i++) {
        if (line[i] != 0) {
          isBlank = false;
          break;
        }
      }

      if (isBlank) {
        pendingSkipRows++;
        continue;
      }

      // Advance accumulated blank lines efficiently via ESC ( v
      if (pendingSkipRows > 0) {
        while (pendingSkipRows > 0) {
          final step = math.min(pendingSkipRows, 30000);
          buffer.add([
            0x1B,
            0x28,
            0x76,
            0x02,
            0x00,
            step & 0xFF,
            (step >> 8) & 0xFF,
          ]);
          pendingSkipRows -= step;
        }
      }

      // Reset horizontal print head to column 0: ESC $ 0 0
      buffer.add([0x1B, 0x24, 0x00, 0x00]);

      // Encode raster scanline using ESC . (1-bit black raster graphics):
      // ESC . [compression=0 (raw)] [v_unit] [h_unit] [m=1 line] [nL] [nH] [data...]
      buffer.add([0x1B, 0x2E, 0x00, vUnit, hUnit, 0x01, nL, nH]);
      buffer.add(line);

      // Advance vertically by 1 dot row: ESC ( v [2] [0] [1] [0]
      buffer.add([0x1B, 0x28, 0x76, 0x02, 0x00, 0x01, 0x00]);
    }

    // Form Feed: Eject sheet
    buffer.add([0x0C]);

    return buffer.toBytes();
  }

  @override
  List<int> createJobFooter(String jobName) {
    // Reset printer to clear graphics state
    return [0x1B, 0x40];
  }

  ({int lengthDots, int widthDots}) _resolvePageGeometry(
    String paperSize, {
    required bool highDpi,
  }) {
    final lower = paperSize.toLowerCase();
    final mult = highDpi ? 2 : 1; // 720 DPI vs 360 DPI
    if (lower.contains('letter')) {
      return (lengthDots: 3960 * mult, widthDots: 3060 * mult);
    }
    if (lower.contains('legal')) {
      return (lengthDots: 5040 * mult, widthDots: 3060 * mult);
    }
    if (lower.contains('a5')) {
      return (lengthDots: 2976 * mult, widthDots: 2097 * mult);
    }
    if (lower.contains('4x6')) {
      return (lengthDots: 2160 * mult, widthDots: 1440 * mult);
    }
    if (lower.contains('5x7')) {
      return (lengthDots: 2520 * mult, widthDots: 1800 * mult);
    }
    // Default ISO A4 at 360 DPI: 297mm = 4209 dots, 210mm = 2976 dots
    return (lengthDots: 4209 * mult, widthDots: 2976 * mult);
  }
}
