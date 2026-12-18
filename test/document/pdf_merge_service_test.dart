import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bureprint/core/document/file_exporter_service.dart';
import 'package:bureprint/core/document/pdf_merge_service.dart';
import 'package:bureprint/core/document/pure_dart_pdf_merger.dart';
import 'package:bureprint/core/raster/document_rasterizer_engine.dart';
import 'package:bureprint/domain/models/imported_document.dart';
import 'package:bureprint/domain/models/print_request.dart';
import 'package:bureprint/domain/models/printer_device.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

Uint8List _buildSyntheticPdf({required int pageCount, String label = 'Doc'}) {
  final writer = BytesBuilder();
  writer.add(ascii.encode('%PDF-1.4\n'));

  final offsets = <int>[0, 0, 0]; // 1: Catalog, 2: Pages
  var nextId = 3;
  final pageIds = <int>[];
  final objBodies = <int, Uint8List>{};

  for (var i = 0; i < pageCount; i++) {
    final pageId = nextId++;
    final contentId = nextId++;
    offsets.addAll([0, 0]);
    pageIds.add(pageId);

    final stream =
        ascii.encode('BT /F1 12 Tf 72 720 Td ($label Page ${i + 1}) Tj ET\n');
    objBodies[pageId] = Uint8List.fromList(
      ascii.encode(
        '<< /Type /Page /Parent 2 0 R /MediaBox [ 0 0 595 842 ] '
        '/Contents $contentId 0 R >>',
      ),
    );
    objBodies[contentId] = Uint8List.fromList(
      ascii.encode('<< /Length ${stream.length} >>\nstream\n') +
          stream +
          ascii.encode('\nendstream'),
    );
  }

  objBodies[1] = Uint8List.fromList(
    ascii.encode('<< /Type /Catalog /Pages 2 0 R >>'),
  );
  final kids = pageIds.map((id) => '$id 0 R').join(' ');
  objBodies[2] = Uint8List.fromList(
    ascii.encode('<< /Type /Pages /Kids [ $kids ] /Count $pageCount >>'),
  );

  for (var id = 1; id < nextId; id++) {
    offsets[id] = writer.length;
    writer.add(ascii.encode('$id 0 obj\n'));
    writer.add(objBodies[id]!);
    writer.add(ascii.encode('\nendobj\n'));
  }

  final xrefOff = writer.length;
  writer.add(ascii.encode('xref\n0 $nextId\n0000000000 65535 f \n'));
  for (var id = 1; id < nextId; id++) {
    writer.add(
        ascii.encode('${offsets[id].toString().padLeft(10, '0')} 00000 n \n'));
  }
  writer.add(
    ascii.encode(
        'trailer\n<< /Size $nextId /Root 1 0 R >>\nstartxref\n$xrefOff\n%%EOF\n'),
  );

  return writer.toBytes();
}

void main() {
  group('PureDartPdfMerger & LocalPdfMergeService', () {
    test('merges multi-page PDFs into a single valid PDF with exact page count',
        () async {
      final tempDir =
          await Directory.systemTemp.createTemp('bureprint_merge_test_');
      try {
        final pdf1 = File('${tempDir.path}/doc1.pdf');
        final pdf2 = File('${tempDir.path}/doc2.pdf');
        final pdf3 = File('${tempDir.path}/doc3.pdf');

        await pdf1
            .writeAsBytes(_buildSyntheticPdf(pageCount: 2, label: 'First'));
        await pdf2
            .writeAsBytes(_buildSyntheticPdf(pageCount: 3, label: 'Second'));
        await pdf3
            .writeAsBytes(_buildSyntheticPdf(pageCount: 1, label: 'Third'));

        const service = LocalPdfMergeService();
        final merged = await service.mergeDocuments(
          [
            ImportedDocument(
              id: 'd1',
              name: 'doc1.pdf',
              filePath: pdf1.path,
              fileSizeBytes: await pdf1.length(),
              mimeType: 'application/pdf',
              importedAt: DateTime(2026, 1, 1),
              pageCount: 2,
            ),
            ImportedDocument(
              id: 'd2',
              name: 'doc2.pdf',
              filePath: pdf2.path,
              fileSizeBytes: await pdf2.length(),
              mimeType: 'application/pdf',
              importedAt: DateTime(2026, 1, 1),
              pageCount: 3,
            ),
            ImportedDocument(
              id: 'd3',
              name: 'doc3.pdf',
              filePath: pdf3.path,
              fileSizeBytes: await pdf3.length(),
              mimeType: 'application/pdf',
              importedAt: DateTime(2026, 1, 1),
              pageCount: 1,
            ),
          ],
          outputDirectoryPath: tempDir.path,
        );

        expect(merged.pageCount, equals(6));
        final mergedBytes = await File(merged.filePath).readAsBytes();
        expect(PureDartPdfMerger.countPages(mergedBytes), equals(6));

        // Verify valid single-header structural PDF (never raw byte concatenation)
        final text = latin1.decode(mergedBytes);
        expect('%PDF-'.allMatches(text).length, equals(1));
        expect('%%EOF'.allMatches(text).length, equals(1));

        // Also verify merged document exports cleanly
        const exporter = FileExporterService();
        final exportedPath = await exporter.exportDocument(merged);
        expect(exportedPath, isNotNull);
        expect(await File(exportedPath!).exists(), isTrue);
        expect(await File(exportedPath).length(), equals(mergedBytes.length));
        await File(exportedPath).delete();
      } finally {
        await tempDir.delete(recursive: true);
      }
    });

    test('converts PNG images and merges image + PDF into valid multi-page PDF',
        () async {
      final tempDir =
          await Directory.systemTemp.createTemp('bureprint_img_merge_');
      try {
        final testImg = img.Image(width: 240, height: 160, numChannels: 4);
        img.fill(testImg, color: img.ColorRgba8(30, 120, 210, 255));
        final pngFile = File('${tempDir.path}/sample.png');
        await pngFile.writeAsBytes(img.encodePng(testImg));

        final pdfFile = File('${tempDir.path}/two_page.pdf');
        await pdfFile
            .writeAsBytes(_buildSyntheticPdf(pageCount: 2, label: 'Two'));

        const service = LocalPdfMergeService();
        final merged = await service.mergeDocuments(
          [
            ImportedDocument(
              id: 'img-1',
              name: 'sample.png',
              filePath: pngFile.path,
              fileSizeBytes: await pngFile.length(),
              mimeType: 'image/png',
              importedAt: DateTime(2026, 1, 1),
            ),
            ImportedDocument(
              id: 'pdf-1',
              name: 'two_page.pdf',
              filePath: pdfFile.path,
              fileSizeBytes: await pdfFile.length(),
              mimeType: 'application/pdf',
              importedAt: DateTime(2026, 1, 1),
            ),
          ],
          outputDirectoryPath: tempDir.path,
        );

        expect(merged.pageCount, equals(3));
        final mergedBytes = await File(merged.filePath).readAsBytes();
        expect(PureDartPdfMerger.countPages(mergedBytes), equals(3));
      } finally {
        await tempDir.delete(recursive: true);
      }
    });

    test('merges standalone 2-page test document with another PDF cleanly',
        () async {
      final standalone = File(
        'test_documents/BurePrint_Standalone_2Page_Test.pdf',
      );
      expect(await standalone.exists(), isTrue);

      final tempDir =
          await Directory.systemTemp.createTemp('bureprint_standalone_merge_');
      try {
        final extraPdf = File('${tempDir.path}/extra.pdf');
        await extraPdf.writeAsBytes(_buildSyntheticPdf(pageCount: 2));

        const service = LocalPdfMergeService();
        final merged = await service.mergeDocuments(
          [
            ImportedDocument(
              id: 'st-1',
              name: 'BurePrint_Standalone_2Page_Test.pdf',
              filePath: standalone.path,
              fileSizeBytes: await standalone.length(),
              mimeType: 'application/pdf',
              importedAt: DateTime(2026, 1, 1),
            ),
            ImportedDocument(
              id: 'ex-1',
              name: 'extra.pdf',
              filePath: extraPdf.path,
              fileSizeBytes: await extraPdf.length(),
              mimeType: 'application/pdf',
              importedAt: DateTime(2026, 1, 1),
            ),
          ],
          outputDirectoryPath: tempDir.path,
        );

        expect(merged.pageCount, equals(4));
        final bytes = await File(merged.filePath).readAsBytes();
        expect(PureDartPdfMerger.countPages(bytes), equals(4));
      } finally {
        await tempDir.delete(recursive: true);
      }
    });

    test('rasterizes standalone 2-page PDF across print settings combinations',
        () async {
      const standalonePath =
          'test_documents/BurePrint_Standalone_2Page_Test.pdf';
      const engine = DocumentRasterizerEngine();
      const device = PrinterDevice(
        id: 'ipp-pwg-test',
        name: 'Mopria AirPrint IPP Printer',
        connectionType: PrinterConnectionType.network,
        host: '192.168.1.50',
        port: 631,
        resourcePath: '/ipp/print',
      );

      final settingsList = <PrintSettings>[
        const PrintSettings(
          paperSize: 'iso_a4_210x297mm',
          landscape: false,
          color: true,
          duplex: false,
          duplexMode: DuplexMode.oneSided,
          marginMode: MarginMode.standard,
          scalingMode: ScalingMode.fitPrintableArea,
          pageSelectionMode: PageSelectionMode.all,
        ),
        const PrintSettings(
          paperSize: 'na_letter_8.5x11in',
          landscape: true,
          color: false,
          duplex: true,
          duplexMode: DuplexMode.longEdge,
          marginMode: MarginMode.custom,
          customMarginTopMm: 12,
          customMarginRightMm: 15,
          customMarginBottomMm: 12,
          customMarginLeftMm: 15,
          scalingMode: ScalingMode.fillPage,
          pageSelectionMode: PageSelectionMode.custom,
          customPageRange: '1-2',
        ),
        const PrintSettings(
          paperSize: 'iso_a3_297x420mm',
          landscape: false,
          duplex: true,
          duplexMode: DuplexMode.shortEdge,
          marginMode: MarginMode.wide,
          pageSelectionMode: PageSelectionMode.custom,
          customPageRange: '2',
        ),
        const PrintSettings(
          paperSize: 'na_legal_8.5x14in',
          pagesPerSheet: PagesPerSheet.two,
          marginMode: MarginMode.narrow,
          scalingMode: ScalingMode.originalSize,
        ),
      ];

      for (final settings in settingsList) {
        final output = await engine.rasterizeDocument(
          filePath: standalonePath,
          mimeType: 'application/pdf',
          settings: settings,
          device: device,
          jobName: 'CalibrationTest',
        );
        expect(output, isNotEmpty);
        // Verify PWG Raster sync header ("RaS2") is emitted
        expect(ascii.decode(output.sublist(0, 4)), equals('RaS2'));
      }
    }, timeout: const Timeout(Duration(seconds: 90)));

    test(
        'preserves per-page mixed portrait/landscape orientation when merging wide image + portrait PDF and honors orientation on export',
        () async {
      final tempDir =
          await Directory.systemTemp.createTemp('bureprint_mixed_orient_');
      try {
        // Wide landscape image (480x240)
        final wideImg = img.Image(width: 480, height: 240, numChannels: 3);
        img.fill(wideImg, color: img.ColorRgb8(20, 90, 180));
        final widePng = File('${tempDir.path}/wide_banner.png');
        await widePng.writeAsBytes(img.encodePng(wideImg));

        // Portrait PDF (595x842)
        final portraitPdf = File('${tempDir.path}/portrait_doc.pdf');
        await portraitPdf
            .writeAsBytes(_buildSyntheticPdf(pageCount: 1, label: 'Portrait'));

        const service = LocalPdfMergeService();
        final merged = await service.mergeDocuments(
          [
            ImportedDocument(
              id: 'wide-1',
              name: 'wide_banner.png',
              filePath: widePng.path,
              fileSizeBytes: await widePng.length(),
              mimeType: 'image/png',
              importedAt: DateTime(2026, 1, 1),
            ),
            ImportedDocument(
              id: 'port-1',
              name: 'portrait_doc.pdf',
              filePath: portraitPdf.path,
              fileSizeBytes: await portraitPdf.length(),
              mimeType: 'application/pdf',
              importedAt: DateTime(2026, 1, 1),
              pageCount: 1,
            ),
          ],
          outputDirectoryPath: tempDir.path,
        );

        expect(merged.pageCount, equals(2));
        final mergedBytes = await File(merged.filePath).readAsBytes();
        final geoms = PureDartPdfMerger.inspectPageGeometries(mergedBytes);
        expect(geoms.length, equals(2));
        // Page 1 remains landscape (wide image)
        expect(geoms[0].widthPt, greaterThan(geoms[0].heightPt));
        // Page 2 remains portrait (resume/document)
        expect(geoms[1].heightPt, greaterThan(geoms[1].widthPt));

        // Export with PrintOrientation.portrait -> both pages become Portrait in saved file
        const exporter = FileExporterService();
        final exportedPortraitPath = await exporter.exportDocument(
          merged,
          printSettings: const PrintSettings(
            orientation: PrintOrientation.portrait,
            paperSize: 'iso_a4_210x297mm',
          ),
        );
        expect(exportedPortraitPath, isNotNull);
        final exportedBytes = await File(exportedPortraitPath!).readAsBytes();
        final exportedGeoms =
            PureDartPdfMerger.inspectPageGeometries(exportedBytes);
        expect(exportedGeoms.length, equals(2));
        expect(
            exportedGeoms[0].heightPt, greaterThan(exportedGeoms[0].widthPt));
        expect(
            exportedGeoms[1].heightPt, greaterThan(exportedGeoms[1].widthPt));
        await File(exportedPortraitPath).delete();

        // Print rasterization in Auto mode handles mixed orientations per sheet cleanly
        const engine = DocumentRasterizerEngine();
        const device = PrinterDevice(
          id: 'ipp-pwg-mixed',
          name: 'Mopria AirPrint IPP Printer',
          connectionType: PrinterConnectionType.network,
          host: '192.168.1.51',
          port: 631,
          resourcePath: '/ipp/print',
        );
        final autoPwg = await engine.rasterizeDocument(
          filePath: merged.filePath,
          mimeType: merged.mimeType,
          settings: const PrintSettings(orientation: PrintOrientation.auto),
          device: device,
          jobName: 'MixedAuto',
        );
        expect(ascii.decode(autoPwg.sublist(0, 4)), equals('RaS2'));
      } finally {
        await tempDir.delete(recursive: true);
      }
    });
  });
}
