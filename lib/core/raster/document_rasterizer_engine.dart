import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:image/image.dart' as img;

import '../document/universal_pdf_renderer.dart';
import '../../domain/models/print_request.dart';
import '../../domain/models/printer_device.dart';
import 'drivers/brother_pjl_rasterizer.dart';
import 'drivers/epson_escpr_rasterizer.dart';
import 'drivers/hp_xqx_rasterizer.dart';
import 'drivers/postscript_rasterizer.dart';
import 'drivers/pwg_rasterizer.dart';
import 'drivers/samsung_spl_rasterizer.dart';
import 'drivers/standard_rasterizers.dart';
import 'drivers/tspl_rasterizer.dart';
import 'drivers/zpl_rasterizer.dart';
import 'printer_driver_registry.dart';
import 'printer_rasterizer.dart';

/// Service that coordinates rendering document pages into raw bitmaps
/// and encoding them into the target printer's native command language.
class DocumentRasterizerEngine {
  const DocumentRasterizerEngine();

  // Standard 8x8 Bayer dithering matrix normalized to 0..255
  static final Uint8List _bayer8x8 = Uint8List.fromList([
    0,
    128,
    32,
    160,
    8,
    136,
    40,
    168,
    192,
    64,
    224,
    96,
    200,
    72,
    232,
    104,
    48,
    176,
    16,
    144,
    56,
    184,
    24,
    152,
    240,
    112,
    208,
    80,
    248,
    120,
    216,
    88,
    12,
    140,
    44,
    172,
    4,
    132,
    36,
    164,
    204,
    76,
    236,
    108,
    196,
    68,
    228,
    100,
    60,
    188,
    28,
    156,
    52,
    180,
    20,
    148,
    252,
    124,
    220,
    92,
    244,
    116,
    212,
    84,
  ]);

  /// Converts a document file ([filePath]) according to [settings] and [device]
  /// into the target printer's native byte payload.
  Future<List<int>> rasterizeDocument({
    required String filePath,
    required String mimeType,
    required PrintSettings settings,
    required PrinterDevice device,
    required String jobName,
    void Function(int currentSheet, int totalSheets)? onProgress,
  }) async {
    final driver = PrinterDriverRegistry.resolveDriver(device) ??
        const StandardPclRasterizer();
    final output = BytesBuilder();

    // 1. Determine pages to print
    final isImage = mimeType.startsWith('image/');
    final renderer = UniversalPdfRenderer.instance;
    final totalDocPages = isImage ? 1 : await renderer.getPageCount(filePath);

    final pagesToPrint = resolvePageList(settings, totalDocPages);

    final isLaserPrinter = driver is HpLaserJetP1000Rasterizer ||
        driver is BrotherPjlRasterizer ||
        driver is SamsungSplRasterizer ||
        driver is PwgRasterizer ||
        driver is PostScriptRasterizer;

    final int targetDpi;
    if (driver is EpsonEscprRasterizer) {
      targetDpi = settings.quality == PrintQuality.high ? 720 : 360;
    } else if (driver is EscPosRasterizer ||
        driver is TsplRasterizer ||
        driver is ZplRasterizer) {
      targetDpi = 203; // Standard thermal DPI
    } else if (isLaserPrinter) {
      targetDpi = 600;
    } else if (driver is StandardPclRasterizer) {
      targetDpi = settings.quality == PrintQuality.high ? 600 : 300;
    } else {
      targetDpi = switch (settings.quality) {
        PrintQuality.draft => 150,
        PrintQuality.normal => 300,
        PrintQuality.high => 600,
      };
    }

    // Paper canvas geometry scaled accurately to target DPI
    final geom = getPaperGeometry(settings.paperSize, dpi: targetDpi);

    // Inspect per-page dimensions so mixed portrait/landscape PDFs honor PrintOrientation.auto
    final Map<int, ({double width, double height})> pageDimsMap =
        isImage ? const {} : await renderer.getAllPageDimensions(filePath);

    // 2. Partition pages into sheets based on PagesPerSheet (N-Up)
    final int nUp = settings.pagesPerSheet.count;
    final int totalSheets = (pagesToPrint.length + nUp - 1) ~/ nUp;
    final effectiveSettings = (settings.duplex && totalSheets <= 1)
        ? settings.copyWith(duplex: false, duplexMode: DuplexMode.oneSided)
        : settings;

    // 3. Session / Job Header (emitted once sheet count & duplex mode are resolved)
    output.add(driver.createJobHeader(effectiveSettings, jobName));

    Uint8List? cachedImageBytes;
    bool? imageIsLandscape;
    if (isImage) {
      cachedImageBytes = await File(filePath).readAsBytes();
      final decoder = img.findDecoderForNamedImage(filePath) ??
          img.findDecoderForData(cachedImageBytes);
      final info = decoder?.startDecode(cachedImageBytes);
      if (info != null && info.width > 0 && info.height > 0) {
        imageIsLandscape = info.width > info.height;
      }
    }

    for (int s = 0; s < totalSheets; s++) {
      onProgress?.call(s + 1, totalSheets);

      final sheetPages = pagesToPrint.sublist(
        s * nUp,
        math.min((s + 1) * nUp, pagesToPrint.length),
      );

      final bool isSheetLandscape = switch (effectiveSettings.orientation) {
        PrintOrientation.portrait => false,
        PrintOrientation.landscape => true,
        PrintOrientation.auto => () {
            if (isImage) {
              return imageIsLandscape ?? effectiveSettings.landscape;
            }
            final dims = pageDimsMap[sheetPages.first];
            if (dims != null) return dims.width > dims.height + 1.0;
            return effectiveSettings.landscape;
          }(),
      };

      final sheetSettings = effectiveSettings.copyWith(
        landscape: isSheetLandscape,
        orientation: isSheetLandscape
            ? PrintOrientation.landscape
            : PrintOrientation.portrait,
      );

      final int logicalW =
          isSheetLandscape ? geom.printableHeight : geom.printableWidth;
      final int logicalH =
          isSheetLandscape ? geom.printableWidth : geom.printableHeight;
      final int pdfMaxW = nUp > 1 ? math.max(logicalW, logicalH) : logicalW;
      final int pdfMaxH = nUp > 1 ? math.max(logicalW, logicalH) : logicalH;

      final rawPageImages = <Uint8List>[];
      if (isImage) {
        rawPageImages.add(cachedImageBytes!);
      } else {
        for (final pageNum in sheetPages) {
          final pngBytes = await renderer.renderPageImage(
            filePath: filePath,
            pageNumber: pageNum,
            dpi: targetDpi,
            maxWidthPx: pdfMaxW,
            maxHeightPx: pdfMaxH,
            forPrint: true,
          );
          if (pngBytes == null) {
            throw StateError('Failed to rasterize document page $pageNum');
          }
          rawPageImages.add(pngBytes);
        }
      }

      // Perform heavy decode, resize, Bayer dithering, rotation & compression off UI thread
      final pageIndex = s;
      final pageBytes = await Isolate.run(
        () => _processAndEncodeSheet(
          rawPageImages: rawPageImages,
          settings: sheetSettings,
          physicalW: geom.printableWidth,
          physicalH: geom.printableHeight,
          dpi: targetDpi,
          driver: driver,
          pageIndex: pageIndex,
          totalPages: totalSheets,
        ),
      );

      output.add(pageBytes);
    }

    // 4. Session / Job Footer
    output.add(driver.createJobFooter(jobName));

    return output.toBytes();
  }

  /// Runs completely off the main UI isolate to prevent UI freezes / ANRs and
  /// packs pixels directly into the 1-bit monochrome sheet buffer to keep memory minimal.
  static List<int> _processAndEncodeSheet({
    required List<Uint8List> rawPageImages,
    required PrintSettings settings,
    required int physicalW,
    required int physicalH,
    required int dpi,
    required PrinterRasterizer driver,
    required int pageIndex,
    required int totalPages,
  }) {
    final int logicalW = settings.landscape ? physicalH : physicalW;
    final int logicalH = settings.landscape ? physicalW : physicalH;
    final int linesize = (physicalW + 7) >> 3;
    final Uint8List packed = Uint8List(linesize * physicalH);

    // Apply user margins inset (keep at least a 64x64 content area cleanly)
    final marginsMm = (settings.scalingMode == ScalingMode.fillPage &&
            settings.marginMode == MarginMode.standard)
        ? (top: 0.0, right: 0.0, bottom: 0.0, left: 0.0)
        : settings.resolvedMarginsMm;
    final pxPerMm = dpi / 25.4;
    final maxHorizPad = math.max(0, (logicalW - 64) ~/ 2);
    final maxVertPad = math.max(0, (logicalH - 64) ~/ 2);
    final int padLeft =
        (marginsMm.left * pxPerMm).round().clamp(0, maxHorizPad);
    final int padRight =
        (marginsMm.right * pxPerMm).round().clamp(0, maxHorizPad);
    final int padTop = (marginsMm.top * pxPerMm).round().clamp(0, maxVertPad);
    final int padBottom =
        (marginsMm.bottom * pxPerMm).round().clamp(0, maxVertPad);

    final int contentW = math.max(64, logicalW - padLeft - padRight);
    final int contentH = math.max(64, logicalH - padTop - padBottom);

    final slots = _partitionSlots(contentW, contentH, settings.pagesPerSheet)
        .map(
          (slot) => (
            x: slot.x + padLeft,
            y: slot.y + padTop,
            w: slot.w,
            h: slot.h,
          ),
        )
        .toList();

    for (int i = 0; i < rawPageImages.length && i < slots.length; i++) {
      final slot = slots[i];
      var pageImg = img.decodeImage(rawPageImages[i]);
      if (pageImg == null) {
        throw StateError('Failed to decode rendered page image');
      }
      pageImg = img.bakeOrientation(pageImg);

      // Keep sub-pages aligned to the user's chosen sheet orientation (1:1 with preview)
      // rather than silently rotating portrait sub-pages inside 4-Up landscape slots.
      final int preTargetW = slot.w;
      final int preTargetH = slot.h;

      final double scale = switch (settings.scalingMode) {
        ScalingMode.fitPrintableArea =>
          math.min(preTargetW / pageImg.width, preTargetH / pageImg.height),
        ScalingMode.fillPage =>
          math.max(preTargetW / pageImg.width, preTargetH / pageImg.height),
        ScalingMode.originalSize => 1.0,
        ScalingMode.fitWidth => preTargetW / pageImg.width,
        ScalingMode.fitHeight => preTargetH / pageImg.height,
      };

      int drawW = math.max(1, (pageImg.width * scale).round());
      int drawH = math.max(1, (pageImg.height * scale).round());

      // Guard against extreme aspect ratios (e.g., fillPage on a tall/panoramic banner)
      // by cropping the source image to the visible window before resizing.
      if (drawW > preTargetW * 2 || drawH > preTargetH * 2) {
        final cropW = math.min(
          pageImg.width,
          math.max(1, (preTargetW / scale).round()),
        );
        final cropH = math.min(
          pageImg.height,
          math.max(1, (preTargetH / scale).round()),
        );
        final cropX = ((pageImg.width - cropW) ~/ 2).clamp(0, pageImg.width);
        final cropY = ((pageImg.height - cropH) ~/ 2).clamp(0, pageImg.height);
        pageImg = img.copyCrop(
          pageImg,
          x: cropX,
          y: cropY,
          width: cropW,
          height: cropH,
        );
        drawW = math.max(1, (pageImg.width * scale).round());
        drawH = math.max(1, (pageImg.height * scale).round());
      }

      if (drawW != pageImg.width || drawH != pageImg.height) {
        pageImg = img.copyResize(pageImg, width: drawW, height: drawH);
      }

      final int drawX = slot.x + (slot.w - drawW) ~/ 2;
      final int drawY = slot.y + (slot.h - drawH) ~/ 2;
      final int slotRight = slot.x + slot.w;
      final int slotBottom = slot.y + slot.h;
      final bool isLandscape = settings.landscape;

      // Write binarized bits directly into the 1-bit physical buffer, performing
      // landscape 90-degree clockwise rotation inline with zero extra image buffer.
      for (final pixel in pageImg) {
        if (pixel.a < 32) continue;
        final num lum = pixel.luminance;
        if (lum >= 252) continue;

        final int lx = drawX + pixel.x;
        final int ly = drawY + pixel.y;
        if (lx < slot.x || lx >= slotRight || ly < slot.y || ly >= slotBottom) {
          continue;
        }

        final int px = isLandscape ? (physicalW - 1 - ly) : lx;
        final int py = isLandscape ? lx : ly;
        if (px < 0 || px >= physicalW || py < 0 || py >= physicalH) {
          continue;
        }

        final int threshold =
            lum < 160 ? 255 : _bayer8x8[((py & 7) << 3) | (px & 7)];
        if (lum < threshold) {
          packed[py * linesize + (px >> 3)] |= (1 << (7 - (px & 7)));
        }
      }
    }

    return driver.encodePage(
      pixelBytes: packed,
      widthPixels: physicalW,
      heightPixels: physicalH,
      linesize: linesize,
      settings: settings,
      pageIndex: pageIndex,
      totalPages: totalPages,
    );
  }

  /// Resolves the printable area in pixels for standard paper sizes at [dpi].
  static ({int printableWidth, int printableHeight}) getPaperGeometry(
    String paperSize, {
    int dpi = 600,
  }) {
    final lower = paperSize.toLowerCase();

    // Thermal POS rolls (standard 203 DPI head widths: 58mm = 384 dots, 80mm = 576 dots)
    if (lower.contains('58mm') || lower.contains('pos58')) {
      final w = ((384 * dpi) / 203.0).round() & ~7;
      final h = ((812 * dpi) / 203.0).round();
      return (printableWidth: math.max(8, w), printableHeight: math.max(8, h));
    }
    if (lower.contains('80mm') || lower.contains('pos80')) {
      final w = ((576 * dpi) / 203.0).round() & ~7;
      final h = ((1218 * dpi) / 203.0).round();
      return (printableWidth: math.max(8, w), printableHeight: math.max(8, h));
    }

    // Base geometries at 600 DPI
    final ({int w, int h}) base600;
    if (lower.contains('letter')) {
      base600 = (w: 4924, h: 6432);
    } else if (lower.contains('legal')) {
      base600 = (w: 4924, h: 8208);
    } else if (lower.contains('executive')) {
      base600 = (w: 4158, h: 6108);
    } else if (lower.contains('a5')) {
      base600 = (w: 3304, h: 4768);
    } else if (lower.contains('b5')) {
      base600 = (w: 4107, h: 5878);
    } else if (lower.contains('a3')) {
      base600 = (w: 6848, h: 9792);
    } else if (lower.contains('4x6')) {
      base600 = (w: 2320, h: 3520);
    } else if (lower.contains('5x7')) {
      base600 = (w: 2920, h: 4120);
    } else {
      // Default ISO A4 (210 x 297 mm, 600 DPI with 3.3mm unprintable margins)
      base600 = (w: 4784, h: 6848);
    }

    if (dpi == 600) {
      return (printableWidth: base600.w, printableHeight: base600.h);
    }
    final scaledW = ((base600.w * dpi) / 600.0).round() & ~7;
    final scaledH = ((base600.h * dpi) / 600.0).round();
    return (
      printableWidth: math.max(8, scaledW),
      printableHeight: math.max(8, scaledH),
    );
  }

  static List<int> resolvePageList(PrintSettings settings, int totalPages) {
    switch (settings.pageSelectionMode) {
      case PageSelectionMode.all:
        return List.generate(totalPages, (i) => i + 1);
      case PageSelectionMode.oddOnly:
        return [for (int i = 1; i <= totalPages; i += 2) i];
      case PageSelectionMode.evenOnly:
        return [for (int i = 2; i <= totalPages; i += 2) i];
      case PageSelectionMode.custom:
        final parsed = <int>[];
        final parts = settings.customPageRange.split(',');
        for (final p in parts) {
          final trimmed = p.trim();
          if (trimmed.contains('-')) {
            final range = trimmed.split('-');
            final start = int.tryParse(range[0].trim());
            final end = int.tryParse(range[1].trim());
            if (start != null && end != null && start <= end) {
              for (int r = start; r <= end; r++) {
                if (r >= 1 && r <= totalPages && !parsed.contains(r)) {
                  parsed.add(r);
                }
              }
            }
          } else {
            final single = int.tryParse(trimmed);
            if (single != null &&
                single >= 1 &&
                single <= totalPages &&
                !parsed.contains(single)) {
              parsed.add(single);
            }
          }
        }
        return parsed.isNotEmpty
            ? parsed
            : List.generate(totalPages, (i) => i + 1);
    }
  }

  static List<({int x, int y, int w, int h})> _partitionSlots(
    int sheetW,
    int sheetH,
    PagesPerSheet pagesPerSheet,
  ) {
    switch (pagesPerSheet) {
      case PagesPerSheet.one:
        return [(x: 0, y: 0, w: sheetW, h: sheetH)];
      case PagesPerSheet.two:
        if (sheetW >= sheetH) {
          // Landscape sheet: two vertical columns side by side
          final halfW = sheetW ~/ 2;
          return [
            (x: 0, y: 0, w: halfW, h: sheetH),
            (x: halfW, y: 0, w: halfW, h: sheetH),
          ];
        } else {
          // Portrait sheet: two horizontal rows stacked
          final halfH = sheetH ~/ 2;
          return [
            (x: 0, y: 0, w: sheetW, h: halfH),
            (x: 0, y: halfH, w: sheetW, h: halfH),
          ];
        }
      case PagesPerSheet.four:
        final halfW = sheetW ~/ 2;
        final halfH = sheetH ~/ 2;
        return [
          (x: 0, y: 0, w: halfW, h: halfH),
          (x: halfW, y: 0, w: halfW, h: halfH),
          (x: 0, y: halfH, w: halfW, h: halfH),
          (x: halfW, y: halfH, w: halfW, h: halfH),
        ];
    }
  }
}
