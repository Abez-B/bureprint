import 'dart:io';
import 'package:flutter/foundation.dart';

import 'docx_converter.dart';

/// Universal service to convert office documents (.docx, .doc, .odt, .rtf, .txt)
/// into standard PDF files for local rendering, previewing, and printing.
class OfficeDocumentConverter {
  const OfficeDocumentConverter._();

  static const OfficeDocumentConverter instance = OfficeDocumentConverter._();

  /// Identifies whether a file is an office or text document that can be converted to PDF.
  static bool isConvertibleOfficeDocument(String path, [String? mimeType]) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.docx') ||
        lower.endsWith('.doc') ||
        lower.endsWith('.odt') ||
        lower.endsWith('.rtf') ||
        lower.endsWith('.txt')) {
      return true;
    }

    if (mimeType != null) {
      if (mimeType ==
              'application/vnd.openxmlformats-officedocument.wordprocessingml.document' ||
          mimeType == 'application/msword' ||
          mimeType == 'application/vnd.oasis.opendocument.text' ||
          mimeType == 'application/rtf' ||
          mimeType == 'text/plain') {
        return true;
      }
    }

    return false;
  }

  /// Converts an office/text document to a temporary PDF file or throws a
  /// descriptive [DocxConversionException] if conversion fails.
  Future<String> convertToPdfOrThrow(String inputPath) async {
    final inputFile = File(inputPath);
    if (!await inputFile.exists()) {
      throw const DocxConversionException('Document file not found.');
    }

    final tempDir = Directory.systemTemp;
    final rawName = inputFile.uri.pathSegments.isNotEmpty
        ? inputFile.uri.pathSegments.last
        : 'document';
    final baseName = rawName
        .replaceAll(
          RegExp(r'\.(docx|doc|odt|rtf|txt)$', caseSensitive: false),
          '',
        )
        .replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
    final pathHash = inputPath.hashCode.toUnsigned(32).toRadixString(36);
    final outputPdfPath =
        '${tempDir.path}/${baseName}_${pathHash}_converted.pdf';
    final outputPdfFile = File(outputPdfPath);

    // Reuse previously converted PDF only if it is newer and structurally valid.
    if (await outputPdfFile.exists()) {
      final inputMod = await inputFile.lastModified();
      final outputMod = await outputPdfFile.lastModified();
      if (!outputMod.isBefore(inputMod) && await outputPdfFile.length() > 16) {
        return outputPdfPath;
      }
    }

    final lower = inputPath.toLowerCase();

    // 1. Offline cross-platform Pure-Dart DOCX conversion (Android, iOS, Desktop, Tests)
    if (lower.endsWith('.docx')) {
      final pdfBytes = await DocxToPdfConverter.instance
          .convertDocxFileToPdfBytes(inputPath);
      await outputPdfFile.writeAsBytes(pdfBytes, flush: true);
      return outputPdfPath;
    }

    // 2. Offline cross-platform Plain Text (.txt) conversion
    if (lower.endsWith('.txt')) {
      final txtBytes = await inputFile.readAsBytes();
      final pdfBytes =
          DocxToPdfConverter.convertPlainTextBytesToPdfBytes(txtBytes);
      await outputPdfFile.writeAsBytes(pdfBytes, flush: true);
      return outputPdfPath;
    }

    // 3. On Linux desktop, convert legacy .doc / .odt / .rtf via headless LibreOffice
    if (!kIsWeb && Platform.isLinux) {
      try {
        final result = await Process.run('libreoffice', [
          '--headless',
          '--convert-to',
          'pdf',
          inputPath,
          '--outdir',
          tempDir.path,
        ]);

        if (result.exitCode == 0 && await outputPdfFile.exists()) {
          return outputPdfPath;
        }

        final libreBase = rawName.replaceAll(
          RegExp(r'\.(docx|doc|odt|rtf|txt)$', caseSensitive: false),
          '',
        );
        final expectedFile = File('${tempDir.path}/$libreBase.pdf');
        if (await expectedFile.exists()) {
          if (expectedFile.path != outputPdfPath) {
            await expectedFile.copy(outputPdfPath);
            try {
              await expectedFile.delete();
            } catch (_) {}
          }
          return outputPdfPath;
        }
      } catch (e) {
        debugPrint('OfficeDocumentConverter Linux error: $e');
      }
    }

    throw const DocxConversionException(
      'Unsupported office format on this device. Please use .docx, .txt, or .pdf.',
    );
  }

  /// Converts an office/text document to a temporary PDF file.
  /// Returns the path to the converted PDF file, or null if conversion failed.
  Future<String?> convertToPdf(String inputPath) async {
    try {
      return await convertToPdfOrThrow(inputPath);
    } catch (e) {
      debugPrint('OfficeDocumentConverter error: $e');
      return null;
    }
  }
}
