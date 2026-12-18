import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:image/image.dart' as img;

import 'office_document_converter.dart';

/// Exception thrown when an office or DOCX document cannot be parsed or
/// converted into a valid PDF.
class DocxConversionException implements Exception {
  const DocxConversionException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Offline, cross-platform OOXML (`.docx`) to PDF converter implemented in pure Dart.
///
/// Parses `word/document.xml`, `word/_rels/document.xml.rels`, `word/styles.xml`,
/// `word/numbering.xml`, `word/header*.xml`, `word/footer*.xml`, and `word/media/*`
/// to preserve headings, formatted paragraphs, bullet/numbered lists, tables,
/// embedded images, page dimensions, and multi-page layout across Android, iOS,
/// desktop, and tests without external tools.
class DocxToPdfConverter {
  const DocxToPdfConverter._();

  static const DocxToPdfConverter instance = DocxToPdfConverter._();

  static bool isDocxFile(String path, [String? mimeType]) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.docx')) return true;
    return mimeType ==
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
  }

  /// Backward-compatible entry point delegating through [OfficeDocumentConverter].
  Future<String?> convertToPdf(String inputPath) {
    return OfficeDocumentConverter.instance.convertToPdf(inputPath);
  }

  /// Converts a `.docx` file on disk directly to PDF bytes or throws [DocxConversionException].
  Future<Uint8List> convertDocxFileToPdfBytes(String inputPath) async {
    final file = File(inputPath);
    if (!await file.exists()) {
      throw const DocxConversionException('DOCX file not found.');
    }
    final bytes = await file.readAsBytes();
    return convertDocxBytesToPdfBytes(bytes);
  }

  /// Converts raw `.docx` archive bytes into standards-compliant PDF 1.4 bytes.
  ///
  /// Throws [DocxConversionException] with a user-readable message on empty,
  /// corrupted, password-protected, or non-OOXML archives.
  static Uint8List convertDocxBytesToPdfBytes(Uint8List docxBytes) {
    if (docxBytes.isEmpty) {
      throw const DocxConversionException('The DOCX file is empty.');
    }
    if (docxBytes.length < 4 || docxBytes[0] != 0x50 || docxBytes[1] != 0x4B) {
      throw const DocxConversionException(
        'Unable to read DOCX file. The file appears corrupted or is not a valid .docx document.',
      );
    }

    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(docxBytes, verify: false);
    } catch (_) {
      throw const DocxConversionException(
        'Unable to read DOCX file. The file appears corrupted or is not a valid .docx document.',
      );
    }

    if (archive.files.isEmpty) {
      throw const DocxConversionException(
        'The DOCX archive contains no entries.',
      );
    }

    final entries = <String, ArchiveFile>{};
    for (final entry in archive.files) {
      if (entry.isFile) {
        entries[_normalizeZipPath(entry.name)] = entry;
      }
    }

    if (entries.containsKey('encryptedpackage') ||
        entries.containsKey('encryptioninfo')) {
      throw const DocxConversionException(
        'Password-protected or encrypted DOCX files are not supported.',
      );
    }

    final documentEntry = entries['word/document.xml'];
    if (documentEntry == null) {
      throw const DocxConversionException(
        'Invalid DOCX structure: missing word/document.xml content.',
      );
    }

    final String documentXmlStr;
    try {
      documentXmlStr = utf8.decode(
        _extractArchiveBytes(documentEntry),
        allowMalformed: true,
      );
    } catch (_) {
      throw const DocxConversionException(
        'Unable to decode document text from word/document.xml.',
      );
    }

    final documentRoot = _XmlParser.parse(documentXmlStr);
    final bodyNode = documentRoot.findFirstByLocalName('body');
    if (bodyNode == null) {
      throw const DocxConversionException(
        'Invalid DOCX document: missing <w:body> section.',
      );
    }

    // Parse optional supporting parts (relationships, styles, numbering, headers/footers)
    final rels = _parseRelationships(entries);
    final styles = _parseStyles(entries);
    final numbering = _parseNumbering(entries);
    final mediaCache = <String, _PdfEmbeddedImage>{};

    final pageSpec = _parsePageSpec(bodyNode);
    final blocks = _parseBlocks(
      bodyNode,
      rels: rels,
      styles: styles,
      numbering: numbering,
      entries: entries,
      mediaCache: mediaCache,
      listCounters: <String, int>{},
    );

    final headerText = _extractEdgePartText(entries, rels, isHeader: true);
    final footerText = _extractEdgePartText(entries, rels, isHeader: false);

    return _DocxPdfWriter(
      pageSpec: pageSpec,
      headerText: headerText,
      footerText: footerText,
      images: mediaCache.values.toList(),
    ).buildPdf(blocks);
  }

  /// Builds a clean multi-page PDF from UTF-8 plain text bytes.
  static Uint8List convertPlainTextBytesToPdfBytes(Uint8List textBytes) {
    final decoded = utf8.decode(textBytes, allowMalformed: true);
    final lines = const LineSplitter().convert(decoded);
    final blocks = <_DocBlock>[
      for (final line in lines)
        _ParagraphBlock(
          runs: line.isEmpty
              ? const []
              : [
                  _TextRun(
                    text: line,
                    fontSize: 10.5,
                    bold: false,
                    italic: false,
                    underline: false,
                  ),
                ],
          alignment: _TextAlign.left,
          indentLeftPt: 0,
          spaceBeforePt: 0,
          spaceAfterPt: 4,
          bottomRule: false,
          pageBreakBefore: false,
        ),
    ];

    return const _DocxPdfWriter(
      pageSpec: _PageSpec.a4Default(),
      images: [],
    ).buildPdf(blocks);
  }

  static String _normalizeZipPath(String raw) {
    var path = raw.replaceAll('\\', '/').trim();
    while (path.startsWith('/')) {
      path = path.substring(1);
    }
    return path.toLowerCase();
  }

  static Uint8List _extractArchiveBytes(ArchiveFile file) {
    return file.content;
  }

  static Map<String, String> _parseRelationships(
      Map<String, ArchiveFile> entries) {
    final relEntry = entries['word/_rels/document.xml.rels'];
    if (relEntry == null) return const {};
    final xmlText =
        utf8.decode(_extractArchiveBytes(relEntry), allowMalformed: true);
    final root = _XmlParser.parse(xmlText);
    final map = <String, String>{};
    for (final node in root.findAllByLocalName('Relationship')) {
      final id = node.attr('Id');
      final target = node.attr('Target');
      if (id == null || target == null) continue;
      map[id] = _resolveWordTarget(target);
    }
    return map;
  }

  static String _resolveWordTarget(String target) {
    var clean = target.replaceAll('\\', '/').trim();
    while (clean.startsWith('./')) {
      clean = clean.substring(2);
    }
    if (clean.startsWith('/')) {
      return clean.substring(1).toLowerCase();
    }
    if (clean.toLowerCase().startsWith('word/')) {
      return clean.toLowerCase();
    }
    if (clean.startsWith('../')) {
      return clean.substring(3).toLowerCase();
    }
    return 'word/$clean'.toLowerCase();
  }

  static Map<String, _StyleDef> _parseStyles(Map<String, ArchiveFile> entries) {
    final styleEntry = entries['word/styles.xml'];
    if (styleEntry == null) return const {};
    final xmlText =
        utf8.decode(_extractArchiveBytes(styleEntry), allowMalformed: true);
    final root = _XmlParser.parse(xmlText);
    final map = <String, _StyleDef>{};

    for (final style in root.findAllByLocalName('style')) {
      final id = style.attr('w:styleId') ?? style.attr('styleId');
      if (id == null || id.isEmpty) continue;
      final nameNode = style.findFirstByLocalName('name');
      final name = nameNode?.attr('w:val') ?? nameNode?.attr('val') ?? id;

      final rPr = style.findFirstByLocalName('rPr');
      final szNode = rPr?.findFirstByLocalName('sz');
      final szRaw =
          double.tryParse(szNode?.attr('w:val') ?? szNode?.attr('val') ?? '');
      final bold = rPr?.findFirstByLocalName('b') != null &&
          (rPr?.findFirstByLocalName('b')?.attr('w:val') ?? '1') != '0';
      final italic = rPr?.findFirstByLocalName('i') != null &&
          (rPr?.findFirstByLocalName('i')?.attr('w:val') ?? '1') != '0';

      map[id.toLowerCase()] = _StyleDef(
        id: id,
        name: name.toLowerCase(),
        fontSizePt: szRaw != null ? szRaw / 2.0 : null,
        bold: bold,
        italic: italic,
      );
    }
    return map;
  }

  static _NumberingRegistry _parseNumbering(Map<String, ArchiveFile> entries) {
    final numEntry = entries['word/numbering.xml'];
    if (numEntry == null) return const _NumberingRegistry.empty();
    final xmlText =
        utf8.decode(_extractArchiveBytes(numEntry), allowMalformed: true);
    final root = _XmlParser.parse(xmlText);

    // abstractNumId -> { ilvl -> numFmt }
    final abstractFormats = <String, Map<int, String>>{};
    for (final abs in root.findAllByLocalName('abstractNum')) {
      final absId = abs.attr('w:abstractNumId') ?? abs.attr('abstractNumId');
      if (absId == null) continue;
      final levels = <int, String>{};
      for (final lvl in abs.findAllByLocalName('lvl')) {
        final ilvl =
            int.tryParse(lvl.attr('w:ilvl') ?? lvl.attr('ilvl') ?? '0') ?? 0;
        final fmtNode = lvl.findFirstByLocalName('numFmt');
        final fmt = fmtNode?.attr('w:val') ?? fmtNode?.attr('val') ?? 'bullet';
        levels[ilvl] = fmt;
      }
      abstractFormats[absId] = levels;
    }

    final numToAbstract = <String, String>{};
    for (final numNode in root.findAllByLocalName('num')) {
      final numId = numNode.attr('w:numId') ?? numNode.attr('numId');
      final absRef = numNode.findFirstByLocalName('abstractNumId');
      final absId = absRef?.attr('w:val') ?? absRef?.attr('val');
      if (numId != null && absId != null) {
        numToAbstract[numId] = absId;
      }
    }

    return _NumberingRegistry(
      abstractFormats: abstractFormats,
      numToAbstract: numToAbstract,
    );
  }

  static _PageSpec _parsePageSpec(_XmlNode bodyNode) {
    _XmlNode? sectPr;
    for (final child in bodyNode.children) {
      if (child.localName == 'sectPr') {
        sectPr = child;
      }
    }
    sectPr ??= bodyNode.findFirstByLocalName('sectPr');
    if (sectPr == null) return const _PageSpec.a4Default();

    // Standard twips conversion: 1 pt = 20 twips.
    double widthPt = 595.28;
    double heightPt = 841.89;
    final pgSz = sectPr.findFirstByLocalName('pgSz');
    if (pgSz != null) {
      final wTwips = double.tryParse(pgSz.attr('w:w') ?? pgSz.attr('w') ?? '');
      final hTwips = double.tryParse(pgSz.attr('w:h') ?? pgSz.attr('h') ?? '');
      final orient =
          (pgSz.attr('w:orient') ?? pgSz.attr('orient') ?? '').toLowerCase();
      if (wTwips != null && hTwips != null && wTwips > 2000 && hTwips > 2000) {
        widthPt = wTwips / 20.0;
        heightPt = hTwips / 20.0;
      }
      if (orient == 'landscape' && widthPt < heightPt) {
        final tmp = widthPt;
        widthPt = heightPt;
        heightPt = tmp;
      }
    }

    double marginTop = 54.0;
    double marginBottom = 54.0;
    double marginLeft = 54.0;
    double marginRight = 54.0;
    final pgMar = sectPr.findFirstByLocalName('pgMar');
    if (pgMar != null) {
      double parseMargin(String name, double fallback) {
        final v =
            double.tryParse(pgMar.attr('w:$name') ?? pgMar.attr(name) ?? '');
        if (v == null || v < 0) return fallback;
        return (v / 20.0).clamp(24.0, 120.0);
      }

      marginTop = parseMargin('top', marginTop);
      marginBottom = parseMargin('bottom', marginBottom);
      marginLeft = parseMargin('left', marginLeft);
      marginRight = parseMargin('right', marginRight);
    }

    return _PageSpec(
      widthPt: widthPt,
      heightPt: heightPt,
      marginTopPt: marginTop,
      marginBottomPt: marginBottom,
      marginLeftPt: marginLeft,
      marginRightPt: marginRight,
    );
  }

  static String? _extractEdgePartText(
    Map<String, ArchiveFile> entries,
    Map<String, String> rels, {
    required bool isHeader,
  }) {
    final prefix = isHeader ? 'word/header' : 'word/footer';
    final candidates = [
      ...rels.values.where((p) => p.startsWith(prefix)),
      ...entries.keys.where((p) => p.startsWith(prefix) && p.endsWith('.xml')),
    ];
    for (final path in candidates) {
      final entry = entries[path];
      if (entry == null) continue;
      final xmlText =
          utf8.decode(_extractArchiveBytes(entry), allowMalformed: true);
      final root = _XmlParser.parse(xmlText);
      final buf = StringBuffer();
      for (final t in root.findAllByLocalName('t')) {
        buf.write(t.text);
      }
      final cleaned = buf.toString().trim();
      if (cleaned.isNotEmpty) return cleaned;
    }
    return null;
  }

  static List<_DocBlock> _parseBlocks(
    _XmlNode container, {
    required Map<String, String> rels,
    required Map<String, _StyleDef> styles,
    required _NumberingRegistry numbering,
    required Map<String, ArchiveFile> entries,
    required Map<String, _PdfEmbeddedImage> mediaCache,
    required Map<String, int> listCounters,
  }) {
    final blocks = <_DocBlock>[];

    for (final child in container.children) {
      switch (child.localName) {
        case 'p':
          blocks.addAll(_parseParagraph(
            child,
            rels: rels,
            styles: styles,
            numbering: numbering,
            entries: entries,
            mediaCache: mediaCache,
            listCounters: listCounters,
          ));
          break;
        case 'tbl':
          final table = _parseTable(
            child,
            rels: rels,
            styles: styles,
            numbering: numbering,
            entries: entries,
            mediaCache: mediaCache,
          );
          if (table != null) {
            blocks.add(table);
          }
          break;
        case 'sdt':
          final sdtContent = child.findFirstByLocalName('sdtContent');
          if (sdtContent != null) {
            blocks.addAll(_parseBlocks(
              sdtContent,
              rels: rels,
              styles: styles,
              numbering: numbering,
              entries: entries,
              mediaCache: mediaCache,
              listCounters: listCounters,
            ));
          }
          break;
      }
    }

    return blocks;
  }

  static List<_DocBlock> _parseParagraph(
    _XmlNode pNode, {
    required Map<String, String> rels,
    required Map<String, _StyleDef> styles,
    required _NumberingRegistry numbering,
    required Map<String, ArchiveFile> entries,
    required Map<String, _PdfEmbeddedImage> mediaCache,
    required Map<String, int> listCounters,
  }) {
    final result = <_DocBlock>[];
    final pPr = pNode.findFirstByLocalName('pPr');

    // Paragraph style resolution (headings, title, etc.)
    final pStyleNode = pPr?.findFirstByLocalName('pStyle');
    final styleId = (pStyleNode?.attr('w:val') ?? pStyleNode?.attr('val') ?? '')
        .toLowerCase();
    final styleDef = styles[styleId];

    double defaultFontSize = styleDef?.fontSizePt ?? 11.0;
    bool defaultBold = styleDef?.bold ?? false;
    bool defaultItalic = styleDef?.italic ?? false;
    double spaceBefore = 0;
    double spaceAfter = 5.0;

    final styleTag = '${styleDef?.name ?? ''} $styleId';
    if (styleTag.contains('title') && !styleTag.contains('subtitle')) {
      defaultFontSize = math.max(defaultFontSize, 20.0);
      defaultBold = true;
      spaceBefore = 4;
      spaceAfter = 10;
    } else if (styleTag.contains('subtitle')) {
      defaultFontSize = math.max(defaultFontSize, 13.0);
      defaultItalic = true;
      spaceAfter = 8;
    } else if (styleTag.contains('heading1') || styleId == '1') {
      defaultFontSize = math.max(defaultFontSize, 16.0);
      defaultBold = true;
      spaceBefore = 10;
      spaceAfter = 5;
    } else if (styleTag.contains('heading2') || styleId == '2') {
      defaultFontSize = math.max(defaultFontSize, 13.5);
      defaultBold = true;
      spaceBefore = 8;
      spaceAfter = 4;
    } else if (styleTag.contains('heading') || styleId == '3') {
      defaultFontSize = math.max(defaultFontSize, 12.0);
      defaultBold = true;
      spaceBefore = 6;
      spaceAfter = 3;
    }

    // Alignment
    final jcVal = (pPr?.findFirstByLocalName('jc')?.attr('w:val') ??
            pPr?.findFirstByLocalName('jc')?.attr('val') ??
            'left')
        .toLowerCase();
    final alignment = switch (jcVal) {
      'center' => _TextAlign.center,
      'right' || 'end' => _TextAlign.right,
      _ => _TextAlign.left,
    };

    // Indentation (twips -> pt)
    double indentLeft = 0;
    final indNode = pPr?.findFirstByLocalName('ind');
    if (indNode != null) {
      final leftTwips = double.tryParse(
              indNode.attr('w:left') ?? indNode.attr('left') ?? '') ??
          0;
      if (leftTwips > 0) {
        indentLeft = (leftTwips / 20.0).clamp(0.0, 220.0);
      }
    }

    // Spacing override
    final spacingNode = pPr?.findFirstByLocalName('spacing');
    if (spacingNode != null) {
      final beforeTw = double.tryParse(
          spacingNode.attr('w:before') ?? spacingNode.attr('before') ?? '');
      final afterTw = double.tryParse(
          spacingNode.attr('w:after') ?? spacingNode.attr('after') ?? '');
      if (beforeTw != null) spaceBefore = (beforeTw / 20.0).clamp(0.0, 32.0);
      if (afterTw != null) spaceAfter = (afterTw / 20.0).clamp(0.0, 28.0);
    }

    final pageBreakBefore =
        pPr?.findFirstByLocalName('pageBreakBefore') != null;
    final pBdr = pPr?.findFirstByLocalName('pBdr');
    final bottomRule = pBdr?.findFirstByLocalName('bottom') != null;

    // List bullet / number prefix
    final numPr = pPr?.findFirstByLocalName('numPr');
    String? listPrefix;
    if (numPr != null) {
      final ilvl = int.tryParse(
            numPr.findFirstByLocalName('ilvl')?.attr('w:val') ??
                numPr.findFirstByLocalName('ilvl')?.attr('val') ??
                '0',
          ) ??
          0;
      final numId = numPr.findFirstByLocalName('numId')?.attr('w:val') ??
          numPr.findFirstByLocalName('numId')?.attr('val') ??
          '0';
      if (numId != '0') {
        indentLeft = math.max(indentLeft, 16.0 + ilvl * 14.0);
        final fmt = numbering.formatFor(numId, ilvl);
        if (fmt == 'bullet') {
          listPrefix = '\u2022 ';
        } else {
          final key = '$numId:$ilvl';
          final nextIndex = (listCounters[key] ?? 0) + 1;
          listCounters[key] = nextIndex;
          listPrefix = '${_formatListCounter(nextIndex, fmt)}. ';
        }
      }
    }

    final runs = <_TextRun>[];
    if (listPrefix != null) {
      runs.add(_TextRun(
        text: listPrefix,
        fontSize: defaultFontSize,
        bold: true,
        italic: false,
        underline: false,
      ));
    }

    bool pendingPageBreak = pageBreakBefore;

    void flushParagraphIfNeeded({bool force = false}) {
      if (runs.isNotEmpty || force || bottomRule || pendingPageBreak) {
        result.add(_ParagraphBlock(
          runs: List<_TextRun>.from(runs),
          alignment: alignment,
          indentLeftPt: indentLeft,
          spaceBeforePt: spaceBefore,
          spaceAfterPt: spaceAfter,
          bottomRule: bottomRule,
          pageBreakBefore: pendingPageBreak,
        ));
        runs.clear();
        pendingPageBreak = false;
        spaceBefore = 0;
      }
    }

    void processRunContainer(_XmlNode runOwner) {
      for (final child in runOwner.children) {
        if (child.localName == 'hyperlink' || child.localName == 'smartTag') {
          processRunContainer(child);
          continue;
        }
        if (child.localName == 'sdt') {
          final sdtContent = child.findFirstByLocalName('sdtContent');
          if (sdtContent != null) processRunContainer(sdtContent);
          continue;
        }
        if (child.localName != 'r') continue;

        final rPr = child.findFirstByLocalName('rPr');
        final szRaw = double.tryParse(
          rPr?.findFirstByLocalName('sz')?.attr('w:val') ??
              rPr?.findFirstByLocalName('sz')?.attr('val') ??
              '',
        );
        final runSize = szRaw != null ? (szRaw / 2.0) : defaultFontSize;

        final bNode = rPr?.findFirstByLocalName('b');
        final runBold = bNode != null
            ? ((bNode.attr('w:val') ?? bNode.attr('val') ?? '1') != '0')
            : defaultBold;

        final iNode = rPr?.findFirstByLocalName('i');
        final runItalic = iNode != null
            ? ((iNode.attr('w:val') ?? iNode.attr('val') ?? '1') != '0')
            : defaultItalic;

        final uNode = rPr?.findFirstByLocalName('u');
        final uVal = (uNode?.attr('w:val') ?? uNode?.attr('val') ?? 'single')
            .toLowerCase();
        final runUnderline = uNode != null && uVal != 'none';

        for (final rChild in child.children) {
          switch (rChild.localName) {
            case 't':
            case 'delText':
            case 'instrText':
              if (rChild.localName == 'instrText') break;
              final txt = rChild.text;
              if (txt.isNotEmpty) {
                runs.add(_TextRun(
                  text: txt,
                  fontSize: runSize,
                  bold: runBold,
                  italic: runItalic,
                  underline: runUnderline,
                ));
              }
              break;
            case 'tab':
              runs.add(_TextRun(
                text: '    ',
                fontSize: runSize,
                bold: runBold,
                italic: runItalic,
                underline: false,
              ));
              break;
            case 'br':
            case 'cr':
              final brType =
                  (rChild.attr('w:type') ?? rChild.attr('type') ?? '')
                      .toLowerCase();
              if (brType == 'page') {
                if (runs.isNotEmpty) {
                  flushParagraphIfNeeded();
                }
                pendingPageBreak = true;
              } else {
                runs.add(_TextRun(
                  text: '\n',
                  fontSize: runSize,
                  bold: runBold,
                  italic: runItalic,
                  underline: false,
                ));
              }
              break;
            case 'drawing':
            case 'pict':
              final embedded = _extractEmbeddedImage(
                rChild,
                rels: rels,
                entries: entries,
                mediaCache: mediaCache,
              );
              if (embedded != null) {
                if (runs.isNotEmpty) {
                  flushParagraphIfNeeded();
                }
                result.add(_ImageBlock(
                  image: embedded.$1,
                  targetWidthPt: embedded.$2,
                  targetHeightPt: embedded.$3,
                  alignment: alignment,
                ));
              }
              break;
          }
        }
      }
    }

    processRunContainer(pNode);

    if (runs.isNotEmpty || pendingPageBreak || bottomRule || result.isEmpty) {
      flushParagraphIfNeeded(force: result.isEmpty);
    }

    return result;
  }

  static (_PdfEmbeddedImage, double, double)? _extractEmbeddedImage(
    _XmlNode node, {
    required Map<String, String> rels,
    required Map<String, ArchiveFile> entries,
    required Map<String, _PdfEmbeddedImage> mediaCache,
  }) {
    // Support both OOXML DrawingML (<a:blip r:embed="..."/>) and legacy VML (<v:imagedata r:id="..."/>)
    String? relId;
    final blip = node.findFirstByLocalName('blip');
    if (blip != null) {
      relId = blip.attr('r:embed') ?? blip.attr('r:link') ?? blip.attr('embed');
    }
    if (relId == null) {
      final vml = node.findFirstByLocalName('imagedata');
      if (vml != null) {
        relId = vml.attr('r:id') ?? vml.attr('id');
      }
    }
    if (relId == null || relId.isEmpty) return null;

    final targetPath = rels[relId];
    if (targetPath == null) return null;

    var pdfImg = mediaCache[targetPath];
    if (pdfImg == null) {
      final entry = entries[targetPath];
      if (entry == null) return null;
      final rawBytes = _extractArchiveBytes(entry);
      final decoded = img.decodeImage(rawBytes);
      if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
        return null;
      }

      var normalized = img.bakeOrientation(decoded);
      if (normalized.numChannels == 4 || normalized.hasPalette) {
        final white = img.Image(
          width: normalized.width,
          height: normalized.height,
          numChannels: 3,
        );
        img.fill(white, color: img.ColorRgb8(255, 255, 255));
        img.compositeImage(white, normalized);
        normalized = white;
      }

      final jpgBytes =
          Uint8List.fromList(img.encodeJpg(normalized, quality: 88));
      pdfImg = _PdfEmbeddedImage(
        name: 'Im${mediaCache.length + 1}',
        jpegBytes: jpgBytes,
        pixelWidth: normalized.width,
        pixelHeight: normalized.height,
      );
      mediaCache[targetPath] = pdfImg;
    }

    // Parse target display size from <wp:extent cx="..." cy="..."/> (EMUs: 12700 = 1pt)
    double wPt = pdfImg.pixelWidth * 72.0 / 96.0;
    double hPt = pdfImg.pixelHeight * 72.0 / 96.0;
    final extent = node.findFirstByLocalName('extent');
    if (extent != null) {
      final cx = double.tryParse(extent.attr('cx') ?? '');
      final cy = double.tryParse(extent.attr('cy') ?? '');
      if (cx != null && cy != null && cx > 0 && cy > 0) {
        wPt = cx / 12700.0;
        hPt = cy / 12700.0;
      }
    }

    return (pdfImg, wPt, hPt);
  }

  static _TableBlock? _parseTable(
    _XmlNode tblNode, {
    required Map<String, String> rels,
    required Map<String, _StyleDef> styles,
    required _NumberingRegistry numbering,
    required Map<String, ArchiveFile> entries,
    required Map<String, _PdfEmbeddedImage> mediaCache,
  }) {
    final gridWidths = <double>[];
    final tblGrid = tblNode.findFirstByLocalName('tblGrid');
    if (tblGrid != null) {
      for (final col in tblGrid.findAllByLocalName('gridCol')) {
        final wTw = double.tryParse(col.attr('w:w') ?? col.attr('w') ?? '');
        if (wTw != null && wTw > 0) {
          gridWidths.add(wTw / 20.0);
        }
      }
    }

    final rows = <_TableRow>[];
    int maxCols = gridWidths.length;

    for (final tr in tblNode.children.where((n) => n.localName == 'tr')) {
      final cells = <_TableCell>[];
      int rowColCount = 0;

      for (final tc in tr.children.where((n) => n.localName == 'tc')) {
        final tcPr = tc.findFirstByLocalName('tcPr');
        final gridSpan = int.tryParse(
              tcPr?.findFirstByLocalName('gridSpan')?.attr('w:val') ??
                  tcPr?.findFirstByLocalName('gridSpan')?.attr('val') ??
                  '1',
            ) ??
            1;
        final span = math.max(1, gridSpan);
        rowColCount += span;

        final shdFill = tcPr?.findFirstByLocalName('shd')?.attr('w:fill') ??
            tcPr?.findFirstByLocalName('shd')?.attr('fill');

        final cellBlocks = _parseBlocks(
          tc,
          rels: rels,
          styles: styles,
          numbering: numbering,
          entries: entries,
          mediaCache: mediaCache,
          listCounters: <String, int>{},
        );

        cells.add(_TableCell(
          colSpan: span,
          blocks: cellBlocks,
          fillHex: (shdFill != null && shdFill.toLowerCase() != 'auto')
              ? shdFill
              : null,
        ));
      }

      if (cells.isNotEmpty) {
        rows.add(_TableRow(cells: cells));
        if (rowColCount > maxCols) maxCols = rowColCount;
      }
    }

    if (rows.isEmpty || maxCols <= 0) return null;

    final colRatios = <double>[];
    if (gridWidths.length == maxCols) {
      final total = gridWidths.fold<double>(0, (a, b) => a + b);
      if (total > 0) {
        for (final w in gridWidths) {
          colRatios.add(w / total);
        }
      }
    }
    if (colRatios.isEmpty) {
      for (int i = 0; i < maxCols; i++) {
        colRatios.add(1.0 / maxCols);
      }
    }

    return _TableBlock(
      columnRatios: colRatios,
      rows: rows,
    );
  }

  static String _formatListCounter(int n, String fmt) {
    if (fmt == 'lowerLetter') {
      final code = 97 + ((n - 1) % 26);
      return String.fromCharCode(code);
    }
    if (fmt == 'upperLetter') {
      final code = 65 + ((n - 1) % 26);
      return String.fromCharCode(code);
    }
    if (fmt == 'lowerRoman' || fmt == 'upperRoman') {
      final roman = _toRoman(n);
      return fmt == 'lowerRoman' ? roman.toLowerCase() : roman;
    }
    return '$n';
  }

  static String _toRoman(int num) {
    if (num <= 0 || num >= 4000) return '$num';
    const values = [1000, 900, 500, 400, 100, 90, 50, 40, 10, 9, 5, 4, 1];
    const symbols = [
      'M',
      'CM',
      'D',
      'CD',
      'C',
      'XC',
      'L',
      'XL',
      'X',
      'IX',
      'V',
      'IV',
      'I'
    ];
    final buf = StringBuffer();
    var remaining = num;
    for (int i = 0; i < values.length; i++) {
      while (remaining >= values[i]) {
        remaining -= values[i];
        buf.write(symbols[i]);
      }
    }
    return buf.toString();
  }
}

class _PageSpec {
  const _PageSpec({
    required this.widthPt,
    required this.heightPt,
    required this.marginTopPt,
    required this.marginBottomPt,
    required this.marginLeftPt,
    required this.marginRightPt,
  });

  const _PageSpec.a4Default()
      : widthPt = 595.28,
        heightPt = 841.89,
        marginTopPt = 54.0,
        marginBottomPt = 54.0,
        marginLeftPt = 54.0,
        marginRightPt = 54.0;

  final double widthPt;
  final double heightPt;
  final double marginTopPt;
  final double marginBottomPt;
  final double marginLeftPt;
  final double marginRightPt;

  double get contentWidthPt =>
      math.max(120.0, widthPt - marginLeftPt - marginRightPt);
}

enum _TextAlign { left, center, right }

abstract class _DocBlock {
  const _DocBlock();
}

class _TextRun {
  const _TextRun({
    required this.text,
    required this.fontSize,
    required this.bold,
    required this.italic,
    required this.underline,
  });

  final String text;
  final double fontSize;
  final bool bold;
  final bool italic;
  final bool underline;

  String get fontAlias {
    if (bold && italic) return 'F4';
    if (bold) return 'F2';
    if (italic) return 'F3';
    return 'F1';
  }
}

class _ParagraphBlock extends _DocBlock {
  const _ParagraphBlock({
    required this.runs,
    required this.alignment,
    required this.indentLeftPt,
    required this.spaceBeforePt,
    required this.spaceAfterPt,
    required this.bottomRule,
    required this.pageBreakBefore,
  });

  final List<_TextRun> runs;
  final _TextAlign alignment;
  final double indentLeftPt;
  final double spaceBeforePt;
  final double spaceAfterPt;
  final bool bottomRule;
  final bool pageBreakBefore;
}

class _ImageBlock extends _DocBlock {
  const _ImageBlock({
    required this.image,
    required this.targetWidthPt,
    required this.targetHeightPt,
    required this.alignment,
  });

  final _PdfEmbeddedImage image;
  final double targetWidthPt;
  final double targetHeightPt;
  final _TextAlign alignment;
}

class _TableBlock extends _DocBlock {
  const _TableBlock({
    required this.columnRatios,
    required this.rows,
  });

  final List<double> columnRatios;
  final List<_TableRow> rows;
}

class _TableRow {
  const _TableRow({required this.cells});

  final List<_TableCell> cells;
}

class _TableCell {
  const _TableCell({
    required this.colSpan,
    required this.blocks,
    this.fillHex,
  });

  final int colSpan;
  final List<_DocBlock> blocks;
  final String? fillHex;
}

class _PdfEmbeddedImage {
  const _PdfEmbeddedImage({
    required this.name,
    required this.jpegBytes,
    required this.pixelWidth,
    required this.pixelHeight,
  });

  final String name;
  final Uint8List jpegBytes;
  final int pixelWidth;
  final int pixelHeight;
}

class _StyleDef {
  const _StyleDef({
    required this.id,
    required this.name,
    required this.fontSizePt,
    required this.bold,
    required this.italic,
  });

  final String id;
  final String name;
  final double? fontSizePt;
  final bool bold;
  final bool italic;
}

class _NumberingRegistry {
  const _NumberingRegistry({
    required this.abstractFormats,
    required this.numToAbstract,
  });

  const _NumberingRegistry.empty()
      : abstractFormats = const {},
        numToAbstract = const {};

  final Map<String, Map<int, String>> abstractFormats;
  final Map<String, String> numToAbstract;

  String formatFor(String numId, int ilvl) {
    final absId = numToAbstract[numId];
    if (absId == null) return 'bullet';
    return abstractFormats[absId]?[ilvl] ?? 'bullet';
  }
}

class _LaidOutSpan {
  const _LaidOutSpan({
    required this.text,
    required this.fontSize,
    required this.fontAlias,
    required this.underline,
    required this.widthPt,
  });

  final String text;
  final double fontSize;
  final String fontAlias;
  final bool underline;
  final double widthPt;
}

class _LaidOutLine {
  const _LaidOutLine({
    required this.spans,
    required this.widthPt,
    required this.lineHeightPt,
    required this.maxFontSize,
  });

  final List<_LaidOutSpan> spans;
  final double widthPt;
  final double lineHeightPt;
  final double maxFontSize;
}

class _DocxPdfWriter {
  const _DocxPdfWriter({
    required this.pageSpec,
    required this.images,
    this.headerText,
    this.footerText,
  });

  final _PageSpec pageSpec;
  final List<_PdfEmbeddedImage> images;
  final String? headerText;
  final String? footerText;

  Uint8List buildPdf(List<_DocBlock> blocks) {
    final pages = <StringBuffer>[];
    StringBuffer current = _startNewPage(pages);
    double cursorY = pageSpec.heightPt - pageSpec.marginTopPt;

    void startNextPage() {
      current = _startNewPage(pages);
      cursorY = pageSpec.heightPt - pageSpec.marginTopPt;
    }

    for (final block in blocks) {
      if (block is _ParagraphBlock) {
        if (block.pageBreakBefore &&
            cursorY < pageSpec.heightPt - pageSpec.marginTopPt - 1.0) {
          startNextPage();
        }

        cursorY -= block.spaceBeforePt;
        final availableW =
            math.max(60.0, pageSpec.contentWidthPt - block.indentLeftPt);
        final lines = _wrapRuns(block.runs, availableW);

        if (lines.isEmpty) {
          cursorY -= 8.0;
          if (block.bottomRule) {
            if (cursorY < pageSpec.marginBottomPt + 6.0) startNextPage();
            _drawHorizontalRule(
              current,
              x1: pageSpec.marginLeftPt,
              x2: pageSpec.widthPt - pageSpec.marginRightPt,
              y: cursorY,
            );
            cursorY -= 6.0;
          }
          cursorY -= block.spaceAfterPt;
          if (cursorY < pageSpec.marginBottomPt) startNextPage();
          continue;
        }

        for (final line in lines) {
          if (cursorY - line.lineHeightPt < pageSpec.marginBottomPt) {
            startNextPage();
          }
          final baseLineY = cursorY - line.maxFontSize;
          final xStart = switch (block.alignment) {
            _TextAlign.left => pageSpec.marginLeftPt + block.indentLeftPt,
            _TextAlign.center => pageSpec.marginLeftPt +
                block.indentLeftPt +
                math.max(0.0, (availableW - line.widthPt) / 2.0),
            _TextAlign.right => pageSpec.marginLeftPt +
                block.indentLeftPt +
                math.max(0.0, availableW - line.widthPt),
          };

          _drawLine(current, line, x: xStart, y: baseLineY);
          cursorY -= line.lineHeightPt;
        }

        if (block.bottomRule) {
          if (cursorY < pageSpec.marginBottomPt + 6.0) startNextPage();
          _drawHorizontalRule(
            current,
            x1: pageSpec.marginLeftPt,
            x2: pageSpec.widthPt - pageSpec.marginRightPt,
            y: cursorY,
          );
          cursorY -= 6.0;
        }

        cursorY -= block.spaceAfterPt;
      } else if (block is _ImageBlock) {
        final maxW = pageSpec.contentWidthPt;
        final maxH =
            pageSpec.heightPt - pageSpec.marginTopPt - pageSpec.marginBottomPt;
        final fitted = _fitImageSize(
          block.targetWidthPt,
          block.targetHeightPt,
          maxW: maxW,
          maxH: math.max(40.0, maxH * 0.85),
        );

        if (cursorY - fitted.height < pageSpec.marginBottomPt) {
          startNextPage();
        }

        final drawX = switch (block.alignment) {
          _TextAlign.left => pageSpec.marginLeftPt,
          _TextAlign.center =>
            pageSpec.marginLeftPt + math.max(0.0, (maxW - fitted.width) / 2.0),
          _TextAlign.right =>
            pageSpec.marginLeftPt + math.max(0.0, maxW - fitted.width),
        };
        final drawY = cursorY - fitted.height;
        current.write(
          'q ${fitted.width.toStringAsFixed(2)} 0 0 '
          '${fitted.height.toStringAsFixed(2)} '
          '${drawX.toStringAsFixed(2)} ${drawY.toStringAsFixed(2)} cm '
          '/${block.image.name} Do Q\n',
        );
        cursorY -= fitted.height + 8.0;
      } else if (block is _TableBlock) {
        const cellPadX = 6.0;
        const cellPadY = 5.0;
        final tableW = pageSpec.contentWidthPt;

        for (final row in block.rows) {
          // Compute each cell's width, wrapped content, and total row height.
          int colIdx = 0;
          final cellLayouts = <({
            double xOffset,
            double width,
            double neededHeight,
            List<_TableCellLayoutItem> items,
            String? fillHex,
          })>[];
          double rowHeight = 20.0;

          for (final cell in row.cells) {
            double cellWidth = 0;
            for (int c = 0;
                c < cell.colSpan && colIdx + c < block.columnRatios.length;
                c++) {
              cellWidth += tableW * block.columnRatios[colIdx + c];
            }
            if (cellWidth <= 0) cellWidth = tableW / row.cells.length;

            double xOffset = 0;
            for (int c = 0; c < colIdx && c < block.columnRatios.length; c++) {
              xOffset += tableW * block.columnRatios[c];
            }
            colIdx += cell.colSpan;

            final innerW = math.max(18.0, cellWidth - cellPadX * 2);
            final items = <_TableCellLayoutItem>[];
            double cellContentH = 0;

            for (final cb in cell.blocks) {
              if (cb is _ParagraphBlock) {
                final wrapped = _wrapRuns(cb.runs, innerW, defaultSize: 9.5);
                if (wrapped.isEmpty) {
                  cellContentH += 6.0;
                } else {
                  for (final line in wrapped) {
                    items.add(_TableCellLayoutLine(
                      line: line,
                      alignment: cb.alignment,
                      heightPt: line.lineHeightPt,
                    ));
                    cellContentH += line.lineHeightPt;
                  }
                }
              } else if (cb is _ImageBlock) {
                final fitted = _fitImageSize(
                  cb.targetWidthPt,
                  cb.targetHeightPt,
                  maxW: innerW,
                  maxH: 180.0,
                );
                items.add(_TableCellLayoutImage(
                  image: cb.image,
                  widthPt: fitted.width,
                  heightPt: fitted.height,
                ));
                cellContentH += fitted.height + 4.0;
              }
            }

            final needed = math.max(20.0, cellContentH + cellPadY * 2);
            if (needed > rowHeight) rowHeight = needed;

            cellLayouts.add((
              xOffset: xOffset,
              width: cellWidth,
              neededHeight: needed,
              items: items,
              fillHex: cell.fillHex,
            ));
          }

          final maxBodyH = pageSpec.heightPt -
              pageSpec.marginTopPt -
              pageSpec.marginBottomPt;
          if (cursorY - rowHeight < pageSpec.marginBottomPt &&
              rowHeight <= maxBodyH) {
            startNextPage();
          }

          final rowTopY = cursorY;
          final rowBottomY = rowTopY - rowHeight;

          for (final cl in cellLayouts) {
            final cellX = pageSpec.marginLeftPt + cl.xOffset;

            // Optional background shading
            final rgb = _parseHexColor(cl.fillHex);
            if (rgb != null) {
              current.write(
                'q ${rgb.$1.toStringAsFixed(3)} ${rgb.$2.toStringAsFixed(3)} '
                '${rgb.$3.toStringAsFixed(3)} rg '
                '${cellX.toStringAsFixed(2)} ${rowBottomY.toStringAsFixed(2)} '
                '${cl.width.toStringAsFixed(2)} ${rowHeight.toStringAsFixed(2)} re f Q\n',
              );
            }

            // Crisp cell border
            current.write(
              'q 0.55 w 0.65 0.65 0.65 RG '
              '${cellX.toStringAsFixed(2)} ${rowBottomY.toStringAsFixed(2)} '
              '${cl.width.toStringAsFixed(2)} ${rowHeight.toStringAsFixed(2)} re S Q\n',
            );

            // Cell contents
            double cy = rowTopY - cellPadY;
            final innerW = math.max(18.0, cl.width - cellPadX * 2);
            for (final item in cl.items) {
              if (item is _TableCellLayoutLine) {
                final baseY = cy - item.line.maxFontSize;
                final tx = switch (item.alignment) {
                  _TextAlign.left => cellX + cellPadX,
                  _TextAlign.center => cellX +
                      cellPadX +
                      math.max(0.0, (innerW - item.line.widthPt) / 2.0),
                  _TextAlign.right => cellX +
                      cellPadX +
                      math.max(0.0, innerW - item.line.widthPt),
                };
                if (baseY >= rowBottomY + 1.0) {
                  _drawLine(current, item.line, x: tx, y: baseY);
                }
                cy -= item.heightPt;
              } else if (item is _TableCellLayoutImage) {
                final imgY = cy - item.heightPt;
                if (imgY >= rowBottomY) {
                  current.write(
                    'q ${item.widthPt.toStringAsFixed(2)} 0 0 '
                    '${item.heightPt.toStringAsFixed(2)} '
                    '${(cellX + cellPadX).toStringAsFixed(2)} '
                    '${imgY.toStringAsFixed(2)} cm '
                    '/${item.image.name} Do Q\n',
                  );
                }
                cy -= item.heightPt + 4.0;
              }
            }
          }

          cursorY -= rowHeight;
        }
        cursorY -= 8.0;
      }
    }

    // Stamp optional document headers & footers across pages
    for (int i = 0; i < pages.length; i++) {
      final buf = pages[i];
      if (headerText != null && headerText!.isNotEmpty) {
        final safe = _sanitizeForWinAnsi(headerText!);
        buf.write(
          'q 0.45 0.45 0.45 rg BT /F1 8.5 Tf '
          '${pageSpec.marginLeftPt.toStringAsFixed(2)} '
          '${(pageSpec.heightPt - pageSpec.marginTopPt * 0.55).toStringAsFixed(2)} Td '
          '(${_escapePdfLiteral(safe)}) Tj ET Q\n',
        );
      }
      if (footerText != null && footerText!.isNotEmpty) {
        final safe = _sanitizeForWinAnsi(footerText!);
        buf.write(
          'q 0.45 0.45 0.45 rg BT /F1 8.5 Tf '
          '${pageSpec.marginLeftPt.toStringAsFixed(2)} '
          '${(pageSpec.marginBottomPt * 0.45).toStringAsFixed(2)} Td '
          '(${_escapePdfLiteral(safe)}) Tj ET Q\n',
        );
      }
    }

    return _assemblePdfDocument(pages);
  }

  StringBuffer _startNewPage(List<StringBuffer> pages) {
    final buf = StringBuffer();
    pages.add(buf);
    return buf;
  }

  ({double width, double height}) _fitImageSize(
    double rawW,
    double rawH, {
    required double maxW,
    required double maxH,
  }) {
    final safeW = rawW > 1 ? rawW : 100.0;
    final safeH = rawH > 1 ? rawH : 100.0;
    final scale = math.min(
      1.0,
      math.min(maxW / safeW, maxH / safeH),
    );
    return (width: safeW * scale, height: safeH * scale);
  }

  (double, double, double)? _parseHexColor(String? hex) {
    if (hex == null || hex.isEmpty) return null;
    final clean = hex.replaceAll('#', '').trim();
    if (clean.length != 6) return null;
    final val = int.tryParse(clean, radix: 16);
    if (val == null) return null;
    final r = ((val >> 16) & 0xFF) / 255.0;
    final g = ((val >> 8) & 0xFF) / 255.0;
    final b = (val & 0xFF) / 255.0;
    // Avoid near-black fills hiding black text (tables sometimes use dark accents poorly)
    if (r + g + b < 0.35) return (0.90, 0.90, 0.90);
    return (r, g, b);
  }

  void _drawHorizontalRule(
    StringBuffer out, {
    required double x1,
    required double x2,
    required double y,
  }) {
    out.write(
      'q 0.7 w 0.6 0.6 0.6 RG '
      '${x1.toStringAsFixed(2)} ${y.toStringAsFixed(2)} m '
      '${x2.toStringAsFixed(2)} ${y.toStringAsFixed(2)} l S Q\n',
    );
  }

  void _drawLine(
    StringBuffer out,
    _LaidOutLine line, {
    required double x,
    required double y,
  }) {
    out.write('q 0 0 0 rg\n');
    double curX = x;
    for (final span in line.spans) {
      if (span.text.isNotEmpty) {
        final encoded = _escapePdfLiteral(span.text);
        out.write(
          'BT /${span.fontAlias} ${span.fontSize.toStringAsFixed(2)} Tf '
          '${curX.toStringAsFixed(2)} ${y.toStringAsFixed(2)} Td '
          '($encoded) Tj ET\n',
        );
        if (span.underline) {
          final uy = y - 1.5;
          out.write(
            '0.5 w 0 0 0 RG '
            '${curX.toStringAsFixed(2)} ${uy.toStringAsFixed(2)} m '
            '${(curX + span.widthPt).toStringAsFixed(2)} ${uy.toStringAsFixed(2)} l S\n',
          );
        }
      }
      curX += span.widthPt;
    }
    out.write('Q\n');
  }

  List<_LaidOutLine> _wrapRuns(
    List<_TextRun> runs,
    double maxWidthPt, {
    double defaultSize = 11.0,
  }) {
    if (runs.isEmpty) return const [];
    final lines = <_LaidOutLine>[];

    var currentSpans = <_LaidOutSpan>[];
    var currentW = 0.0;
    var currentMaxSize = defaultSize;

    void flushLine() {
      // Trim trailing spaces at end of wrapped line visually
      if (currentSpans.isNotEmpty) {
        final last = currentSpans.last;
        final trimmed = last.text.replaceRightSpaces();
        if (trimmed != last.text) {
          final w = _measureText(trimmed, last.fontSize,
              bold: last.fontAlias == 'F2' || last.fontAlias == 'F4');
          currentW = math.max(0.0, currentW - last.widthPt + w);
          currentSpans[currentSpans.length - 1] = _LaidOutSpan(
            text: trimmed,
            fontSize: last.fontSize,
            fontAlias: last.fontAlias,
            underline: last.underline,
            widthPt: w,
          );
        }
      }
      final mergedSpans = <_LaidOutSpan>[];
      for (final span in currentSpans) {
        if (mergedSpans.isNotEmpty) {
          final prev = mergedSpans.last;
          if (prev.fontAlias == span.fontAlias &&
              prev.fontSize == span.fontSize &&
              prev.underline == span.underline) {
            mergedSpans[mergedSpans.length - 1] = _LaidOutSpan(
              text: prev.text + span.text,
              fontSize: prev.fontSize,
              fontAlias: prev.fontAlias,
              underline: prev.underline,
              widthPt: prev.widthPt + span.widthPt,
            );
            continue;
          }
        }
        mergedSpans.add(span);
      }
      lines.add(_LaidOutLine(
        spans: mergedSpans,
        widthPt: currentW,
        lineHeightPt: currentMaxSize * 1.38,
        maxFontSize: currentMaxSize,
      ));
      currentSpans = <_LaidOutSpan>[];
      currentW = 0.0;
      currentMaxSize = defaultSize;
    }

    for (final run in runs) {
      final segments = run.text.split('\n');
      for (int sIdx = 0; sIdx < segments.length; sIdx++) {
        if (sIdx > 0) {
          flushLine();
        }
        final seg = segments[sIdx];
        if (seg.isEmpty) continue;

        final tokens = _tokenizeKeepingSpaces(seg);
        for (final token in tokens) {
          final safeToken = _sanitizeForWinAnsi(token);
          if (safeToken.isEmpty) continue;
          final tokenW = _measureText(
            safeToken,
            run.fontSize,
            bold: run.bold,
          );

          if (currentW + tokenW > maxWidthPt && currentSpans.isNotEmpty) {
            if (safeToken.trim().isEmpty) {
              flushLine();
              continue;
            }
            flushLine();
          }

          if (tokenW > maxWidthPt && currentSpans.isEmpty) {
            // Character-split overly long unbroken word/URL
            final buf = StringBuffer();
            double bufW = 0;
            for (final codeUnit in safeToken.codeUnits) {
              final ch = String.fromCharCode(codeUnit);
              final cw = _measureText(ch, run.fontSize, bold: run.bold);
              if (bufW + cw > maxWidthPt && buf.isNotEmpty) {
                currentSpans.add(_LaidOutSpan(
                  text: buf.toString(),
                  fontSize: run.fontSize,
                  fontAlias: run.fontAlias,
                  underline: run.underline,
                  widthPt: bufW,
                ));
                currentW = bufW;
                currentMaxSize = math.max(currentMaxSize, run.fontSize);
                flushLine();
                buf.clear();
                bufW = 0;
              }
              buf.write(ch);
              bufW += cw;
            }
            if (buf.isNotEmpty) {
              currentSpans.add(_LaidOutSpan(
                text: buf.toString(),
                fontSize: run.fontSize,
                fontAlias: run.fontAlias,
                underline: run.underline,
                widthPt: bufW,
              ));
              currentW += bufW;
              currentMaxSize = math.max(currentMaxSize, run.fontSize);
            }
            continue;
          }

          // Skip leading spaces after automatic line wrap
          if (currentSpans.isEmpty && safeToken.trim().isEmpty) {
            continue;
          }

          currentSpans.add(_LaidOutSpan(
            text: safeToken,
            fontSize: run.fontSize,
            fontAlias: run.fontAlias,
            underline: run.underline,
            widthPt: tokenW,
          ));
          currentW += tokenW;
          if (run.fontSize > currentMaxSize) {
            currentMaxSize = run.fontSize;
          }
        }
      }
    }

    if (currentSpans.isNotEmpty) {
      flushLine();
    }

    return lines;
  }

  static List<String> _tokenizeKeepingSpaces(String text) {
    final out = <String>[];
    final buf = StringBuffer();
    bool? lastSpace;
    for (int i = 0; i < text.length; i++) {
      final ch = text[i];
      final isSp = ch == ' ';
      if (lastSpace != null && lastSpace != isSp && buf.isNotEmpty) {
        out.add(buf.toString());
        buf.clear();
      }
      buf.write(ch);
      lastSpace = isSp;
    }
    if (buf.isNotEmpty) out.add(buf.toString());
    return out;
  }

  static double _measureText(
    String text,
    double fontSize, {
    bool bold = false,
  }) {
    double units = 0;
    for (final cu in text.codeUnits) {
      units += _approxHelveticaWidth(cu);
    }
    final boldScale = bold ? 1.05 : 1.0;
    return (units / 1000.0) * fontSize * boldScale;
  }

  static double _approxHelveticaWidth(int cu) {
    if (cu == 32) return 278; // space
    if (cu >= 65 && cu <= 90) {
      // Uppercase A-Z
      return switch (cu) {
        73 => 278, // I
        74 => 500, // J
        77 || 87 => 889, // M, W
        _ => 680,
      };
    }
    if (cu >= 97 && cu <= 122) {
      // Lowercase a-z
      return switch (cu) {
        102 || 105 || 106 || 108 || 114 || 116 => 290, // f,i,j,l,r,t
        109 || 119 => 800, // m,w
        _ => 540,
      };
    }
    if (cu >= 48 && cu <= 57) return 556; // digits
    if (cu == 46 || cu == 44 || cu == 58 || cu == 59 || cu == 33) return 278;
    if (cu == 45 || cu == 149) return 350; // '-' or bullet
    return 556;
  }

  /// Normalizes common Unicode punctuation into Latin-1 / WinAnsi bytes cleanly
  /// so standard PDF Type1 Helvetica renders accurately across all viewers.
  static String _sanitizeForWinAnsi(String input) {
    final buf = StringBuffer();
    for (final rune in input.runes) {
      switch (rune) {
        case 0x09:
        case 0x0A:
        case 0x0D:
          buf.write(' ');
          break;
        case 0x00A0:
          buf.write(' ');
          break;
        case 0x2018:
        case 0x2019:
          buf.write("'");
          break;
        case 0x201C:
        case 0x201D:
          buf.write('"');
          break;
        case 0x2013:
        case 0x2014:
          buf.write('-');
          break;
        case 0x2022:
        case 0x25CF:
        case 0x25AA:
          buf.writeCharCode(0x95); // WinAnsi bullet
          break;
        case 0x2026:
          buf.write('...');
          break;
        default:
          if (rune >= 0x20 && rune <= 0x7E) {
            buf.writeCharCode(rune);
          } else if (rune >= 0xA0 && rune <= 0xFF) {
            buf.writeCharCode(rune);
          } else {
            buf.write('?');
          }
      }
    }
    return buf.toString();
  }

  static String _escapePdfLiteral(String winAnsiText) {
    final out = StringBuffer();
    for (final cu in winAnsiText.codeUnits) {
      if (cu == 0x5C) {
        out.write(r'\\');
      } else if (cu == 0x28) {
        out.write(r'\(');
      } else if (cu == 0x29) {
        out.write(r'\)');
      } else if (cu >= 0x80 && cu <= 0xFF) {
        // Emit octal escape so pure-ASCII PDF writers stay byte-exact
        out.write('\\${cu.toRadixString(8).padLeft(3, '0')}');
      } else {
        out.writeCharCode(cu);
      }
    }
    return out.toString();
  }

  Uint8List _assemblePdfDocument(List<StringBuffer> pageStreams) {
    // Object layout:
    // 1: Catalog
    // 2: Pages
    // 3..6: Standard Type1 Fonts (/F1 Regular, /F2 Bold, /F3 Italic, /F4 BoldItalic)
    // 7..(6 + images.length): Image XObjects
    // Next pairs: Page dict + Content stream per page
    const firstImgObjId = 7;
    final firstPageObjId = firstImgObjId + images.length;

    final objects = <int, Uint8List>{};

    // Catalog & Pages
    objects[1] = Uint8List.fromList(
      latin1.encode('<< /Type /Catalog /Pages 2 0 R >>'),
    );
    final kids = <String>[
      for (int i = 0; i < pageStreams.length; i++)
        '${firstPageObjId + i * 2} 0 R',
    ].join(' ');
    objects[2] = Uint8List.fromList(
      latin1.encode(
        '<< /Type /Pages /Kids [ $kids ] /Count ${pageStreams.length} >>',
      ),
    );

    // Standard PDF Fonts
    const fontDefs = [
      (3, 'Helvetica'),
      (4, 'Helvetica-Bold'),
      (5, 'Helvetica-Oblique'),
      (6, 'Helvetica-BoldOblique'),
    ];
    for (final (id, baseFont) in fontDefs) {
      objects[id] = Uint8List.fromList(
        latin1.encode(
          '<< /Type /Font /Subtype /Type1 /BaseFont /$baseFont /Encoding /WinAnsiEncoding >>',
        ),
      );
    }

    // Image XObjects
    final xObjectEntries = StringBuffer();
    for (int i = 0; i < images.length; i++) {
      final objId = firstImgObjId + i;
      final imgObj = images[i];
      xObjectEntries.write('/${imgObj.name} $objId 0 R ');
      final header = latin1.encode(
        '<< /Type /XObject /Subtype /Image '
        '/Width ${imgObj.pixelWidth} /Height ${imgObj.pixelHeight} '
        '/ColorSpace /DeviceRGB /BitsPerComponent 8 '
        '/Filter /DCTDecode /Length ${imgObj.jpegBytes.length} >>\nstream\n',
      );
      final footer = latin1.encode('\nendstream');
      final b = BytesBuilder()
        ..add(header)
        ..add(imgObj.jpegBytes)
        ..add(footer);
      objects[objId] = b.toBytes();
    }

    final xObjDictStr = images.isEmpty
        ? ''
        : '/XObject << ${xObjectEntries.toString().trim()} >> ';
    final wStr = pageSpec.widthPt.toStringAsFixed(2);
    final hStr = pageSpec.heightPt.toStringAsFixed(2);

    // Pages + Content Streams
    for (int i = 0; i < pageStreams.length; i++) {
      final pageObjId = firstPageObjId + i * 2;
      final contentObjId = pageObjId + 1;
      final streamBytes = latin1.encode(pageStreams[i].toString());

      objects[pageObjId] = Uint8List.fromList(
        latin1.encode(
          '<< /Type /Page /Parent 2 0 R '
          '/MediaBox [ 0 0 $wStr $hStr ] '
          '/Resources << /Font << /F1 3 0 R /F2 4 0 R /F3 5 0 R /F4 6 0 R >> $xObjDictStr>> '
          '/Contents $contentObjId 0 R >>',
        ),
      );

      final contentBuilder = BytesBuilder()
        ..add(latin1.encode('<< /Length ${streamBytes.length} >>\nstream\n'))
        ..add(streamBytes)
        ..add(latin1.encode('\nendstream'));
      objects[contentObjId] = contentBuilder.toBytes();
    }

    final maxObjId = firstPageObjId + pageStreams.length * 2 - 1;
    final out = BytesBuilder()
      ..add(latin1.encode('%PDF-1.4\n%\xFF\xFF\xFF\xFF\n'));
    final offsets = List<int>.filled(maxObjId + 1, 0);

    for (int id = 1; id <= maxObjId; id++) {
      offsets[id] = out.length;
      out.add(latin1.encode('$id 0 obj\n'));
      out.add(objects[id]!);
      out.add(latin1.encode('\nendobj\n'));
    }

    final xrefOffset = out.length;
    out.add(latin1.encode('xref\n0 ${maxObjId + 1}\n'));
    out.add(latin1.encode('0000000000 65535 f \n'));
    for (int id = 1; id <= maxObjId; id++) {
      out.add(latin1
          .encode('${offsets[id].toString().padLeft(10, '0')} 00000 n \n'));
    }
    out.add(latin1.encode(
      'trailer\n<< /Size ${maxObjId + 1} /Root 1 0 R >>\nstartxref\n$xrefOffset\n%%EOF\n',
    ));

    return out.toBytes();
  }
}

sealed class _TableCellLayoutItem {
  const _TableCellLayoutItem();
}

class _TableCellLayoutLine extends _TableCellLayoutItem {
  const _TableCellLayoutLine({
    required this.line,
    required this.alignment,
    required this.heightPt,
  });

  final _LaidOutLine line;
  final _TextAlign alignment;
  final double heightPt;
}

class _TableCellLayoutImage extends _TableCellLayoutItem {
  const _TableCellLayoutImage({
    required this.image,
    required this.widthPt,
    required this.heightPt,
  });

  final _PdfEmbeddedImage image;
  final double widthPt;
  final double heightPt;
}

extension on String {
  String replaceRightSpaces() {
    var end = length;
    while (end > 0 && this[end - 1] == ' ') {
      end--;
    }
    return end == length ? this : substring(0, end);
  }
}

/// Minimal, allocation-safe pure-Dart XML tree parser for OOXML documents.
class _XmlNode {
  _XmlNode(
    this.name,
    this.attributes, {
    this.textContent = '',
  });

  final String name;
  final Map<String, String> attributes;
  final List<_XmlNode> children = [];
  String textContent;

  String get localName {
    final idx = name.indexOf(':');
    return idx >= 0 ? name.substring(idx + 1) : name;
  }

  String? attr(String key) {
    if (attributes.containsKey(key)) return attributes[key];
    final targetLocal =
        key.contains(':') ? key.substring(key.indexOf(':') + 1) : key;
    for (final entry in attributes.entries) {
      final k = entry.key;
      final kLocal = k.contains(':') ? k.substring(k.indexOf(':') + 1) : k;
      if (kLocal == targetLocal) return entry.value;
    }
    return null;
  }

  String get text {
    if (children.isEmpty) return textContent;
    final buf = StringBuffer(textContent);
    for (final c in children) {
      buf.write(c.text);
    }
    return buf.toString();
  }

  _XmlNode? findFirstByLocalName(String local) {
    for (final c in children) {
      if (c.localName == local) return c;
      final nested = c.findFirstByLocalName(local);
      if (nested != null) return nested;
    }
    return null;
  }

  List<_XmlNode> findAllByLocalName(String local) {
    final out = <_XmlNode>[];
    void visit(_XmlNode node) {
      for (final c in node.children) {
        if (c.localName == local) out.add(c);
        visit(c);
      }
    }

    visit(this);
    return out;
  }
}

class _XmlParser {
  _XmlParser(this.input);

  final String input;
  int pos = 0;

  static _XmlNode parse(String xml) {
    final root = _XmlNode('#document', const {});
    final parser = _XmlParser(xml);
    parser._parseChildren(root, null);
    return root;
  }

  void _parseChildren(_XmlNode parent, String? closingTag) {
    while (pos < input.length) {
      final lt = input.indexOf('<', pos);
      if (lt < 0) {
        final tail = input.substring(pos);
        if (tail.isNotEmpty) {
          parent.children.add(
            _XmlNode('#text', const {}, textContent: _unescapeXml(tail)),
          );
        }
        pos = input.length;
        return;
      }

      if (lt > pos) {
        final txt = input.substring(pos, lt);
        if (txt.isNotEmpty) {
          parent.children.add(
            _XmlNode('#text', const {}, textContent: _unescapeXml(txt)),
          );
        }
      }

      pos = lt;
      if (input.startsWith('<!--', pos)) {
        final end = input.indexOf('-->', pos + 4);
        pos = end < 0 ? input.length : end + 3;
        continue;
      }
      if (input.startsWith('<![CDATA[', pos)) {
        final end = input.indexOf(']]>', pos + 9);
        final content =
            end < 0 ? input.substring(pos + 9) : input.substring(pos + 9, end);
        parent.children.add(_XmlNode('#text', const {}, textContent: content));
        pos = end < 0 ? input.length : end + 3;
        continue;
      }
      if (input.startsWith('<?', pos)) {
        final end = input.indexOf('?>', pos + 2);
        pos = end < 0 ? input.length : end + 2;
        continue;
      }
      if (input.startsWith('<!', pos)) {
        final end = input.indexOf('>', pos + 2);
        pos = end < 0 ? input.length : end + 1;
        continue;
      }

      if (pos + 1 < input.length && input[pos + 1] == '/') {
        final gt = input.indexOf('>', pos + 2);
        final name = gt < 0
            ? input.substring(pos + 2).trim()
            : input.substring(pos + 2, gt).trim();
        pos = gt < 0 ? input.length : gt + 1;
        if (closingTag == null || name == closingTag) {
          return;
        }
        return;
      }

      // Opening tag
      pos++; // skip '<'
      final tagName = _readName();
      if (tagName.isEmpty) {
        pos = math.min(input.length, pos + 1);
        continue;
      }

      final attrs = <String, String>{};
      var selfClosing = false;
      while (pos < input.length) {
        _skipWhitespace();
        if (pos >= input.length) break;
        if (input.startsWith('/>', pos)) {
          selfClosing = true;
          pos += 2;
          break;
        }
        if (input[pos] == '>') {
          pos++;
          break;
        }
        final attrName = _readAttrName();
        if (attrName.isEmpty) {
          pos++;
          continue;
        }
        _skipWhitespace();
        String attrVal = '';
        if (pos < input.length && input[pos] == '=') {
          pos++;
          _skipWhitespace();
          attrVal = _readAttrValue();
        }
        attrs[attrName] = _unescapeXml(attrVal);
      }

      final element = _XmlNode(tagName, attrs);
      parent.children.add(element);
      if (!selfClosing) {
        _parseChildren(element, tagName);
      }
    }
  }

  void _skipWhitespace() {
    while (pos < input.length) {
      final cu = input.codeUnitAt(pos);
      if (cu == 0x20 || cu == 0x09 || cu == 0x0A || cu == 0x0D) {
        pos++;
      } else {
        break;
      }
    }
  }

  String _readName() {
    final start = pos;
    while (pos < input.length) {
      final ch = input[pos];
      if (ch == ' ' ||
          ch == '\t' ||
          ch == '\n' ||
          ch == '\r' ||
          ch == '>' ||
          ch == '/') {
        break;
      }
      pos++;
    }
    return input.substring(start, pos);
  }

  String _readAttrName() {
    final start = pos;
    while (pos < input.length) {
      final ch = input[pos];
      if (ch == '=' ||
          ch == ' ' ||
          ch == '\t' ||
          ch == '\n' ||
          ch == '\r' ||
          ch == '>' ||
          ch == '/') {
        break;
      }
      pos++;
    }
    return input.substring(start, pos);
  }

  String _readAttrValue() {
    if (pos >= input.length) return '';
    final quote = input[pos];
    if (quote == '"' || quote == "'") {
      pos++;
      final end = input.indexOf(quote, pos);
      if (end < 0) {
        final rest = input.substring(pos);
        pos = input.length;
        return rest;
      }
      final val = input.substring(pos, end);
      pos = end + 1;
      return val;
    }
    final start = pos;
    while (pos < input.length &&
        input[pos] != ' ' &&
        input[pos] != '>' &&
        input[pos] != '/') {
      pos++;
    }
    return input.substring(start, pos);
  }

  static String _unescapeXml(String raw) {
    if (!raw.contains('&')) return raw;
    return raw.replaceAllMapped(
        RegExp(r'&(#x?[0-9a-fA-F]+|amp|lt|gt|quot|apos);'), (m) {
      final token = m[1]!;
      return switch (token) {
        'amp' => '&',
        'lt' => '<',
        'gt' => '>',
        'quot' => '"',
        'apos' => "'",
        _ when token.startsWith('#x') || token.startsWith('#X') =>
          String.fromCharCode(
            int.tryParse(token.substring(2), radix: 16) ?? 63,
          ),
        _ when token.startsWith('#') =>
          String.fromCharCode(int.tryParse(token.substring(1)) ?? 63),
        _ => m[0]!,
      };
    });
  }
}
