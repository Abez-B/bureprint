import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../../domain/models/print_request.dart';
import '../../../domain/models/printer_device.dart';
import '../printer_rasterizer.dart';

/// Driver for Zebra thermal label and barcode printers using ZPL II (`^XA ... ^GF ... ^XZ`).
/// Compatible with Zebra ZD410, ZD420, ZD220, ZD230, ZT230, GK420d, GX420d, ZP450, LP2844, etc.
class ZplRasterizer implements PrinterRasterizer {
  const ZplRasterizer();

  @override
  String get id => 'driver.thermal.zpl';

  @override
  String get displayName => 'Zebra ZPL II Thermal Label';

  @override
  bool canHandle(PrinterDevice device) {
    // Zebra USB Vendor ID is 0x0A5F (2655 in decimal)
    if (device.vendorId == 0x0A5F || device.vendorId == 2655) {
      return true;
    }
    final name = '${device.name} ${device.model ?? ''}'.toLowerCase();
    return name.contains('zebra') ||
        name.contains('zpl') ||
        name.contains('gk420') ||
        name.contains('gx420') ||
        name.contains('zp450') ||
        name.contains('zp500') ||
        name.contains('zd220') ||
        name.contains('zd230') ||
        name.contains('zd410') ||
        name.contains('zd420') ||
        name.contains('zt230') ||
        name.contains('lp2844');
  }

  @override
  List<int> createJobHeader(PrintSettings settings, String jobName) {
    return const [];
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
    final totalBytes = linesize * heightPixels;
    final copies = math.max(1, settings.copies);

    // Start ZPL label format, set print width & label length in 203 DPI dots
    buffer.add(ascii.encode(
      '^XA\n^PW$widthPixels\n^LL$heightPixels\n^LH0,0\n^FO0,0^GFA,$totalBytes,$totalBytes,$linesize,',
    ));

    // Encode raw bitmap as uppercase ASCII hex for universal ZPL ^GFA compatibility
    const hexChars = '0123456789ABCDEF';
    final hexLine = Uint8List(linesize * 2);
    for (int y = 0; y < heightPixels; y++) {
      final offset = y * linesize;
      for (int x = 0; x < linesize; x++) {
        final b = (offset + x < pixelBytes.length) ? pixelBytes[offset + x] : 0;
        hexLine[x * 2] = hexChars.codeUnitAt((b >> 4) & 0x0F);
        hexLine[x * 2 + 1] = hexChars.codeUnitAt(b & 0x0F);
      }
      buffer.add(hexLine);
    }

    buffer.add(ascii.encode('^FS\n^PQ$copies,0,1,Y\n^XZ\n'));
    return buffer.toBytes();
  }

  @override
  List<int> createJobFooter(String jobName) {
    return const [];
  }
}
