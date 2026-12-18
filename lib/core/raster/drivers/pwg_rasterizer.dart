import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../../domain/models/print_request.dart';
import '../../../domain/models/printer_device.dart';
import '../printer_rasterizer.dart';

/// Universal PWG Raster (IEEE-ISTO PWG 5102.4) driver for modern IPP-over-USB,
/// AirPrint, Mopria, and IPP Everywhere network/USB printers.
class PwgRasterizer implements PrinterRasterizer {
  const PwgRasterizer();

  @override
  String get id => 'driver.pwg_raster';

  @override
  String get displayName => 'Universal PWG Raster (IPP-over-USB / Mopria)';

  @override
  bool canHandle(PrinterDevice device) {
    // Modern IPP-over-USB printers advertise USB class 7, subclass 1, protocol 4
    if (device.isIppOverUsb) return true;

    final name = '${device.name} ${device.model ?? ''}'.toLowerCase();
    return name.contains('ipp') ||
        name.contains('mopria') ||
        name.contains('airprint') ||
        name.contains('everywhere');
  }

  @override
  List<int> createJobHeader(PrintSettings settings, String jobName) {
    // PWG Raster synchronization header: "RaS2"
    return const [0x52, 0x61, 0x53, 0x32];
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

    // 1. PWG Raster Page Header (exact 1796 bytes defined in PWG 5102.4 Table 1)
    final header = Uint8List(1796);
    final bd = ByteData.view(header.buffer);

    // 0..63: PwgRaster / MediaClass identifier
    _writeString(header, 0, 'PwgRaster', 64);
    // 64..127: MediaColor
    _writeString(header, 64, 'white', 64);
    // 128..191: MediaType
    _writeString(header, 128, 'stationery', 64);
    // 192..255: PrintContentOptimize
    _writeString(header, 192, 'auto', 64);

    final useDuplex = settings.duplex;

    // 272: Duplex (0 = one-sided, 1 = two-sided)
    bd.setUint32(272, useDuplex ? 1 : 0, Endian.big);

    // 276, 280: HWResolution[0], HWResolution[1] (600 DPI)
    const dpi = 600;
    bd.setUint32(276, dpi, Endian.big);
    bd.setUint32(280, dpi, Endian.big);

    // 340: NumCopies
    bd.setUint32(340, math.max(1, settings.copies), Endian.big);

    // 352, 356: PageSize[0..1] in points (72 points = 1 inch)
    final sizeXPoints = math.max(1, (widthPixels * 72 / dpi).round());
    final sizeYPoints = math.max(1, (heightPixels * 72 / dpi).round());
    bd.setUint32(352, sizeXPoints, Endian.big);
    bd.setUint32(356, sizeYPoints, Endian.big);

    // 368: Tumble (1 = short-edge duplex flip, 0 = long-edge/simplex)
    final tumble =
        (useDuplex && settings.duplexMode == DuplexMode.shortEdge) ? 1 : 0;
    bd.setUint32(368, tumble, Endian.big);

    // 372, 376: cupsWidth, cupsHeight (pixels)
    bd.setUint32(372, widthPixels, Endian.big);
    bd.setUint32(376, heightPixels, Endian.big);

    // 384: cupsBitsPerColor (1 for bi-level monochrome)
    bd.setUint32(384, 1, Endian.big);
    // 388: cupsBitsPerPixel (1)
    bd.setUint32(388, 1, Endian.big);
    // 392: cupsBytesPerLine
    bd.setUint32(392, linesize, Endian.big);
    // 396: cupsColorOrder (0 = Chunky)
    bd.setUint32(396, 0, Endian.big);
    // 400: cupsColorSpace (3 = Black / Device1 bi-level)
    bd.setUint32(400, 3, Endian.big);
    // 420: cupsNumColors (1)
    bd.setUint32(420, 1, Endian.big);

    // 452: TotalPageCount (cupsInteger[0])
    bd.setUint32(452, totalPages, Endian.big);
    // 456: CrossFeedTransform (cupsInteger[1] = 1)
    bd.setInt32(456, 1, Endian.big);
    // 460: FeedTransform (cupsInteger[2] = 1)
    bd.setInt32(460, 1, Endian.big);

    // 1668..1731: cupsRenderingIntent
    _writeString(header, 1668, 'auto', 64);
    // 1732..1795: cupsPageSizeName
    _writeString(header, 1732, settings.paperSize, 64);

    buffer.add(header);

    // 2. Scanline raster packets with PWG 5102.4 PackBits compression
    // Each row begins with a 1-byte vertical repeat count (0 = 1 line, N = N+1 lines),
    // followed by CUPS/PWG PackBits-encoded horizontal scanline bytes:
    //   0..127   => repeat next 1 byte (count + 1) times
    //   128..255 => copy next (256 - count) literal bytes
    int y = 0;
    while (y < heightPixels) {
      final lineOffset = y * linesize;
      if (lineOffset >= pixelBytes.length) break;

      final copyLen = math.min(linesize, pixelBytes.length - lineOffset);
      final line =
          Uint8List.sublistView(pixelBytes, lineOffset, lineOffset + copyLen);

      // Check how many subsequent scanlines match identically
      int repeatCount = 0;
      while (y + repeatCount + 1 < heightPixels && repeatCount < 255) {
        final nextOffset = (y + repeatCount + 1) * linesize;
        if (nextOffset + copyLen > pixelBytes.length) break;

        bool identical = true;
        for (int b = 0; b < copyLen; b++) {
          if (pixelBytes[nextOffset + b] != line[b]) {
            identical = false;
            break;
          }
        }
        if (!identical) break;
        repeatCount++;
      }

      buffer.addByte(repeatCount);
      _encodePwgPackBits(line, buffer);

      y += repeatCount + 1;
    }

    return buffer.toBytes();
  }

  /// PWG 5102.4 Section 4.4.1 PackBits compression (1-byte pixel blocks):
  /// - 0..127: repeat the following byte (N + 1) times
  /// - 128..255: copy the following (256 - N) literal bytes
  static void _encodePwgPackBits(Uint8List src, BytesBuilder out) {
    int i = 0;
    while (i < src.length) {
      int runLen = 1;
      while (i + runLen < src.length &&
          src[i + runLen] == src[i] &&
          runLen < 128) {
        runLen++;
      }

      if (runLen > 1) {
        out.addByte(runLen - 1);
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
        out.addByte((256 - litLen) & 0xFF);
        out.add(Uint8List.sublistView(src, i, i + litLen));
        i += litLen;
      }
    }
  }

  @override
  List<int> createJobFooter(String jobName) {
    return const [];
  }

  static void _writeString(
      Uint8List dest, int offset, String text, int maxLen) {
    final bytes = utf8.encode(text);
    final len = math.min(bytes.length, maxLen - 1);
    dest.setRange(offset, offset + len, bytes);
  }
}
