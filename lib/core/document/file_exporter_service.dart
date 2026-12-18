import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import '../../domain/models/imported_document.dart';
import '../../domain/models/print_request.dart';
import '../../platform/share/share_sheet_bridge.dart';
import 'document_pipeline_engine.dart';
import 'office_document_converter.dart';
import 'pure_dart_pdf_merger.dart';
import 'universal_pdf_renderer.dart';

/// Service to export / download documents (or transformed PDFs) to user device storage.
/// - Applies active [PrintSettings] (orientation, paper size, margins, scaling,
///   page selection, N-Up, B&W) when exporting from Print Preview so saved files
///   match the preview and printed output.
/// - Passes raw bytes on Android/iOS so SAF persists directly without triggering
///   Scoped Storage `PathAccessException`.
/// - Gracefully falls back to a verified writable Downloads directory when native
///   save dialogs are unavailable.
class FileExporterService {
  const FileExporterService();

  /// Exports the given document to a destination file chosen by user or standard Downloads.
  /// Returns the saved path/URI if successful, or null if cancelled by the user.
  Future<String?> exportDocument(
    ImportedDocument document, {
    PrintSettings? printSettings,
  }) async {
    final sourcePath = document.filePath;
    var actualPathToExport = sourcePath;
    File? tempTransformedFile;

    try {
      // If source document is an office or text file, ensure we export a printable PDF.
      if (OfficeDocumentConverter.isConvertibleOfficeDocument(
          sourcePath, document.mimeType)) {
        actualPathToExport = await OfficeDocumentConverter.instance
            .convertToPdfOrThrow(sourcePath);
      }

      final baseSourceFile = File(actualPathToExport);
      if (!await baseSourceFile.exists()) {
        throw FileSystemException(
            'Source document file does not exist', sourcePath);
      }

      Uint8List fileBytes;
      if (printSettings != null &&
          _requiresSettingsTransform(document, printSettings)) {
        fileBytes = await _buildTransformedPdfBytes(
          filePath: actualPathToExport,
          mimeType: document.mimeType,
          settings: printSettings,
        );
        // Write temp file so actualPathToExport reflects .pdf extension accurately.
        final tempPath =
            '${Directory.systemTemp.path}/bureprint_export_${DateTime.now().microsecondsSinceEpoch}.pdf';
        tempTransformedFile = File(tempPath);
        await tempTransformedFile.writeAsBytes(fileBytes, flush: true);
        actualPathToExport = tempPath;
      } else {
        fileBytes = await baseSourceFile.readAsBytes();
      }

      if (fileBytes.isEmpty) {
        throw FileSystemException(
            'Source document file is empty', actualPathToExport);
      }

      final sanitizedName =
          _resolveExportFilename(document.name, actualPathToExport);
      final ext = _extractExtension(sanitizedName);

      String? selectedPath;
      var pickerUnavailable = false;
      try {
        selectedPath = await FilePicker.platform.saveFile(
          dialogTitle: 'Save / Download Document',
          fileName: sanitizedName,
          type: ext != null ? FileType.custom : FileType.any,
          allowedExtensions: ext != null ? [ext] : null,
          bytes: fileBytes,
        );
      } catch (_) {
        pickerUnavailable = true;
        selectedPath = null;
      }

      // On Android/iOS, `FilePicker.platform.saveFile(bytes: ...)` writes directly
      // via ContentResolver.openOutputStream(uri) and returns null if cancelled.
      // Never probe or rewrite the returned display path on Android Scoped Storage.
      if (!kIsWeb &&
          (Platform.isAndroid || Platform.isIOS) &&
          !pickerUnavailable) {
        if (selectedPath == null || selectedPath.isEmpty) {
          return null;
        }
        if (Platform.isAndroid && !selectedPath.startsWith('content://')) {
          try {
            await AndroidShareSheetBridge().notifyMediaScanner(selectedPath);
          } catch (_) {}
        }
        return selectedPath;
      }

      // Desktop or fallback path when save dialog is unavailable.
      if (selectedPath == null || selectedPath.isEmpty) {
        if (!pickerUnavailable && !kIsWeb && Platform.isLinux) {
          return null;
        }
        selectedPath = await _resolveFallbackDownloadPath(sanitizedName);
      } else if (ext != null && !selectedPath.toLowerCase().endsWith('.$ext')) {
        selectedPath = '$selectedPath.$ext';
      }

      if (selectedPath == null) {
        return null;
      }

      final targetFile = File(selectedPath);
      if (targetFile.absolute.path != baseSourceFile.absolute.path) {
        final targetDir = targetFile.parent;
        if (!await targetDir.exists()) {
          await targetDir.create(recursive: true);
        }
        await targetFile.writeAsBytes(fileBytes, flush: true);
      }

      if (!kIsWeb && Platform.isAndroid) {
        try {
          await AndroidShareSheetBridge().notifyMediaScanner(selectedPath);
        } catch (_) {}
      }

      return selectedPath;
    } finally {
      if (tempTransformedFile != null) {
        try {
          if (await tempTransformedFile.exists()) {
            await tempTransformedFile.delete();
          }
        } catch (_) {}
      }
    }
  }

  static bool _requiresSettingsTransform(
    ImportedDocument document,
    PrintSettings settings,
  ) {
    final isImage = document.mimeType.startsWith('image/');
    if (isImage) return true;
    return settings.orientation != PrintOrientation.auto ||
        settings.pageSelectionMode != PageSelectionMode.all ||
        settings.pagesPerSheet != PagesPerSheet.one ||
        settings.scalingMode != ScalingMode.fitPrintableArea ||
        settings.marginMode != MarginMode.standard ||
        !settings.color ||
        settings.paperSize != 'iso_a4_210x297mm';
  }

  static Future<Uint8List> _buildTransformedPdfBytes({
    required String filePath,
    required String mimeType,
    required PrintSettings settings,
  }) async {
    final rawBytes = await File(filePath).readAsBytes();
    final isImage = mimeType.startsWith('image/');

    // Convert single image to 1-page PDF first so unified PDF transforms apply cleanly.
    final Uint8List basePdfBytes;
    if (isImage) {
      var imgDecoded = img.decodeImage(rawBytes);
      if (imgDecoded != null) {
        imgDecoded = img.bakeOrientation(imgDecoded);
        if (!settings.color) {
          imgDecoded = img.grayscale(imgDecoded);
        }
        final encoded = Uint8List.fromList(img.encodePng(imgDecoded));
        final pdf = PureDartPdfMerger.convertImageBytesToPdfBytes(encoded);
        if (pdf != null) {
          basePdfBytes = pdf;
        } else {
          return rawBytes;
        }
      } else {
        return rawBytes;
      }
    } else {
      basePdfBytes = rawBytes;
    }

    // If grayscale or N-Up export is needed, try rendering pages into crisp PDF sheets;
    // fall back to structural vector transform when rendering is unavailable.
    if (!isImage &&
        (!settings.color || settings.pagesPerSheet != PagesPerSheet.one)) {
      final rendered = await _tryRasterizedExportPdf(filePath, settings);
      if (rendered != null) return rendered;
    }

    return PureDartPdfMerger.transformPdfBytes(basePdfBytes, settings);
  }

  static Future<Uint8List?> _tryRasterizedExportPdf(
    String filePath,
    PrintSettings settings,
  ) async {
    try {
      final renderer = UniversalPdfRenderer.instance;
      final totalPages = await renderer.getPageCount(filePath);
      if (totalPages <= 0) return null;

      const pipeline = DocumentPipelineEngine();
      final filtered = pipeline.filterPagesByMode(
        mode: settings.pageSelectionMode,
        totalPages: totalPages,
        customRange: settings.customPageRange,
      );
      final pagesToPrint = filtered.isNotEmpty
          ? filtered
          : List.generate(totalPages, (i) => i + 1);

      final nUp = settings.pagesPerSheet.count;
      final totalSheets = (pagesToPrint.length + nUp - 1) ~/ nUp;
      const dpi = 180;
      const ptPerMm = 72.0 / 25.4;
      const pxPerMm = dpi / 25.4;
      final paperDims = PaperDimensions.fromPaperSize(settings.paperSize);
      final marginsMm = (settings.scalingMode == ScalingMode.fillPage &&
              settings.marginMode == MarginMode.standard)
          ? (top: 0.0, right: 0.0, bottom: 0.0, left: 0.0)
          : settings.resolvedMarginsMm;

      final outPages = <({
        Uint8List jpegBytes,
        int pixelWidth,
        int pixelHeight,
        double pageWidthPt,
        double pageHeightPt,
      })>[];

      for (var s = 0; s < totalSheets; s++) {
        final sheetPages = pagesToPrint.sublist(
          s * nUp,
          s * nUp + nUp > pagesToPrint.length
              ? pagesToPrint.length
              : s * nUp + nUp,
        );
        final firstDims = await renderer.getPageDimensions(
          filePath,
          pageNumber: sheetPages.first,
        );
        final isLandscape = switch (settings.orientation) {
          PrintOrientation.portrait => false,
          PrintOrientation.landscape => true,
          PrintOrientation.auto =>
            firstDims != null && firstDims.width > firstDims.height + 1.0,
        };

        final sheetMmW = isLandscape
            ? (paperDims.widthMm > paperDims.heightMm
                ? paperDims.widthMm
                : paperDims.heightMm)
            : (paperDims.widthMm < paperDims.heightMm
                ? paperDims.widthMm
                : paperDims.heightMm);
        final sheetMmH = isLandscape
            ? (paperDims.widthMm < paperDims.heightMm
                ? paperDims.widthMm
                : paperDims.heightMm)
            : (paperDims.widthMm > paperDims.heightMm
                ? paperDims.widthMm
                : paperDims.heightMm);

        final canvasW = (sheetMmW * pxPerMm).round().clamp(100, 3600);
        final canvasH = (sheetMmH * pxPerMm).round().clamp(100, 3600);
        final canvas =
            img.Image(width: canvasW, height: canvasH, numChannels: 3);
        img.fill(canvas, color: img.ColorRgb8(255, 255, 255));

        final padL = (marginsMm.left * pxPerMm).round();
        final padR = (marginsMm.right * pxPerMm).round();
        final padT = (marginsMm.top * pxPerMm).round();
        final padB = (marginsMm.bottom * pxPerMm).round();
        final contentW = (canvasW - padL - padR).clamp(32, canvasW);
        final contentH = (canvasH - padT - padB).clamp(32, canvasH);

        final slots =
            _nUpSlots(padL, padT, contentW, contentH, settings.pagesPerSheet);
        for (var idx = 0;
            idx < sheetPages.length && idx < slots.length;
            idx++) {
          final pngBytes = await renderer.renderPageImage(
            filePath: filePath,
            pageNumber: sheetPages[idx],
            dpi: dpi,
          );
          if (pngBytes == null) return null;
          var pageImg = img.decodeImage(pngBytes);
          if (pageImg == null) continue;
          if (!settings.color) {
            pageImg = img.grayscale(pageImg);
          }

          final slot = slots[idx];
          final scaleW = slot.w / pageImg.width;
          final scaleH = slot.h / pageImg.height;
          final double scale = switch (settings.scalingMode) {
            ScalingMode.fitPrintableArea => scaleW < scaleH ? scaleW : scaleH,
            ScalingMode.fillPage => scaleW > scaleH ? scaleW : scaleH,
            ScalingMode.originalSize => 1.0,
            ScalingMode.fitWidth => scaleW,
            ScalingMode.fitHeight => scaleH,
          };
          final dw = (pageImg.width * scale).round().clamp(1, slot.w * 2);
          final dh = (pageImg.height * scale).round().clamp(1, slot.h * 2);
          final resized = img.copyResize(pageImg, width: dw, height: dh);
          final dx = slot.x + (slot.w - dw) ~/ 2;
          final dy = slot.y + (slot.h - dh) ~/ 2;
          img.compositeImage(
            canvas,
            resized,
            dstX: dx,
            dstY: dy,
          );
        }

        final jpg = Uint8List.fromList(img.encodeJpg(canvas, quality: 92));
        outPages.add((
          jpegBytes: jpg,
          pixelWidth: canvasW,
          pixelHeight: canvasH,
          pageWidthPt: sheetMmW * ptPerMm,
          pageHeightPt: sheetMmH * ptPerMm,
        ));
      }

      if (outPages.isEmpty) return null;
      return PureDartPdfMerger.buildPdfFromJpegPages(outPages);
    } catch (_) {
      return null;
    }
  }

  static List<({int x, int y, int w, int h})> _nUpSlots(
    int x0,
    int y0,
    int w,
    int h,
    PagesPerSheet perSheet,
  ) {
    return switch (perSheet) {
      PagesPerSheet.one => [(x: x0, y: y0, w: w, h: h)],
      PagesPerSheet.two => w >= h
          ? [
              (x: x0, y: y0, w: w ~/ 2, h: h),
              (x: x0 + w ~/ 2, y: y0, w: w ~/ 2, h: h),
            ]
          : [
              (x: x0, y: y0, w: w, h: h ~/ 2),
              (x: x0, y: y0 + h ~/ 2, w: w, h: h ~/ 2),
            ],
      PagesPerSheet.four => [
          (x: x0, y: y0, w: w ~/ 2, h: h ~/ 2),
          (x: x0 + w ~/ 2, y: y0, w: w ~/ 2, h: h ~/ 2),
          (x: x0, y: y0 + h ~/ 2, w: w ~/ 2, h: h ~/ 2),
          (x: x0 + w ~/ 2, y: y0 + h ~/ 2, w: w ~/ 2, h: h ~/ 2),
        ],
    };
  }

  String _resolveExportFilename(String originalName, String actualPath) {
    // Strip path separators or illegal filename characters that cause saveFile/OS errors.
    var safe = originalName.replaceAll(RegExp(r'[\\/:*?"<>|]+'), '_').trim();
    if (safe.isEmpty) {
      safe = 'BurePrint_Document';
    }
    if (actualPath.toLowerCase().endsWith('.pdf') &&
        !safe.toLowerCase().endsWith('.pdf')) {
      final base = safe.replaceAll(RegExp(r'\.[a-zA-Z0-9]+$'), '');
      return '$base.pdf';
    }
    return safe;
  }

  String? _extractExtension(String filename) {
    final dot = filename.lastIndexOf('.');
    if (dot <= 0 || dot >= filename.length - 1) return null;
    return filename.substring(dot + 1).toLowerCase();
  }

  /// Resolves the fallback download destination by verifying actual write access.
  Future<String?> _resolveFallbackDownloadPath(String filename) async {
    if (!kIsWeb && Platform.isAndroid) {
      final androidCandidates = [
        '/storage/emulated/0/Download/BurePrint',
        '/storage/emulated/0/Documents/BurePrint',
        '/sdcard/Download/BurePrint',
        '/storage/emulated/0/BurePrint',
      ];

      for (final candidate in androidCandidates) {
        if (await _isDirectoryWritable(candidate)) {
          return '$candidate/$filename';
        }
      }
    }

    final home =
        Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
    if (home != null && home.isNotEmpty) {
      for (final dirPath in [
        '$home/Downloads/BurePrint',
        '$home/Downloads',
        '$home/Documents',
      ]) {
        if (await _isDirectoryWritable(dirPath)) {
          return '$dirPath/$filename';
        }
      }
    }

    // Final fallback (e.g. headless unit test runner)
    return '${Directory.systemTemp.path}/$filename';
  }

  Future<bool> _isDirectoryWritable(String dirPath) async {
    try {
      final dir = Directory(dirPath);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final probe = File(
        '$dirPath/.bureprint_write_probe_${DateTime.now().microsecondsSinceEpoch}',
      );
      await probe.writeAsBytes(const [], flush: true);
      await probe.delete();
      return true;
    } catch (_) {
      return false;
    }
  }
}
