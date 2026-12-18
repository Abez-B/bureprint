import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../../domain/models/print_request.dart';
import '../../../domain/models/printer_device.dart';
import '../printer_rasterizer.dart';

/// Driver for Brother monochrome laser printers using Brother PJL & GDI delta rasterization.
/// Compatible with: Brother HL-L2320D, HL-L2321D, HL-L2300D, HL-2240, HL-2270DW, DCP-L2520D, etc.
class BrotherPjlRasterizer implements PrinterRasterizer {
  const BrotherPjlRasterizer();

  @override
  String get id => 'driver.brother.pjl';

  @override
  String get displayName => 'Brother Monochrome Laser (PJL / GDI)';

  @override
  bool canHandle(PrinterDevice device) {
    // Brother Vendor ID is 0x04F9 (1273 in decimal)
    if (device.vendorId == 0x04F9 || device.vendorId == 1273) {
      return true;
    }
    final name = '${device.name} ${device.model ?? ''}'.toLowerCase();
    return name.contains('brother') ||
        name.contains('hl-l23') ||
        name.contains('hl-23') ||
        name.contains('hl-22') ||
        name.contains('dcp-l25') ||
        name.contains('dcp-70');
  }

  @override
  List<int> createJobHeader(PrintSettings settings, String jobName) {
    final buffer = BytesBuilder();

    // 1. Initial 128 null sync bytes
    buffer.add(Uint8List(128));

    // Clean job name
    final safeJobName = jobName.replaceAll(RegExp(r'[^a-zA-Z0-9_\-\. ]'), '_');

    // 2. PJL Universal Exit Language & Job Header
    final pjl = StringBuffer();
    pjl.write('\x1B%-12345X@PJL\n');
    pjl.write('@PJL JOB NAME="$safeJobName"\n');

    buffer.add(utf8.encode(pjl.toString()));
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
    final output = BytesBuilder();

    // 1. Emit PJL/PCL session initialization ONLY on page 0.
    // Re-emitting UEL (\x1B%-12345X), PJL, \x1BE, or \x1B&l#S between pages aborts
    // the active duplex sheet buffer and causes blank/misordered first pages.
    if (pageIndex == 0) {
      final pagePjl = StringBuffer();
      final copies = math.max(1, settings.copies);
      final paperName = _mapPaperSize(settings.paperSize);
      final useDuplex = settings.duplex;

      pagePjl.write('@PJL SET RAS1200MODE = FALSE\n');
      pagePjl.write('@PJL SET RESOLUTION = 600\n');
      pagePjl.write('@PJL SET COPIES = $copies\n');
      pagePjl.write(
          '@PJL SET ECONOMODE = ${settings.quality == PrintQuality.draft ? "ON" : "OFF"}\n');
      pagePjl.write('@PJL SET SOURCETRAY = AUTO\n');
      pagePjl.write('@PJL SET MEDIATYPE = REGULAR\n');
      pagePjl.write('@PJL SET PAPER = $paperName\n');
      pagePjl.write('@PJL SET PAGEPROTECT = AUTO\n');
      // DocumentRasterizerEngine already rotates landscape sheets into portrait feed orientation
      pagePjl.write('@PJL SET ORIENTATION = PORTRAIT\n');
      if (useDuplex) {
        final binding = settings.duplexMode == DuplexMode.shortEdge
            ? 'SHORTEDGE'
            : 'LONGEDGE';
        pagePjl.write('@PJL SET DUPLEX = ON\n');
        pagePjl.write('@PJL SET BINDING = $binding\n');
      } else {
        pagePjl.write('@PJL SET DUPLEX = OFF\n');
      }
      pagePjl.write('@PJL ENTER LANGUAGE = PCL\n');
      pagePjl.write('\x1BE');
      pagePjl.write('\x1B&l${copies}X');
      if (useDuplex) {
        // PCL5 ESC & l # S: 1 = Duplex Long-Edge Binding, 2 = Duplex Short-Edge Binding.
        final duplexCode = settings.duplexMode == DuplexMode.shortEdge ? 2 : 1;
        pagePjl.write('\x1B&l${duplexCode}S');
      } else {
        pagePjl.write('\x1B&l0S');
      }
      output.add(utf8.encode(pagePjl.toString()));
    }
    final paperName = _mapPaperSize(settings.paperSize);

    // Clamp raster dimensions to Brother hardware printable buffer bounds (e.g., A4 max 595 bytes x 6816 lines)
    final maxHwBytes = _maxLineBytesForPaper(paperName);
    final maxHwLines = _maxLinesForPaper(paperName);
    final effectiveBpl = math.min(linesize, maxHwBytes);
    final effectiveHeight = math.min(heightPixels, maxHwLines);

    // Line buffers
    final currentLine = Uint8List(effectiveBpl);
    final referenceLine = Uint8List(effectiveBpl);
    final block = _BrotherBlock();
    const linesPerBand = 64;

    // Line 0: encode without reference
    final len0 = math.min(effectiveBpl, pixelBytes.length);
    currentLine.setRange(0, len0, pixelBytes, 0);
    if (len0 < effectiveBpl) {
      currentLine.fillRange(len0, effectiveBpl, 0);
    }
    block.addLine(_encodeLineWithoutReference(currentLine));
    referenceLine.setRange(0, effectiveBpl, currentLine);

    // 2. Start Brother raster stream command
    output.add(ascii.encode('\x1B*b1030m'));

    for (int y = 1; y < effectiveHeight; y++) {
      final lineOffset = y * linesize;
      final remaining = pixelBytes.length - lineOffset;
      if (remaining <= 0) break;

      final copyLen = math.min(effectiveBpl, remaining);
      currentLine.setRange(0, copyLen, pixelBytes, lineOffset);
      if (copyLen < effectiveBpl) {
        currentLine.fillRange(copyLen, effectiveBpl, 0);
      }

      Uint8List encoded;
      if (y % linesPerBand == 0) {
        block.flush(output);
        encoded = _encodeLineWithoutReference(currentLine);
      } else {
        encoded = _encodeLineWithReference(currentLine, referenceLine);
        if (!block.lineFits(encoded.length)) {
          block.flush(output);
          encoded = _encodeLineWithoutReference(currentLine);
        }
      }

      block.addLine(encoded);
      referenceLine.setRange(0, effectiveBpl, currentLine);
    }

    block.flush(output);

    // End raster stream & form feed (eject sheet)
    output.add(ascii.encode('1030M\x0C'));
    return output.toBytes();
  }

  @override
  List<int> createJobFooter(String jobName) {
    final safeJobName = jobName.replaceAll(RegExp(r'[^a-zA-Z0-9_\-\. ]'), '_');
    final footer =
        '\x1B%-12345X@PJL\n@PJL EOJ NAME="$safeJobName"\n\x1B%-12345X';
    return utf8.encode(footer);
  }

  String _mapPaperSize(String paperSize) {
    final lower = paperSize.toLowerCase();
    if (lower.contains('a4')) return 'A4';
    if (lower.contains('a3')) return 'A3';
    if (lower.contains('a5')) return 'A5';
    if (lower.contains('legal')) return 'LEGAL';
    if (lower.contains('executive')) return 'EXECUTIVE';
    if (lower.contains('tabloid')) return 'TABLOID';
    return 'LETTER';
  }

  static int _maxLineBytesForPaper(String paperName) {
    return switch (paperName) {
      'A4' => 595, // 4760 px at 600 DPI (brlaser HWMargins=12pt)
      'A5' => 412,
      'LEGAL' => 612,
      'EXECUTIVE' => 519,
      'A3' => 856,
      _ => 612, // LETTER: 4896 px
    };
  }

  static int _maxLinesForPaper(String paperName) {
    return switch (paperName) {
      'A4' => 6816,
      'A5' => 4768,
      'LEGAL' => 8208,
      'EXECUTIVE' => 6108,
      'A3' => 9792,
      _ => 6400, // LETTER
    };
  }

  static bool _allZeros(Uint8List line) {
    for (int i = 0; i < line.length; i++) {
      if (line[i] != 0) return false;
    }
    return true;
  }

  static Uint8List _encodeLineWithoutReference(Uint8List line) {
    if (_allZeros(line)) {
      return Uint8List.fromList([0xFF]);
    }
    final buf = BytesBuilder();
    buf.addByte(1); // 1 edit
    _writeSubstitute(0, line, 0, line.length, buf);
    return buf.toBytes();
  }

  static Uint8List _encodeLineWithReference(
      Uint8List line, Uint8List reference) {
    if (_allZeros(line)) {
      return Uint8List.fromList([0xFF]);
    }

    final output = BytesBuilder();
    output.addByte(0); // placeholder for edit count

    const maxEdits = 254;
    int numEdits = 0;
    int i = 0;
    int refI = 0;

    int lastMismatch = line.length;
    while (lastMismatch > 0 &&
        line[lastMismatch - 1] == reference[lastMismatch - 1]) {
      lastMismatch--;
    }

    while (i < lastMismatch) {
      // Skip matching bytes
      int offset = 0;
      while (i < lastMismatch && line[i] == reference[refI]) {
        offset++;
        i++;
        refI++;
      }
      if (i >= lastMismatch) break;

      numEdits++;
      if (numEdits == maxEdits) {
        _writeSubstitute(offset, line, i, lastMismatch, output);
        break;
      }

      int repeatCount = 1;
      final byteVal = line[i];
      while (
          i + repeatCount < lastMismatch && line[i + repeatCount] == byteVal) {
        repeatCount++;
      }

      if (repeatCount >= 3) {
        _writeRepeat(offset, repeatCount, byteVal, output);
        i += repeatCount;
        refI += repeatCount;
      } else {
        int subLen = 1;
        while (i + subLen < lastMismatch) {
          if (line[i + subLen] == reference[refI + subLen] &&
              i + subLen + 1 < lastMismatch &&
              line[i + subLen + 1] == reference[refI + subLen + 1]) {
            break;
          }
          subLen++;
        }
        _writeSubstitute(offset, line, i, i + subLen, output);
        i += subLen;
        refI += subLen;
      }
    }

    final bytes = output.toBytes();
    bytes[0] = numEdits.clamp(0, 255);
    return bytes;
  }

  static void _writeOverflow(int value, BytesBuilder out) {
    if (value >= 0) {
      if (value < 255) {
        out.addByte(value);
      } else {
        int count255 = value ~/ 255;
        for (int i = 0; i < count255; i++) {
          out.addByte(255);
        }
        out.addByte(value % 255);
      }
    }
  }

  static void _writeSubstitute(
      int offset, Uint8List line, int start, int end, BytesBuilder out) {
    const offsetMax = 15;
    const countMax = 7;
    final count = (end - start) - 1;

    final offsetLow = math.min(offset, offsetMax);
    final countLow = math.min(count, countMax);

    out.addByte((offsetLow << 3) | countLow);
    _writeOverflow(offset - offsetMax, out);
    _writeOverflow(count - countMax, out);
    out.add(line.sublist(start, end));
  }

  static void _writeRepeat(int offset, int count, int value, BytesBuilder out) {
    const offsetMax = 3;
    const countMax = 31;
    final adjustedCount = count - 2;

    final offsetLow = math.min(offset, offsetMax);
    final countLow = math.min(adjustedCount, countMax);

    out.addByte(128 | (offsetLow << 5) | countLow);
    _writeOverflow(offset - offsetMax, out);
    _writeOverflow(adjustedCount - countMax, out);
    out.addByte(value);
  }
}

class _BrotherBlock {
  static const maxBlockSize = 16350;
  final List<Uint8List> _lines = [];
  int _lineBytes = 0;

  bool get isEmpty => _lineBytes == 0;

  bool lineFits(int size) => _lineBytes + size < maxBlockSize;

  void addLine(Uint8List line) {
    _lineBytes += line.length;
    _lines.add(line);
  }

  void flush(BytesBuilder target) {
    if (isEmpty) return;
    final headerStr =
        '${_lineBytes + 2}w\x00${String.fromCharCode(_lines.length)}';
    target.add(latin1.encode(headerStr));
    for (final line in _lines) {
      target.add(line);
    }
    _lineBytes = 0;
    _lines.clear();
  }
}
