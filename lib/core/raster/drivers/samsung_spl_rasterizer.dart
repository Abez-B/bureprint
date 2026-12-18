import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../../domain/models/print_request.dart';
import '../../../domain/models/printer_device.dart';
import '../printer_rasterizer.dart';
import 'hp_xqx_rasterizer.dart';

/// Driver for Samsung monochrome and color laser printers using real Samsung QPDL (SPL)
/// binary framing as implemented in SpliX.
/// Compatible with Samsung ML (ML-1610, ML-1640, ML-2160, ML-2165, ML-2525),
/// SCX (SCX-3200, SCX-3400, SCX-4300, SCX-4521), SL-M (SL-M2020, SL-M2070), and CLP/CLX series.
class SamsungSplRasterizer implements PrinterRasterizer {
  const SamsungSplRasterizer();

  @override
  String get id => 'driver.samsung.spl';

  @override
  String get displayName => 'Samsung Laser (SPL / QPDL)';

  @override
  bool canHandle(PrinterDevice device) {
    // Samsung USB Vendor ID is 0x04E8 (1256 in decimal)
    if (device.vendorId == 0x04E8 || device.vendorId == 1256) {
      return true;
    }
    final name = '${device.name} ${device.model ?? ''}'.toLowerCase();
    return name.contains('samsung') ||
        name.contains('ml-') ||
        name.contains('scx-') ||
        name.contains('sl-m') ||
        name.contains('clp-') ||
        name.contains('clx-');
  }

  @override
  List<int> createJobHeader(PrintSettings settings, String jobName) {
    final safeJob = jobName.replaceAll(RegExp(r'[^a-zA-Z0-9_\-\. ]'), '_');
    final paper = _mapPaperName(settings.paperSize);

    final pjl = StringBuffer()
      ..write('\x1B%-12345X@PJL\r\n')
      ..write('@PJL JOB NAME="$safeJob"\r\n')
      ..write('@PJL SET PAGEPROTECT = AUTO\r\n')
      ..write('@PJL SET RESOLUTION = 600\r\n')
      ..write('@PJL SET COPIES = ${math.max(1, settings.copies)}\r\n')
      ..write(
          '@PJL SET ECONOMODE = ${settings.quality == PrintQuality.draft ? "ON" : "OFF"}\r\n')
      ..write('@PJL SET PAPERTYPE = NORMAL\r\n')
      ..write('@PJL SET PAPER = $paper\r\n');

    if (settings.duplex) {
      final duplexMode = settings.duplexMode == DuplexMode.shortEdge
          ? 'SHORTEDGE'
          : 'LONGEDGE';
      pjl.write('@PJL SET DUPLEX = ON\r\n');
      pjl.write('@PJL SET BINDING = $duplexMode\r\n');
    } else {
      pjl.write('@PJL SET DUPLEX = OFF\r\n');
    }

    pjl.write('@PJL ENTER LANGUAGE = QPDL\r\n');
    return utf8.encode(pjl.toString());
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

    final copies = math.max(1, settings.copies);
    final paperCode = _mapPaperCode(settings.paperSize);
    final useDuplex = settings.duplex && totalPages > 1;
    final duplex = useDuplex ? 1 : 0;
    final tumble =
        (useDuplex && settings.duplexMode == DuplexMode.shortEdge) ? 1 : 0;

    // 1. QPDL BeginPage Record (Type 0x00, 17-byte header matching SpliX)
    final beginPage = Uint8List(17);
    final bpBd = ByteData.view(beginPage.buffer);
    beginPage[0] = 0x00; // Record type: BeginPage
    beginPage[1] = 6; // Y Resolution / 100 (600 DPI)
    bpBd.setUint16(2, copies, Endian.big);
    beginPage[4] = paperCode;
    bpBd.setUint16(5, widthPixels, Endian.big);
    bpBd.setUint16(7, heightPixels, Endian.big);
    beginPage[9] = 1; // PaperSource: Auto
    beginPage[10] = 0; // Unknow / Reserved
    beginPage[11] = duplex;
    beginPage[12] = tumble;
    beginPage[13] = 0;
    beginPage[14] = 0x02; // QPDL version 2
    beginPage[15] = 0;
    beginPage[16] = 6; // X Resolution / 100 (600 DPI)
    buffer.add(beginPage);

    // 2. Encode page into 128-line JBIG-compressed bands (QPDL Record 0x0C, mode 0x11)
    const bandHeight = 128;
    int bandNum = 0;
    for (int yStart = 0; yStart < heightPixels; yStart += bandHeight) {
      final curH = math.min(bandHeight, heightPixels - yStart);
      final bandBitmap = Uint8List(linesize * curH);
      final srcOffset = yStart * linesize;
      final copyLen =
          math.min(bandBitmap.length, pixelBytes.length - srcOffset);
      if (copyLen > 0) {
        bandBitmap.setRange(0, copyLen, pixelBytes, srcOffset);
      }

      // Skip trailing blank bands cleanly? Keep sequential bands up to heightPixels
      final jbig = JbigBilevelEncoder.encode(
        width: widthPixels,
        height: curH,
        bitmap: bandBitmap,
      );

      final bandHeader = Uint8List(12);
      final bhBd = ByteData.view(bandHeader.buffer);
      bandHeader[0] = 0x0C; // Record type: BandData
      bandHeader[1] = bandNum & 0xFF;
      bhBd.setUint16(2, widthPixels, Endian.big);
      bhBd.setUint16(4, curH, Endian.big);
      bandHeader[6] = 0x04; // Color plane: Black (K)
      bandHeader[7] = 0x11; // Compression: JBIG (0x11)
      // Payload = 20-byte BIH + JBIG compressed stream
      final payloadLen = jbig.bih.length + jbig.payload.length;
      bhBd.setUint32(8, payloadLen, Endian.big);

      buffer.add(bandHeader);
      buffer.add(jbig.bih);
      buffer.add(jbig.payload);

      bandNum++;
    }

    // 3. QPDL EndPage Record (0x01, copies)
    buffer.add([0x01, copies & 0xFF]);

    return buffer.toBytes();
  }

  @override
  List<int> createJobFooter(String jobName) {
    final out = BytesBuilder();
    // QPDL EndDoc (0x09) + PJL EOJ
    out.addByte(0x09);
    out.add(utf8.encode('\x1B%-12345X@PJL EOJ\r\n\x1B%-12345X'));
    return out.toBytes();
  }

  String _mapPaperName(String raw) {
    final lower = raw.toLowerCase();
    if (lower.contains('letter')) return 'LETTER';
    if (lower.contains('legal')) return 'LEGAL';
    if (lower.contains('a5')) return 'A5';
    if (lower.contains('b5')) return 'B5';
    return 'A4';
  }

  int _mapPaperCode(String raw) {
    final lower = raw.toLowerCase();
    if (lower.contains('letter')) return 0x00;
    if (lower.contains('legal')) return 0x01;
    if (lower.contains('executive')) return 0x03;
    if (lower.contains('b5')) return 0x0B;
    if (lower.contains('a5')) return 0x10;
    return 0x02; // A4
  }
}
