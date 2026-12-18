import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import '../../domain/models/imported_document.dart';
import 'office_document_converter.dart';
import 'pure_dart_pdf_merger.dart';
import 'universal_pdf_renderer.dart';

abstract interface class PdfMergeService {
  Future<ImportedDocument> mergeDocuments(
    List<ImportedDocument> documents, {
    String? outputDirectoryPath,
  });
}

/// Robust local-first multi-format document concatenator.
/// Capable of merging heterogeneous documents (PDFs, Images, Word DOCX/DOC,
/// OpenDocument ODT, RTF, and TXT files) into a single cohesive PDF.
///
/// Converts non-PDF inputs to intermediate PDFs in pure Dart and merges all
/// pages structurally with a unified page tree (falling back to CLI/raster
/// merge only if an exotic PDF cannot be parsed structurally).
class LocalPdfMergeService implements PdfMergeService {
  const LocalPdfMergeService();

  static int _mergeCounter = 0;

  @override
  Future<ImportedDocument> mergeDocuments(
    List<ImportedDocument> documents, {
    String? outputDirectoryPath,
  }) async {
    if (documents.isEmpty) {
      throw ArgumentError('Cannot merge an empty document list');
    }

    if (documents.length == 1) {
      return documents.first;
    }

    final targetDir = await _resolveWritableOutputDir(outputDirectoryPath);
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final seq = ++_mergeCounter;
    final mergedFilePath = '${targetDir.path}/merged_${timestamp}_$seq.pdf';

    final normalizedPdfPaths = <String>[];
    final temporaryIntermediates = <String>[];

    try {
      // Step 1: Normalize all documents to valid single/multi-page PDF files.
      for (var i = 0; i < documents.length; i++) {
        final doc = documents[i];
        final file = File(doc.filePath);
        if (!await file.exists()) {
          throw FileSystemException('Selected file not found', doc.filePath);
        }

        if (doc.mimeType == 'application/pdf' ||
            doc.filePath.toLowerCase().endsWith('.pdf')) {
          normalizedPdfPaths.add(doc.filePath);
        } else if (doc.mimeType.startsWith('image/') ||
            _isImageFile(doc.filePath)) {
          final intermediatePdf =
              '${targetDir.path}/img_${timestamp}_${seq}_$i.pdf';
          final ok = await _convertImageToPdf(doc.filePath, intermediatePdf);
          if (!ok) {
            throw FormatException(
              'Unable to convert image "${doc.name}" into PDF for merging.',
            );
          }
          normalizedPdfPaths.add(intermediatePdf);
          temporaryIntermediates.add(intermediatePdf);
        } else if (OfficeDocumentConverter.isConvertibleOfficeDocument(
            doc.filePath, doc.mimeType)) {
          final intermediatePdf = await OfficeDocumentConverter.instance
              .convertToPdfOrThrow(doc.filePath);
          if (!await File(intermediatePdf).exists()) {
            throw UnsupportedError(
              'Cannot convert "${doc.name}" to PDF on this platform before merging.',
            );
          }
          normalizedPdfPaths.add(intermediatePdf);
        } else {
          throw UnsupportedError(
            'Unsupported file format for merging: ${doc.name}',
          );
        }
      }

      if (normalizedPdfPaths.isEmpty) {
        throw const FileSystemException(
            'None of the selected files could be prepared for merging');
      }

      // Step 2: Merge normalized PDFs structurally in pure Dart first (cross-platform).
      int? verifiedPageCount;
      try {
        verifiedPageCount = await PureDartPdfMerger.mergePdfFiles(
          pdfPaths: normalizedPdfPaths,
          outputPdfPath: mergedFilePath,
        );
      } catch (e) {
        debugPrint('PureDartPdfMerger structural merge fallback triggered: $e');
        verifiedPageCount = null;
      }

      // Step 3: If structural merge failed (e.g. encrypted/corrupt/exotic PDF),
      // try Linux CLI tools (pdfunite / qpdf) or cross-platform rasterization fallback.
      if (verifiedPageCount == null || verifiedPageCount <= 0) {
        final cliMerged =
            await _tryLinuxCliMerge(normalizedPdfPaths, mergedFilePath);
        if (cliMerged) {
          verifiedPageCount = await _countPdfPagesSafe(mergedFilePath);
        } else {
          verifiedPageCount =
              await _rasterMergeFallback(normalizedPdfPaths, mergedFilePath);
        }
      }

      final finalFile = File(mergedFilePath);
      if (!await finalFile.exists()) {
        throw FileSystemException(
          'Merged PDF file was not created',
          mergedFilePath,
        );
      }
      final totalBytes = await finalFile.length();
      if (totalBytes <= 0) {
        throw FileSystemException(
          'Merged PDF file is empty',
          mergedFilePath,
        );
      }

      final resolvedPages = verifiedPageCount > 0
          ? verifiedPageCount
          : await _countPdfPagesSafe(mergedFilePath);

      return ImportedDocument(
        id: 'merged-$timestamp-$seq',
        name: 'Merged_${documents.length}_Documents.pdf',
        filePath: mergedFilePath,
        fileSizeBytes: totalBytes,
        mimeType: 'application/pdf',
        importedAt: DateTime.now(),
        pageCount: resolvedPages > 0 ? resolvedPages : null,
      );
    } finally {
      for (final tempPath in temporaryIntermediates) {
        try {
          final f = File(tempPath);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    }
  }

  static Future<Directory> _resolveWritableOutputDir(
    String? outputDirectoryPath,
  ) async {
    final preferred = outputDirectoryPath != null
        ? Directory(outputDirectoryPath)
        : Directory.systemTemp;
    try {
      if (!await preferred.exists()) {
        await preferred.create(recursive: true);
      }
      return preferred;
    } catch (_) {
      final fallback = Directory.systemTemp;
      if (!await fallback.exists()) {
        await fallback.create(recursive: true);
      }
      return fallback;
    }
  }

  Future<bool> _tryLinuxCliMerge(
    List<String> pdfPaths,
    String outputPdfPath,
  ) async {
    if (kIsWeb || !Platform.isLinux) return false;
    try {
      final res = await Process.run('pdfunite', [...pdfPaths, outputPdfPath]);
      if (res.exitCode == 0 && await File(outputPdfPath).exists()) {
        return true;
      }
    } catch (_) {}

    try {
      final res = await Process.run('qpdf', [
        '--empty',
        '--pages',
        ...pdfPaths,
        '--',
        outputPdfPath,
      ]);
      if (res.exitCode == 0 && await File(outputPdfPath).exists()) {
        return true;
      }
    } catch (_) {}

    return false;
  }

  Future<int> _rasterMergeFallback(
    List<String> pdfPaths,
    String outputPdfPath,
  ) async {
    final jpegPages = <({
      Uint8List jpegBytes,
      int pixelWidth,
      int pixelHeight,
      double pageWidthPt,
      double pageHeightPt,
    })>[];

    for (final pdfPath in pdfPaths) {
      final count = await UniversalPdfRenderer.instance.getPageCount(pdfPath);
      for (var p = 1; p <= count; p++) {
        final pngBytes = await UniversalPdfRenderer.instance.renderPageImage(
          filePath: pdfPath,
          pageNumber: p,
          dpi: 200,
        );
        if (pngBytes == null) continue;
        final decoded = img.decodePng(pngBytes) ?? img.decodeImage(pngBytes);
        if (decoded == null) continue;
        final jpgBytes =
            Uint8List.fromList(img.encodeJpg(decoded, quality: 92));
        final wPt = decoded.width * 72.0 / 200.0;
        final hPt = decoded.height * 72.0 / 200.0;
        jpegPages.add((
          jpegBytes: jpgBytes,
          pixelWidth: decoded.width,
          pixelHeight: decoded.height,
          pageWidthPt: math.max(72.0, wPt),
          pageHeightPt: math.max(72.0, hPt),
        ));
      }
    }

    if (jpegPages.isEmpty) {
      throw const FormatException(
        'Failed to merge PDFs: none of the pages could be parsed or rendered.',
      );
    }

    final mergedBytes = PureDartPdfMerger.buildPdfFromJpegPages(jpegPages);
    await File(outputPdfPath).writeAsBytes(mergedBytes, flush: true);
    return jpegPages.length;
  }

  Future<int> _countPdfPagesSafe(String pdfPath) async {
    try {
      final bytes = await File(pdfPath).readAsBytes();
      final count = PureDartPdfMerger.countPages(bytes);
      if (count > 0) return count;
    } catch (_) {}
    try {
      return await UniversalPdfRenderer.instance.getPageCount(pdfPath);
    } catch (_) {
      return 1;
    }
  }

  static bool _isImageFile(String path) {
    final lower = path.toLowerCase();
    return lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.bmp') ||
        lower.endsWith('.gif');
  }

  /// Converts an image file to a single-page PDF cleanly on all platforms.
  Future<bool> _convertImageToPdf(
    String imagePath,
    String outputPdfPath,
  ) async {
    final ok = await PureDartPdfMerger.convertImageFileToPdf(
      imagePath: imagePath,
      outputPdfPath: outputPdfPath,
    );
    if (ok) return true;

    if (!kIsWeb && Platform.isLinux) {
      for (final tool in const ['magick', 'convert']) {
        try {
          final res = await Process.run(tool, [imagePath, outputPdfPath]);
          if (res.exitCode == 0 && await File(outputPdfPath).exists()) {
            return true;
          }
        } catch (_) {}
      }
    }

    return false;
  }
}
