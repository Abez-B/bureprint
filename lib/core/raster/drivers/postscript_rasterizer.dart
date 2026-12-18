import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../../domain/models/print_request.dart';
import '../../../domain/models/printer_device.dart';
import '../printer_rasterizer.dart';

/// PostScript Level 2 / 3 raster driver (`%!PS-Adobe-3.0`) for office printers
/// configured with PostScript, BR-Script, or KPDL interpreters.
class PostScriptRasterizer implements PrinterRasterizer {
  const PostScriptRasterizer();

  @override
  String get id => 'driver.postscript';

  @override
  String get displayName => 'PostScript Level 2/3 (PS / BR-Script / KPDL)';

  @override
  bool canHandle(PrinterDevice device) {
    final name = '${device.name} ${device.model ?? ''}'.toLowerCase();
    return name.contains('postscript') ||
        name.contains('br-script') ||
        name.contains('kpdl') ||
        name.contains(' ps3') ||
        name.contains('(ps)');
  }

  @override
  List<int> createJobHeader(PrintSettings settings, String jobName) {
    final safeTitle = jobName.replaceAll(RegExp(r'[\r\n]'), ' ');
    final copies = math.max(1, settings.copies);
    final ps = StringBuffer()
      ..write('\x1B%-12345X@PJL\n')
      ..write('@PJL ENTER LANGUAGE = POSTSCRIPT\n')
      ..write('%!PS-Adobe-3.0\n')
      ..write('%%Title: $safeTitle\n')
      ..write('%%Creator: BurePrint\n')
      ..write('%%Pages: (atend)\n')
      ..write('%%EndComments\n')
      ..write('<< /NumCopies $copies');

    if (settings.duplex) {
      final tumble = settings.duplexMode == DuplexMode.shortEdge;
      ps.write(' /Duplex true /Tumble $tumble');
    } else {
      ps.write(' /Duplex false');
    }
    ps.write(' >> setpagedevice\n');
    return utf8.encode(ps.toString());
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
    final pageNum = pageIndex + 1;
    // Scale 600 DPI pixels to 72 DPI PostScript points
    final ptsW = (widthPixels * 72.0 / 600.0).toStringAsFixed(2);
    final ptsH = (heightPixels * 72.0 / 600.0).toStringAsFixed(2);

    buffer.add(ascii.encode(
      '%%Page: $pageNum $pageNum\n'
      'gsave\n'
      '$ptsW $ptsH scale\n'
      '$widthPixels $heightPixels 1 '
      '[$widthPixels 0 0 -$heightPixels 0 $heightPixels] '
      '{ currentfile $linesize string readhexstring pop } image\n',
    ));

    // PostScript 1-bit monochrome image expects 0=black, 1=white (invert our 1=black bits)
    const hexChars = '0123456789ABCDEF';
    final hexRow = Uint8List(linesize * 2 + 1);
    hexRow[linesize * 2] = 0x0A; // '\n'

    for (int y = 0; y < heightPixels; y++) {
      final offset = y * linesize;
      for (int x = 0; x < linesize; x++) {
        final raw =
            (offset + x < pixelBytes.length) ? pixelBytes[offset + x] : 0;
        final inverted = (~raw) & 0xFF;
        hexRow[x * 2] = hexChars.codeUnitAt((inverted >> 4) & 0x0F);
        hexRow[x * 2 + 1] = hexChars.codeUnitAt(inverted & 0x0F);
      }
      buffer.add(hexRow);
    }

    buffer.add(ascii.encode('\ngrestore\nshowpage\n'));
    return buffer.toBytes();
  }

  @override
  List<int> createJobFooter(String jobName) {
    return utf8.encode('%%EOF\n\x1B%-12345X');
  }
}
