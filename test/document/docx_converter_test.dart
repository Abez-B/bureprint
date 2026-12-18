import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:bureprint/core/document/docx_converter.dart';
import 'package:bureprint/core/document/office_document_converter.dart';
import 'package:bureprint/core/document/pdf_merge_service.dart';
import 'package:bureprint/core/document/pure_dart_pdf_merger.dart';
import 'package:bureprint/domain/models/imported_document.dart';

Uint8List _buildMinimalPngBytes(int width, int height) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(28, 120, 214));
  return Uint8List.fromList(img.encodePng(image));
}

Uint8List _buildTestDocxBytes({
  bool includeImage = true,
  bool includeTable = true,
  bool includeExplicitPageBreak = true,
  bool landscape = false,
}) {
  final archive = Archive();

  const contentTypesXml = '''<?xml version="1.0" encoding="UTF-8"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Default Extension="png" ContentType="image/png"/>
  <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
</Types>''';
  archive.addFile(ArchiveFile.bytes(
    '[Content_Types].xml',
    utf8.encode(contentTypesXml),
  ));

  const rootRelsXml = '''<?xml version="1.0" encoding="UTF-8"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
</Relationships>''';
  archive.addFile(ArchiveFile.bytes(
    '_rels/.rels',
    utf8.encode(rootRelsXml),
  ));

  final docRelsBuf = StringBuffer()
    ..write('<?xml version="1.0" encoding="UTF-8"?>')
    ..write(
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">')
    ..write(
        '<Relationship Id="rIdStyles" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>')
    ..write(
        '<Relationship Id="rIdNum" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering" Target="numbering.xml"/>');
  if (includeImage) {
    docRelsBuf.write(
        '<Relationship Id="rIdImg1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="media/image1.png"/>');
    archive.addFile(
      ArchiveFile.bytes('word/media/image1.png', _buildMinimalPngBytes(64, 48)),
    );
  }
  docRelsBuf.write('</Relationships>');
  archive.addFile(ArchiveFile.bytes(
    'word/_rels/document.xml.rels',
    utf8.encode(docRelsBuf.toString()),
  ));

  const stylesXml = '''<?xml version="1.0" encoding="UTF-8"?>
<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:style w:type="paragraph" w:styleId="Heading1">
    <w:name w:val="Heading 1"/>
    <w:rPr><w:b/><w:sz w:val="32"/></w:rPr>
  </w:style>
</w:styles>''';
  archive.addFile(ArchiveFile.bytes('word/styles.xml', utf8.encode(stylesXml)));

  const numberingXml = '''<?xml version="1.0" encoding="UTF-8"?>
<w:numbering xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:abstractNum w:abstractNumId="1">
    <w:lvl w:ilvl="0"><w:numFmt w:val="bullet"/></w:lvl>
  </w:abstractNum>
  <w:abstractNum w:abstractNumId="2">
    <w:lvl w:ilvl="0"><w:numFmt w:val="decimal"/></w:lvl>
  </w:abstractNum>
  <w:num w:numId="1"><w:abstractNumId w:val="1"/></w:num>
  <w:num w:numId="2"><w:abstractNumId w:val="2"/></w:num>
</w:numbering>''';
  archive.addFile(
      ArchiveFile.bytes('word/numbering.xml', utf8.encode(numberingXml)));

  final docXml = StringBuffer()
    ..write('<?xml version="1.0" encoding="UTF-8"?>')
    ..write(
        '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" '
        'xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" '
        'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">')
    ..write('<w:body>')
    ..write('<w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr>'
        '<w:r><w:t>Project Specification Report</w:t></w:r></w:p>')
    ..write('<w:p><w:r><w:rPr><w:b/></w:rPr><w:t>Bold text </w:t></w:r>'
        '<w:r><w:rPr><w:i/></w:rPr><w:t>and italic summary.</w:t></w:r></w:p>')
    ..write(
        '<w:p><w:pPr><w:numPr><w:ilvl w:val="0"/><w:numId w:val="1"/></w:numPr></w:pPr>'
        '<w:r><w:t>Bullet item one</w:t></w:r></w:p>')
    ..write(
        '<w:p><w:pPr><w:numPr><w:ilvl w:val="0"/><w:numId w:val="2"/></w:numPr></w:pPr>'
        '<w:r><w:t>Numbered step one</w:t></w:r></w:p>');

  if (includeTable) {
    docXml.write('''
      <w:tbl>
        <w:tblGrid><w:gridCol w:w="4500"/><w:gridCol w:w="4500"/></w:tblGrid>
        <w:tr>
          <w:tc><w:tcPr><w:shd w:fill="EFEFEF"/></w:tcPr><w:p><w:r><w:rPr><w:b/></w:rPr><w:t>Metric</w:t></w:r></w:p></w:tc>
          <w:tc><w:tcPr><w:shd w:fill="EFEFEF"/></w:tcPr><w:p><w:r><w:rPr><w:b/></w:rPr><w:t>Value</w:t></w:r></w:p></w:tc>
        </w:tr>
        <w:tr>
          <w:tc><w:p><w:r><w:t>Throughput</w:t></w:r></w:p></w:tc>
          <w:tc><w:p><w:r><w:t>600 DPI Duplex</w:t></w:r></w:p></w:tc>
        </w:tr>
      </w:tbl>
    ''');
  }

  if (includeImage) {
    docXml.write('''
      <w:p>
        <w:r>
          <w:drawing>
            <wp:inline>
              <wp:extent cx="1905000" cy="1428750"/>
              <a:graphic><a:graphicData><a:blip r:embed="rIdImg1"/></a:graphicData></a:graphic>
            </wp:inline>
          </w:drawing>
        </w:r>
      </w:p>
    ''');
  }

  if (includeExplicitPageBreak) {
    docXml
      ..write('<w:p><w:r><w:br w:type="page"/></w:r></w:p>')
      ..write(
          '<w:p><w:r><w:t>Second Page Verification Content</w:t></w:r></w:p>');
  }

  if (landscape) {
    docXml.write(
        '<w:sectPr><w:pgSz w:w="16838" w:h="11906" w:orient="landscape"/></w:sectPr>');
  } else {
    docXml.write('<w:sectPr><w:pgSz w:w="11906" w:h="16838"/></w:sectPr>');
  }

  docXml.write('</w:body></w:document>');
  archive.addFile(
    ArchiveFile.bytes('word/document.xml', utf8.encode(docXml.toString())),
  );

  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  group('DocxToPdfConverter & OfficeDocumentConverter Cross-Platform Tests',
      () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('bureprint_docx_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
        'converts rich DOCX with headings, lists, tables, images, and page breaks into valid multi-page PDF',
        () async {
      final docxBytes = _buildTestDocxBytes(
        includeImage: true,
        includeTable: true,
        includeExplicitPageBreak: true,
      );
      final pdfBytes = DocxToPdfConverter.convertDocxBytesToPdfBytes(docxBytes);

      final pdfHeader = String.fromCharCodes(pdfBytes.take(8));
      expect(pdfHeader, startsWith('%PDF-1.4'));
      expect(PureDartPdfMerger.countPages(pdfBytes), equals(2));

      final pdfLatin1 = latin1.decode(pdfBytes, allowInvalid: true);
      expect(pdfLatin1, contains('Project Specification Report'));
      expect(pdfLatin1, contains('Throughput'));
      expect(pdfLatin1, contains('600 DPI Duplex'));
      expect(pdfLatin1, contains('Second Page Verification Content'));
      expect(pdfLatin1, contains('/Subtype /Image'));
      expect(pdfLatin1, contains('/Filter /DCTDecode'));
    });

    test('preserves landscape section geometry from DOCX w:sectPr', () {
      final docxBytes = _buildTestDocxBytes(
        includeImage: false,
        includeTable: false,
        includeExplicitPageBreak: false,
        landscape: true,
      );
      final pdfBytes = DocxToPdfConverter.convertDocxBytesToPdfBytes(docxBytes);
      final geoms = PureDartPdfMerger.inspectPageGeometries(pdfBytes);

      expect(geoms.length, equals(1));
      expect(geoms.first.widthPt, greaterThan(geoms.first.heightPt));
    });

    test('OfficeDocumentConverter converts DOCX and TXT files offline',
        () async {
      final docxFile = File('${tempDir.path}/sample_spec.docx');
      await docxFile.writeAsBytes(_buildTestDocxBytes());

      final convertedPdfPath = await OfficeDocumentConverter.instance
          .convertToPdfOrThrow(docxFile.path);
      final convertedFile = File(convertedPdfPath);
      expect(await convertedFile.exists(), isTrue);

      final convertedBytes = await convertedFile.readAsBytes();
      expect(PureDartPdfMerger.countPages(convertedBytes), equals(2));

      final txtFile = File('${tempDir.path}/notes.txt');
      await txtFile.writeAsString('Line 1: Offline print check\nLine 2: Ok');
      final convertedTxtPdfPath = await OfficeDocumentConverter.instance
          .convertToPdfOrThrow(txtFile.path);
      expect(
        PureDartPdfMerger.countPages(
            await File(convertedTxtPdfPath).readAsBytes()),
        equals(1),
      );
    });

    test(
        'throws descriptive DocxConversionException for corrupt, empty, and encrypted DOCX files',
        () {
      expect(
        () => DocxToPdfConverter.convertDocxBytesToPdfBytes(Uint8List(0)),
        throwsA(isA<DocxConversionException>()),
      );

      expect(
        () => DocxToPdfConverter.convertDocxBytesToPdfBytes(
            Uint8List.fromList(utf8.encode('not-a-zip-document'))),
        throwsA(isA<DocxConversionException>()),
      );

      final encryptedArchive = Archive()
        ..addFile(ArchiveFile.bytes('EncryptedPackage', [1, 2, 3, 4]));
      expect(
        () => DocxToPdfConverter.convertDocxBytesToPdfBytes(
            Uint8List.fromList(ZipEncoder().encode(encryptedArchive))),
        throwsA(
          isA<DocxConversionException>().having(
            (e) => e.message,
            'message',
            contains('Password-protected'),
          ),
        ),
      );
    });

    test(
        'merges converted DOCX cleanly with image and PDF via LocalPdfMergeService',
        () async {
      final docxFile = File('${tempDir.path}/part1.docx');
      await docxFile.writeAsBytes(_buildTestDocxBytes());

      final imgFile = File('${tempDir.path}/part2.png');
      await imgFile.writeAsBytes(_buildMinimalPngBytes(200, 100));

      const mergeService = LocalPdfMergeService();
      final merged = await mergeService.mergeDocuments(
        [
          ImportedDocument(
            id: 'doc-docx',
            name: 'part1.docx',
            filePath: docxFile.path,
            fileSizeBytes: await docxFile.length(),
            importedAt: DateTime(2026, 1, 1),
            mimeType:
                'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
          ),
          ImportedDocument(
            id: 'doc-img',
            name: 'part2.png',
            filePath: imgFile.path,
            fileSizeBytes: await imgFile.length(),
            importedAt: DateTime(2026, 1, 1),
            mimeType: 'image/png',
          ),
        ],
        outputDirectoryPath: tempDir.path,
      );

      expect(merged.pageCount, equals(3));
      final mergedBytes = await File(merged.filePath).readAsBytes();
      expect(PureDartPdfMerger.countPages(mergedBytes), equals(3));
    });
  });
}
