import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../../domain/models/print_request.dart';
import '../../../domain/models/printer_device.dart';
import '../printer_rasterizer.dart';

/// Driver for ESC/POS receipt printers (58mm / 80mm POS thermal printers:
/// Epson TM-T/TM-M, Bixolon, Star Micronics, Citizen, Rongta, Xprinter, Sunmi, iMin).
class EscPosRasterizer implements PrinterRasterizer {
  const EscPosRasterizer();

  @override
  String get id => 'driver.escpos';

  @override
  String get displayName => 'ESC/POS Thermal Receipt';

  @override
  bool canHandle(PrinterDevice device) {
    // Common POS thermal vendor IDs: Bixolon (0x1504), Star (0x0519), Citizen (0x1D90), Rongta (0x0FE6)
    if (device.vendorId == 0x1504 ||
        device.vendorId == 0x0519 ||
        device.vendorId == 0x1D90 ||
        device.vendorId == 0x0FE6) {
      return true;
    }
    final name = '${device.name} ${device.model ?? ''}'.toLowerCase();
    return name.contains('esc/pos') ||
        name.contains('escpos') ||
        RegExp(r'\bpos\b').hasMatch(name) ||
        name.contains('pos-') ||
        name.contains('-pos') ||
        name.contains('receipt') ||
        name.contains('thermal') ||
        name.contains('58mm') ||
        name.contains('80mm') ||
        name.contains('bixolon') ||
        name.contains('star ') ||
        name.contains('citizen') ||
        name.contains('rongta') ||
        name.contains('sunmi') ||
        name.contains('xp-58') ||
        name.contains('xp-80') ||
        name.contains('tm-t') ||
        name.contains('tm-m');
  }

  @override
  List<int> createJobHeader(PrintSettings settings, String jobName) {
    // ESC @: Initialize printer
    return [0x1B, 0x40];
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

    // GS v 0: Print raster bit image in 256-dot bands to avoid thermal printer FIFO buffer overflow
    // Format: 0x1D, 0x76, 0x30, mode (0), xL, xH, yL, yH, data...
    final xL = linesize % 256;
    final xH = linesize ~/ 256;
    const bandHeight = 256;

    for (int y = 0; y < heightPixels; y += bandHeight) {
      final h = math.min(bandHeight, heightPixels - y);
      final offset = y * linesize;
      final byteCount = h * linesize;
      final copyLen = math.min(byteCount, pixelBytes.length - offset);

      if (copyLen <= 0) break;

      final bandBytes = Uint8List.sublistView(
        pixelBytes,
        offset,
        offset + copyLen,
      );

      final yL = h % 256;
      final yH = h ~/ 256;

      buffer.add([0x1D, 0x76, 0x30, 0x00, xL, xH, yL, yH]);
      buffer.add(bandBytes);
    }

    // Feed lines & Cut paper
    buffer.add([0x1B, 0x64, 0x04]); // feed 4 lines
    buffer.add([0x1D, 0x56, 0x42, 0x00]); // GS V B 0 (cut)

    return buffer.toBytes();
  }

  @override
  List<int> createJobFooter(String jobName) {
    return [0x1B, 0x40]; // Reset
  }
}

/// Universal standard PCL3 / PCL5 / PCL5e rasterizer for HP, Canon, Xerox,
/// Lexmark, Kyocera, Ricoh, Konica Minolta, Dell, OKI, Sharp, Toshiba, and Pantum.
class StandardPclRasterizer implements PrinterRasterizer {
  const StandardPclRasterizer();

  @override
  String get id => 'driver.pcl';

  @override
  String get displayName => 'Standard PCL3 / PCL5e Universal';

  @override
  bool canHandle(PrinterDevice device) {
    final name = '${device.name} ${device.model ?? ''}'.toLowerCase();

    // Explicitly reject proprietary host-based printers that do NOT speak PCL:
    // 1. HP LaserJet P1000 / P1500 / 1018 / 1020 / M1005 / M1120 series (ZjStream / XQX)
    if (name.contains('p1005') ||
        name.contains('p1006') ||
        name.contains('p1007') ||
        name.contains('p1008') ||
        name.contains('p1505') ||
        name.contains('m1005') ||
        name.contains('m1120') ||
        name.contains('1018') ||
        name.contains('1020')) {
      return false;
    }
    if (device.vendorId == 0x03F0 &&
        (device.productId == 0x4117 || device.productId == 0x2B17)) {
      return false;
    }

    // 2. Canon CAPT / CARPS host-based laser printers (e.g. LBP2900, LBP3000, LBP6000)
    if (name.contains('capt') ||
        name.contains('carps') ||
        name.contains('lbp2900') ||
        name.contains('lbp3000') ||
        name.contains('lbp3010') ||
        name.contains('lbp3018') ||
        name.contains('lbp3100') ||
        name.contains('lbp3250') ||
        name.contains('lbp6000') ||
        name.contains('lbp6018')) {
      return false;
    }
    if (device.vendorId == 0x04A9 &&
        const {
          0x2676,
          0x266A,
          0x26DA,
          0x26E0,
          0x26ED,
        }.contains(device.productId)) {
      return false;
    }

    // Known PCL-supporting USB vendor IDs across office & consumer brands
    if (const {
      0x03F0, // HP
      0x04A9, // Canon
      0x0924, // Xerox
      0x043D, // Lexmark
      0x0482, // Kyocera
      0x05CA, // Ricoh
      0x132B, // Konica Minolta
      0x413C, // Dell
      0x06BC, // OKI
      0x04DD, // Sharp
      0x08A6, // Toshiba
      0x232B, // Pantum
    }.contains(device.vendorId)) {
      return true;
    }

    return name.contains('hp') ||
        name.contains('deskjet') ||
        name.contains('officejet') ||
        name.contains('envy') ||
        name.contains('photosmart') ||
        name.contains('smart tank') ||
        name.contains('ink tank') ||
        name.contains('pagewide') ||
        name.contains('neverstop') ||
        name.contains('laserjet') ||
        name.contains('canon') ||
        name.contains('pixma') ||
        name.contains('maxify') ||
        name.contains('imagerunner') ||
        name.contains('imageclass') ||
        name.contains('xerox') ||
        name.contains('phaser') ||
        name.contains('workcentre') ||
        name.contains('versalink') ||
        name.contains('docuprint') ||
        name.contains('lexmark') ||
        name.contains('kyocera') ||
        name.contains('ecosys') ||
        name.contains('taskalfa') ||
        name.contains('ricoh') ||
        name.contains('aficio') ||
        name.contains('konica') ||
        name.contains('minolta') ||
        name.contains('bizhub') ||
        name.contains('dell') ||
        name.contains('oki') ||
        name.contains('sharp') ||
        name.contains('toshiba') ||
        name.contains('e-studio') ||
        name.contains('pantum') ||
        name.contains('pcl');
  }

  @override
  List<int> createJobHeader(PrintSettings settings, String jobName) {
    final safeJob = jobName.replaceAll(RegExp(r'[^a-zA-Z0-9_\-\. ]'), '_');
    final copies = math.max(1, settings.copies);
    // PCL5 ESC & l # S: 0 = Simplex, 1 = Long-Edge Binding, 2 = Short-Edge Binding.
    final duplexCode = settings.duplex
        ? (settings.duplexMode == DuplexMode.shortEdge ? 2 : 1)
        : 0;
    final pjl = StringBuffer();
    pjl.write('\x1B%-12345X@PJL\n');
    pjl.write('@PJL JOB NAME="$safeJob"\n');
    pjl.write('@PJL SET COPIES = $copies\n');
    pjl.write('@PJL SET ORIENTATION = PORTRAIT\n');
    if (settings.duplex) {
      final binding = settings.duplexMode == DuplexMode.shortEdge
          ? 'SHORTEDGE'
          : 'LONGEDGE';
      pjl.write('@PJL SET DUPLEX = ON\n');
      pjl.write('@PJL SET BINDING = $binding\n');
    } else {
      pjl.write('@PJL SET DUPLEX = OFF\n');
    }
    pjl.write('@PJL ENTER LANGUAGE = PCL\n');
    // Strictly order PCL5 page controls before Simplex/Duplex (&l#S) so paper size
    // or orientation commands never trigger an extra blank page eject on side 1.
    // DocumentRasterizerEngine already rotates landscape sheets into portrait feed.
    pjl.write('\x1BE'); // PCL Printer Reset
    pjl.write('\x1B&l${_mapPaperCode(settings.paperSize)}A'); // Paper Size
    pjl.write('\x1B&l0O'); // Portrait feed orientation
    pjl.write('\x1B&l0E'); // Zero top margin
    pjl.write('\x1B&l${copies}X'); // Copies
    pjl.write(
        '\x1B&l${duplexCode}S'); // Simplex / Duplex (must follow size/orient)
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
    // Match PCL raster DPI cleanly to canvas pixel geometry
    final dpi = (widthPixels > 3500 || heightPixels > 5000)
        ? 600
        : ((widthPixels > 1800) ? 300 : 150);

    // Position raster origin at (0,0), set resolution & presentation mode
    buffer.add(ascii.encode('\x1B*p0x0Y'));
    buffer.add(ascii.encode('\x1B*t${dpi}R'));
    buffer.add(ascii.encode('\x1B*r0F'));
    // Select raster compression mode 2 (TIFF PackBits / Run-length): ESC * b 2 M
    buffer.add(ascii.encode('\x1B*b2M'));
    // Start raster graphics at current cursor: ESC * r 1 A
    buffer.add(ascii.encode('\x1B*r1A'));

    for (int y = 0; y < heightPixels; y++) {
      final offset = y * linesize;
      if (offset >= pixelBytes.length) break;
      final line = Uint8List.sublistView(
        pixelBytes,
        offset,
        (offset + linesize).clamp(0, pixelBytes.length),
      );

      final compressed = _encodePackBits(line);
      buffer.add(ascii.encode('\x1B*b${compressed.length}W'));
      buffer.add(compressed);
    }

    // End raster graphics (ESC * r C works across PCL3/5/5e) and Form Feed
    buffer.add(ascii.encode('\x1B*rC\x0C'));
    return buffer.toBytes();
  }

  static int _mapPaperCode(String paperSize) {
    final lower = paperSize.toLowerCase();
    if (lower.contains('letter')) return 2;
    if (lower.contains('legal')) return 3;
    if (lower.contains('executive')) return 1;
    if (lower.contains('a5')) return 25;
    if (lower.contains('b5')) return 45;
    if (lower.contains('a3')) return 27;
    if (lower.contains('4x6')) return 71;
    if (lower.contains('5x7')) return 72;
    return 26; // Default ISO A4
  }

  /// PCL Mode 2 (TIFF PackBits) byte run-length encoder.
  static Uint8List _encodePackBits(Uint8List src) {
    final out = BytesBuilder();
    int i = 0;
    while (i < src.length) {
      int runLen = 1;
      while (i + runLen < src.length &&
          src[i + runLen] == src[i] &&
          runLen < 128) {
        runLen++;
      }

      if (runLen > 1) {
        out.addByte((1 - runLen) & 0xFF);
        out.addByte(src[i]);
        i += runLen;
      } else {
        int litLen = 1;
        while (i + litLen < src.length && litLen < 128) {
          if (i + litLen + 1 < src.length &&
              src[i + litLen] == src[i + litLen + 1] &&
              (i + litLen + 2 >= src.length ||
                  src[i + litLen] == src[i + litLen + 2])) {
            break;
          }
          litLen++;
        }
        out.addByte(litLen - 1);
        out.add(Uint8List.sublistView(src, i, i + litLen));
        i += litLen;
      }
    }
    return out.toBytes();
  }

  @override
  List<int> createJobFooter(String jobName) {
    return utf8.encode('\x1B%-12345X@PJL EOJ\n\x1B%-12345X');
  }
}
