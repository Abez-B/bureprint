import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:pdfx/pdfx.dart';

import 'office_document_converter.dart';
import 'pure_dart_pdf_merger.dart';

/// Cross-platform PDF page rendering service.
/// Automatically uses native platform renderers (Android/macOS/iOS/Windows/Web via pdfx)
/// and seamlessly falls back to local tools (`pdftoppm` / `pdfinfo`) on Linux Desktop.
class UniversalPdfRenderer {
  UniversalPdfRenderer._();

  static final UniversalPdfRenderer instance = UniversalPdfRenderer._();
  static int _renderSeq = 0;

  Future<String> _resolveReadablePdfPath(String filePath) async {
    if (OfficeDocumentConverter.isConvertibleOfficeDocument(filePath)) {
      return OfficeDocumentConverter.instance.convertToPdfOrThrow(filePath);
    }
    return filePath;
  }

  /// Gets the total number of pages in the PDF/DOCX file.
  Future<int> getPageCount(String filePath) async {
    final resolvedPath = await _resolveReadablePdfPath(filePath);

    final file = File(resolvedPath);
    if (!await file.exists()) {
      throw FileSystemException('Document file not found', resolvedPath);
    }

    if (!kIsWeb && Platform.isLinux) {
      return _getLinuxPageCount(resolvedPath);
    }

    // Android, macOS, iOS, Windows, Web
    PdfDocument? doc;
    try {
      doc = await PdfDocument.openFile(resolvedPath);
      return doc.pagesCount;
    } finally {
      await doc?.close();
    }
  }

  /// Returns the dimensions (in points) of a PDF page.
  Future<({double width, double height})?> getPageDimensions(
    String filePath, {
    int pageNumber = 1,
  }) async {
    final String resolvedPath;
    try {
      resolvedPath = await _resolveReadablePdfPath(filePath);
    } catch (_) {
      return null;
    }

    final file = File(resolvedPath);
    if (!await file.exists()) return null;

    if (!kIsWeb && Platform.isLinux) {
      return _getLinuxPageDimensions(resolvedPath, pageNumber: pageNumber);
    }

    PdfDocument? doc;
    PdfPage? page;
    try {
      doc = await PdfDocument.openFile(resolvedPath);
      page = await doc.getPage(pageNumber);
      final dims = (width: page.width, height: page.height);
      return dims;
    } catch (_) {
      return null;
    } finally {
      try {
        await page?.close();
      } catch (_) {}
      try {
        await doc?.close();
      } catch (_) {}
    }
  }

  /// Returns visual `(width, height)` dimensions (in points) for every 1-based page
  /// in a PDF or convertible office document.
  Future<Map<int, ({double width, double height})>> getAllPageDimensions(
    String filePath,
  ) async {
    final resolvedPath = await _resolveReadablePdfPath(filePath);

    final file = File(resolvedPath);
    if (!await file.exists()) return const {};

    // Fast cross-platform path via Pure-Dart PDF parser (accurate with /Rotate).
    final parsedList =
        await PureDartPdfMerger.inspectPageGeometriesFromFile(resolvedPath);
    if (parsedList.isNotEmpty) {
      return {
        for (var i = 0; i < parsedList.length; i++) i + 1: parsedList[i],
      };
    }

    // Native / CLI fallback
    final count = await getPageCount(resolvedPath);
    final result = <int, ({double width, double height})>{};
    for (var p = 1; p <= count; p++) {
      final dims = await getPageDimensions(resolvedPath, pageNumber: p);
      if (dims != null) {
        result[p] = dims;
      }
    }
    return result;
  }

  /// Renders a specific page (1-based index) as PNG image bytes.
  ///
  /// [maxWidthPx] and [maxHeightPx] cap the rendered bitmap dimensions so large
  /// scanned PDFs cannot cause an OutOfMemoryError on Android PdfRenderer.
  Future<Uint8List?> renderPageImage({
    required String filePath,
    required int pageNumber,
    int dpi = 150,
    int maxWidthPx = 5200,
    int maxHeightPx = 7200,
    bool forPrint = false,
  }) async {
    final resolvedPath = await _resolveReadablePdfPath(filePath);

    final file = File(resolvedPath);
    if (!await file.exists()) {
      throw FileSystemException('Document file not found', resolvedPath);
    }

    if (!kIsWeb && Platform.isLinux) {
      return _renderLinuxPage(resolvedPath, pageNumber, dpi);
    }

    // Android, macOS, iOS, Windows, Web
    PdfDocument? doc;
    PdfPage? page;
    try {
      doc = await PdfDocument.openFile(resolvedPath);
      page = await doc.getPage(pageNumber);

      // Render at target DPI (page dimensions from PDF are in points: 1/72 inch)
      var scale = dpi / 72.0;
      var targetWidth = page.width * scale;
      var targetHeight = page.height * scale;

      // Guard against oversized PDF pages causing native Bitmap OOM crashes
      if (targetWidth > maxWidthPx || targetHeight > maxHeightPx) {
        final ratioW = maxWidthPx / targetWidth;
        final ratioH = maxHeightPx / targetHeight;
        final clampRatio = ratioW < ratioH ? ratioW : ratioH;
        targetWidth *= clampRatio;
        targetHeight *= clampRatio;
      }

      final safeW = targetWidth < 1.0 ? 1.0 : targetWidth.roundToDouble();
      final safeH = targetHeight < 1.0 ? 1.0 : targetHeight.roundToDouble();

      final pageImage = await page.render(
        width: safeW,
        height: safeH,
        format: PdfPageImageFormat.png,
        backgroundColor: '#FFFFFF', // Clean white background for PDF page
        forPrint: forPrint,
      );
      return pageImage?.bytes;
    } finally {
      try {
        await page?.close();
      } catch (_) {}
      try {
        await doc?.close();
      } catch (_) {}
    }
  }

  Future<int> _getLinuxPageCount(String filePath) async {
    try {
      final bytes = await File(filePath).readAsBytes();
      final count = PureDartPdfMerger.countPages(bytes);
      if (count > 0) return count;
    } catch (_) {}
    try {
      final result = await Process.run('pdfinfo', [filePath]);
      if (result.exitCode == 0) {
        final lines = (result.stdout as String).split('\n');
        for (final line in lines) {
          if (line.startsWith('Pages:')) {
            final countStr = line.replaceFirst('Pages:', '').trim();
            final count = int.tryParse(countStr);
            if (count != null && count > 0) return count;
          }
        }
      }
    } catch (_) {}
    return 1;
  }

  Future<Uint8List?> _renderLinuxPage(
      String filePath, int pageNumber, int dpi) async {
    final tempDir = Directory.systemTemp;
    final prefix =
        '${tempDir.path}/bureprint_preview_${DateTime.now().microsecondsSinceEpoch}_p${pageNumber}_${++_renderSeq}';

    try {
      final result = await Process.run('pdftoppm', [
        '-png',
        '-r',
        '$dpi',
        '-f',
        '$pageNumber',
        '-l',
        '$pageNumber',
        filePath,
        prefix,
      ]);

      if (result.exitCode == 0) {
        // Output file naming: pdftoppm appends -<pageNumber>.png (or -01.png etc.)
        final dir = Directory(tempDir.path);
        final generatedFiles = dir
            .listSync()
            .whereType<File>()
            .where((f) => f.path.startsWith(prefix) && f.path.endsWith('.png'))
            .toList();

        if (generatedFiles.isNotEmpty) {
          final targetFile = generatedFiles.first;
          final bytes = await targetFile.readAsBytes();
          // Clean up generated preview file immediately
          try {
            await targetFile.delete();
          } catch (_) {}
          return bytes;
        }
      }
    } catch (e) {
      debugPrint('Linux PDF render fallback error: $e');
    }
    return null;
  }

  Future<({double width, double height})?> _getLinuxPageDimensions(
    String filePath, {
    int pageNumber = 1,
  }) async {
    try {
      final result = await Process.run(
        'pdfinfo',
        ['-f', '$pageNumber', '-l', '$pageNumber', filePath],
      );
      if (result.exitCode == 0) {
        final lines = (result.stdout as String).split('\n');
        for (final line in lines) {
          if (line.startsWith('Page size:')) {
            final parts = line.replaceFirst('Page size:', '').trim().split('x');
            if (parts.length >= 2) {
              final w = double.tryParse(parts[0].trim().split(' ').first);
              final h = double.tryParse(parts[1].trim().split(' ').first);
              if (w != null && h != null) return (width: w, height: h);
            }
          }
        }
      }
    } catch (_) {}
    return null;
  }
}
