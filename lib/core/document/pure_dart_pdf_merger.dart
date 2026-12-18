import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../../domain/models/print_request.dart';
import 'document_pipeline_engine.dart';

/// Pure-Dart cross-platform PDF builder and structural multi-PDF merger.
///
/// Works offline on Android, iOS, desktop, and unit tests without requiring
/// external CLI binaries (`pdfunite`, `qpdf`, `magick`) or network access.
class PureDartPdfMerger {
  const PureDartPdfMerger._();

  /// Encodes an image file ([imagePath]) as a single-page standards-compliant PDF
  /// and writes it to [outputPdfPath].
  ///
  /// Returns true on success, or false if the image could not be decoded.
  static Future<bool> convertImageFileToPdf({
    required String imagePath,
    required String outputPdfPath,
  }) async {
    final file = File(imagePath);
    if (!await file.exists()) return false;
    final bytes = await file.readAsBytes();
    final pdfBytes = convertImageBytesToPdfBytes(bytes);
    if (pdfBytes == null) return false;

    final outFile = File(outputPdfPath);
    await outFile.parent.create(recursive: true);
    await outFile.writeAsBytes(pdfBytes, flush: true);
    return true;
  }

  /// Encodes raw image bytes (PNG, JPEG, WebP, BMP, GIF) into a single-page PDF.
  static Uint8List? convertImageBytesToPdfBytes(Uint8List imageBytes) {
    final decoded = img.decodeImage(imageBytes);
    if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
      return null;
    }

    var normalized = img.bakeOrientation(decoded);
    if (normalized.numChannels == 4 || normalized.hasPalette) {
      // Composite transparent pixels over crisp paper white before JPEG encoding.
      final whiteCanvas = img.Image(
        width: normalized.width,
        height: normalized.height,
        numChannels: 3,
      );
      img.fill(whiteCanvas, color: img.ColorRgb8(255, 255, 255));
      img.compositeImage(whiteCanvas, normalized);
      normalized = whiteCanvas;
    }

    final jpgBytes = Uint8List.fromList(img.encodeJpg(normalized, quality: 92));

    // Preserve aspect ratio with practical PDF point dimensions (capped around A4 max edge).
    double widthPt = normalized.width * 72.0 / 96.0;
    double heightPt = normalized.height * 72.0 / 96.0;
    final maxEdge = math.max(widthPt, heightPt);
    if (maxEdge > 842.0) {
      final scale = 842.0 / maxEdge;
      widthPt *= scale;
      heightPt *= scale;
    } else if (maxEdge < 144.0) {
      final scale = 144.0 / maxEdge;
      widthPt *= scale;
      heightPt *= scale;
    }

    return buildPdfFromJpegPages([
      (
        jpegBytes: jpgBytes,
        pixelWidth: normalized.width,
        pixelHeight: normalized.height,
        pageWidthPt: widthPt,
        pageHeightPt: heightPt,
      ),
    ]);
  }

  /// Builds a valid multi-page PDF directly from pre-encoded JPEG page streams.
  static Uint8List buildPdfFromJpegPages(
    List<
            ({
              Uint8List jpegBytes,
              int pixelWidth,
              int pixelHeight,
              double pageWidthPt,
              double pageHeightPt,
            })>
        pages,
  ) {
    if (pages.isEmpty) {
      throw ArgumentError.value(pages, 'pages', 'At least one page required');
    }

    final writer = _PdfBinaryWriter();
    writer.writeAscii('%PDF-1.4\n%\xE2\xE3\xCF\xD3\n');

    final offsets = <int>[0]; // object 0 is always free
    const catalogId = 1;
    const pagesRootId = 2;

    // Assign object IDs: each page takes 3 objects (Page, Image XObject, Contents)
    final pageIds = <int>[];
    var nextId = 3;
    for (var i = 0; i < pages.length; i++) {
      pageIds.add(nextId);
      nextId += 3;
    }

    // Reserve offset slots
    for (var i = 1; i < nextId; i++) {
      offsets.add(0);
    }

    // 1: Catalog
    offsets[catalogId] = writer.length;
    writer.writeAscii(
      '$catalogId 0 obj\n<< /Type /Catalog /Pages $pagesRootId 0 R >>\nendobj\n',
    );

    // 2: Pages Root
    offsets[pagesRootId] = writer.length;
    final kidsStr = pageIds.map((id) => '$id 0 R').join(' ');
    writer.writeAscii(
      '$pagesRootId 0 obj\n<< /Type /Pages /Kids [ $kidsStr ] /Count ${pages.length} >>\nendobj\n',
    );

    for (var i = 0; i < pages.length; i++) {
      final page = pages[i];
      final pageId = pageIds[i];
      final imageId = pageId + 1;
      final contentId = pageId + 2;

      final wStr = _formatDouble(page.pageWidthPt);
      final hStr = _formatDouble(page.pageHeightPt);
      final contentStream =
          ascii.encode('q\n$wStr 0 0 $hStr 0 0 cm\n/Im0 Do\nQ\n');

      // Page dictionary
      offsets[pageId] = writer.length;
      writer.writeAscii(
        '$pageId 0 obj\n'
        '<< /Type /Page /Parent $pagesRootId 0 R '
        '/MediaBox [ 0 0 $wStr $hStr ] '
        '/Resources << /XObject << /Im0 $imageId 0 R >> >> '
        '/Contents $contentId 0 R >>\n'
        'endobj\n',
      );

      // Image XObject stream
      offsets[imageId] = writer.length;
      writer.writeAscii(
        '$imageId 0 obj\n'
        '<< /Type /XObject /Subtype /Image '
        '/Width ${page.pixelWidth} /Height ${page.pixelHeight} '
        '/ColorSpace /DeviceRGB /BitsPerComponent 8 '
        '/Filter /DCTDecode /Length ${page.jpegBytes.length} >>\n'
        'stream\n',
      );
      writer.writeBytes(page.jpegBytes);
      writer.writeAscii('\nendstream\nendobj\n');

      // Content stream
      offsets[contentId] = writer.length;
      writer.writeAscii(
        '$contentId 0 obj\n<< /Length ${contentStream.length} >>\nstream\n',
      );
      writer.writeBytes(contentStream);
      writer.writeAscii('\nendstream\nendobj\n');
    }

    _writeXrefAndTrailer(writer, offsets, catalogId);
    return writer.toBytes();
  }

  /// Structurally merges multiple PDF files in order into [outputPdfPath].
  ///
  /// Preserves vector text, fonts, annotations, per-page MediaBox/orientation,
  /// and compressed streams cleanly with a unified page tree. Returns the total
  /// merged page count.
  static Future<int> mergePdfFiles({
    required List<String> pdfPaths,
    required String outputPdfPath,
  }) async {
    if (pdfPaths.isEmpty) {
      throw ArgumentError('At least one PDF path is required for merging');
    }

    final inputBytesList = <Uint8List>[];
    for (final path in pdfPaths) {
      final file = File(path);
      if (!await file.exists()) {
        throw FileSystemException('Input PDF not found', path);
      }
      inputBytesList.add(await file.readAsBytes());
    }

    final result = mergePdfByteLists(inputBytesList);
    final outFile = File(outputPdfPath);
    await outFile.parent.create(recursive: true);
    await outFile.writeAsBytes(result.bytes, flush: true);
    return result.pageCount;
  }

  /// Merges multiple in-memory PDF documents structurally and returns the
  /// resulting PDF bytes and verified total page count.
  static ({Uint8List bytes, int pageCount}) mergePdfByteLists(
    List<Uint8List> documents,
  ) {
    if (documents.isEmpty) {
      throw ArgumentError('At least one PDF document is required');
    }

    final writer = _PdfBinaryWriter();
    writer.writeAscii('%PDF-1.4\n%\xE2\xE3\xCF\xD3\n');

    final offsets = <int>[0];
    const catalogId = 1;
    const pagesRootId = 2;

    // Placeholder offsets for Catalog (1) and Pages Root (2) written after merging kids
    // Wait: writing Pages Root & Catalog after knowing all page IDs only requires reserving
    // IDs 1 and 2, OR emitting Catalog & Pages Root at fixed IDs after collecting objects?
    // Emitting objects in any order is valid PDF, as long as xref offsets match object IDs!
    offsets.add(0); // id 1 -> Catalog
    offsets.add(0); // id 2 -> Pages Root
    var nextObjId = 3;
    final mergedPageIds = <int>[];

    for (final docBytes in documents) {
      final parsed = _ParsedPdfDocument.parse(docBytes);
      final pages = parsed.collectLeafPages();
      if (pages.isEmpty) {
        throw const FormatException(
            'PDF document contains zero readable pages');
      }

      // Map old object number -> newly allocated object number within this source PDF.
      // Keeping one map per source PDF preserves intra-document shared fonts/resources.
      final remappedIds = <int, int>{};

      // Pre-assign IDs for all leaf pages so internal GoTo/Dest references resolve cleanly.
      final newPageIdsForDoc = <int>[];
      for (final page in pages) {
        final newId = nextObjId++;
        offsets.add(0);
        if (page.originalObjNum != null) {
          remappedIds[page.originalObjNum!] = newId;
        }
        newPageIdsForDoc.add(newId);
        mergedPageIds.add(newId);
      }

      for (var i = 0; i < pages.length; i++) {
        final page = pages[i];
        final newPageId = newPageIdsForDoc[i];
        final pendingQueue = <_PdfRawObject>[];

        // Rewrite leaf page dictionary with unified /Parent and inherited attributes.
        final clonedPageDict = _clonePageDict(
          page: page,
          newPagesRootRef: const _PdfRef(pagesRootId, 0),
          parsed: parsed,
          remappedIds: remappedIds,
          offsets: offsets,
          allocateId: () => nextObjId++,
          pendingQueue: pendingQueue,
        );

        // Write Page object
        offsets[newPageId] = writer.length;
        writer.writeAscii('$newPageId 0 obj\n');
        _serializePdfValue(clonedPageDict, writer);
        writer.writeAscii('\nendobj\n');

        // Breadth-first write all referenced indirect objects for this page
        var queueIndex = 0;
        while (queueIndex < pendingQueue.length) {
          final obj = pendingQueue[queueIndex++];
          final assignedId = obj.assignedNewId;
          final rewrittenVal = _rewriteRefs(
            obj.value,
            parsed: parsed,
            remappedIds: remappedIds,
            offsets: offsets,
            allocateId: () => nextObjId++,
            pendingQueue: pendingQueue,
          );

          offsets[assignedId] = writer.length;
          writer.writeAscii('$assignedId 0 obj\n');
          if (obj.streamBytes != null && rewrittenVal is _PdfDict) {
            final streamDict =
                Map<String, _PdfValue>.from(rewrittenVal.entries);
            streamDict['Length'] = _PdfInt(obj.streamBytes!.length);
            _serializePdfValue(_PdfDict(streamDict), writer);
            writer.writeAscii('\nstream\n');
            writer.writeBytes(obj.streamBytes!);
            writer.writeAscii('\nendstream');
          } else {
            _serializePdfValue(rewrittenVal, writer);
          }
          writer.writeAscii('\nendobj\n');
        }
      }
    }

    // Write Catalog (obj 1)
    offsets[catalogId] = writer.length;
    writer.writeAscii(
      '$catalogId 0 obj\n<< /Type /Catalog /Pages $pagesRootId 0 R >>\nendobj\n',
    );

    // Write unified Pages Root (obj 2)
    offsets[pagesRootId] = writer.length;
    final kidsStr = mergedPageIds.map((id) => '$id 0 R').join(' ');
    writer.writeAscii(
      '$pagesRootId 0 obj\n<< /Type /Pages /Kids [ $kidsStr ] /Count ${mergedPageIds.length} >>\nendobj\n',
    );

    _writeXrefAndTrailer(writer, offsets, catalogId);
    return (bytes: writer.toBytes(), pageCount: mergedPageIds.length);
  }

  /// Counts pages in a PDF purely in Dart (useful for verification when
  /// external tools like `pdfinfo` or native `pdfx` are absent in tests).
  static int countPages(Uint8List pdfBytes) {
    final parsed = _ParsedPdfDocument.parse(pdfBytes);
    return parsed.collectLeafPages().length;
  }

  /// Inspects effective visual dimensions (in points, after applying `/Rotate`)
  /// for every page in [pdfBytes].
  static List<({double widthPt, double heightPt, int rotateDeg})>
      inspectPageGeometries(Uint8List pdfBytes) {
    final parsed = _ParsedPdfDocument.parse(pdfBytes);
    final pages = parsed.collectLeafPages();
    return [
      for (final page in pages) _resolvePageGeometry(page, parsed),
    ];
  }

  /// Returns true if the PDF contains mixed Portrait and Landscape pages,
  /// or returns the resolved orientation list per 1-based page.
  static Future<List<({double width, double height})>>
      inspectPageGeometriesFromFile(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) return const [];
    try {
      final bytes = await file.readAsBytes();
      return inspectPageGeometries(bytes)
          .map((g) => (width: g.widthPt, height: g.heightPt))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// Rebuilds [pdfBytes] according to [settings] (page selection/range,
  /// forced Portrait/Landscape or Auto per-page orientation, paper size,
  /// margins, and scaling) so saved/exported PDFs match the preview and printout.
  static Uint8List transformPdfBytes(
    Uint8List pdfBytes,
    PrintSettings settings,
  ) {
    final parsed = _ParsedPdfDocument.parse(pdfBytes);
    final allPages = parsed.collectLeafPages();
    if (allPages.isEmpty) {
      throw const FormatException('PDF document contains zero readable pages');
    }

    const pipeline = DocumentPipelineEngine();
    final selectedPageNumbers = pipeline.filterPagesByMode(
      mode: settings.pageSelectionMode,
      totalPages: allPages.length,
      customRange: settings.customPageRange,
    );
    final targetNumbers = selectedPageNumbers.isNotEmpty
        ? selectedPageNumbers
        : [for (var i = 1; i <= allPages.length; i++) i];

    final writer = _PdfBinaryWriter();
    writer.writeAscii('%PDF-1.4\n%\xE2\xE3\xCF\xD3\n');

    final offsets = <int>[0, 0, 0]; // 1: Catalog, 2: Pages Root
    const catalogId = 1;
    const pagesRootId = 2;
    var nextObjId = 3;

    final remappedIds = <int, int>{};
    final outPageIds = <int>[];
    final preAssignedPageIds = <int, int>{};

    // Pre-assign IDs for selected unique source pages so internal links resolve.
    for (final pageNum in targetNumbers) {
      final page = allPages[pageNum - 1];
      final newId = nextObjId++;
      offsets.add(0);
      outPageIds.add(newId);
      if (page.originalObjNum != null) {
        remappedIds.putIfAbsent(page.originalObjNum!, () => newId);
      }
      preAssignedPageIds[outPageIds.length - 1] = newId;
    }

    const ptPerMm = 72.0 / 25.4;
    final paperDims = PaperDimensions.fromPaperSize(settings.paperSize);
    final basePaperW = paperDims.widthMm * ptPerMm;
    final basePaperH = paperDims.heightMm * ptPerMm;

    final marginsMm = (settings.scalingMode == ScalingMode.fillPage &&
            settings.marginMode == MarginMode.standard)
        ? (top: 0.0, right: 0.0, bottom: 0.0, left: 0.0)
        : settings.resolvedMarginsMm;

    for (var i = 0; i < targetNumbers.length; i++) {
      final pageNum = targetNumbers[i];
      final page = allPages[pageNum - 1];
      final newPageId = preAssignedPageIds[i]!;
      final pendingQueue = <_PdfRawObject>[];

      final boxInfo = _resolvePageBoxAndRotate(page, parsed);
      final srcW = math.max(1.0, boxInfo.visualWidth);
      final srcH = math.max(1.0, boxInfo.visualHeight);

      final bool isTargetLandscape = switch (settings.orientation) {
        PrintOrientation.portrait => false,
        PrintOrientation.landscape => true,
        PrintOrientation.auto => srcW > srcH + 1.0,
      };

      final targetW = isTargetLandscape
          ? math.max(basePaperW, basePaperH)
          : math.min(basePaperW, basePaperH);
      final targetH = isTargetLandscape
          ? math.min(basePaperW, basePaperH)
          : math.max(basePaperW, basePaperH);

      final padLeft = (marginsMm.left * ptPerMm).clamp(0.0, targetW * 0.4);
      final padRight = (marginsMm.right * ptPerMm).clamp(0.0, targetW * 0.4);
      final padTop = (marginsMm.top * ptPerMm).clamp(0.0, targetH * 0.4);
      final padBottom = (marginsMm.bottom * ptPerMm).clamp(0.0, targetH * 0.4);

      final boxX = padLeft;
      final boxY = padBottom;
      final boxW = math.max(10.0, targetW - padLeft - padRight);
      final boxH = math.max(10.0, targetH - padTop - padBottom);

      final double scale = switch (settings.scalingMode) {
        ScalingMode.fitPrintableArea => math.min(boxW / srcW, boxH / srcH),
        ScalingMode.fillPage => math.max(boxW / srcW, boxH / srcH),
        ScalingMode.originalSize => 1.0,
        ScalingMode.fitWidth => boxW / srcW,
        ScalingMode.fitHeight => boxH / srcH,
      };

      final drawW = srcW * scale;
      final drawH = srcH * scale;
      final tx = boxX + (boxW - drawW) / 2.0;
      final ty = boxY + (boxH - drawH) / 2.0;

      // Normalize source MediaBox + /Rotate into (0, 0)..(srcW, srcH), then scale & center.
      final [na, nb, nc, nd, ne, nf] = _normalizationMatrix(boxInfo);
      final ma = na * scale;
      final mb = nb * scale;
      final mc = nc * scale;
      final md = nd * scale;
      final me = ne * scale + tx;
      final mf = nf * scale + ty;

      // Allocate wrapper content prefix/suffix streams cleanly.
      final prefixId = nextObjId++;
      offsets.add(0);
      final suffixId = nextObjId++;
      offsets.add(0);

      final prefixAscii =
          'q\n${_formatDouble(boxX)} ${_formatDouble(boxY)} ${_formatDouble(boxW)} ${_formatDouble(boxH)} re W n\n'
          '${_formatMatrixNum(ma)} ${_formatMatrixNum(mb)} ${_formatMatrixNum(mc)} ${_formatMatrixNum(md)} '
          '${_formatDouble(me)} ${_formatDouble(mf)} cm\n';
      final prefixBytes = Uint8List.fromList(ascii.encode(prefixAscii));
      final suffixBytes = Uint8List.fromList(ascii.encode('\nQ\n'));

      offsets[prefixId] = writer.length;
      writer.writeAscii(
          '$prefixId 0 obj\n<< /Length ${prefixBytes.length} >>\nstream\n');
      writer.writeBytes(prefixBytes);
      writer.writeAscii('\nendstream\nendobj\n');

      offsets[suffixId] = writer.length;
      writer.writeAscii(
          '$suffixId 0 obj\n<< /Length ${suffixBytes.length} >>\nstream\n');
      writer.writeBytes(suffixBytes);
      writer.writeAscii('\nendstream\nendobj\n');

      final clonedPageDict = _clonePageDict(
        page: page,
        newPagesRootRef: const _PdfRef(pagesRootId, 0),
        parsed: parsed,
        remappedIds: remappedIds,
        offsets: offsets,
        allocateId: () => nextObjId++,
        pendingQueue: pendingQueue,
      );

      final entries = Map<String, _PdfValue>.from(clonedPageDict.entries);
      entries['MediaBox'] = _PdfArray([
        const _PdfInt(0),
        const _PdfInt(0),
        _PdfReal(_formatDouble(targetW)),
        _PdfReal(_formatDouble(targetH)),
      ]);
      entries.remove('CropBox');
      entries.remove('Rotate');

      final origContents = entries['Contents'];
      final wrappedContents = <_PdfValue>[_PdfRef(prefixId, 0)];
      if (origContents is _PdfRef) {
        wrappedContents.add(origContents);
      } else if (origContents is _PdfArray) {
        wrappedContents.addAll(origContents.items);
      }
      wrappedContents.add(_PdfRef(suffixId, 0));
      entries['Contents'] = _PdfArray(wrappedContents);

      offsets[newPageId] = writer.length;
      writer.writeAscii('$newPageId 0 obj\n');
      _serializePdfValue(_PdfDict(entries), writer);
      writer.writeAscii('\nendobj\n');

      var queueIndex = 0;
      while (queueIndex < pendingQueue.length) {
        final obj = pendingQueue[queueIndex++];
        final assignedId = obj.assignedNewId;
        final rewrittenVal = _rewriteRefs(
          obj.value,
          parsed: parsed,
          remappedIds: remappedIds,
          offsets: offsets,
          allocateId: () => nextObjId++,
          pendingQueue: pendingQueue,
        );

        offsets[assignedId] = writer.length;
        writer.writeAscii('$assignedId 0 obj\n');
        if (obj.streamBytes != null && rewrittenVal is _PdfDict) {
          final streamDict = Map<String, _PdfValue>.from(rewrittenVal.entries);
          streamDict['Length'] = _PdfInt(obj.streamBytes!.length);
          _serializePdfValue(_PdfDict(streamDict), writer);
          writer.writeAscii('\nstream\n');
          writer.writeBytes(obj.streamBytes!);
          writer.writeAscii('\nendstream');
        } else {
          _serializePdfValue(rewrittenVal, writer);
        }
        writer.writeAscii('\nendobj\n');
      }
    }

    offsets[catalogId] = writer.length;
    writer.writeAscii(
      '$catalogId 0 obj\n<< /Type /Catalog /Pages $pagesRootId 0 R >>\nendobj\n',
    );

    offsets[pagesRootId] = writer.length;
    final kidsStr = outPageIds.map((id) => '$id 0 R').join(' ');
    writer.writeAscii(
      '$pagesRootId 0 obj\n<< /Type /Pages /Kids [ $kidsStr ] /Count ${outPageIds.length} >>\nendobj\n',
    );

    _writeXrefAndTrailer(writer, offsets, catalogId);
    return writer.toBytes();
  }

  static ({double widthPt, double heightPt, int rotateDeg})
      _resolvePageGeometry(
    _ExtractedPage page,
    _ParsedPdfDocument parsed,
  ) {
    final box = _resolvePageBoxAndRotate(page, parsed);
    return (
      widthPt: box.visualWidth,
      heightPt: box.visualHeight,
      rotateDeg: box.rotateDeg,
    );
  }

  static ({
    double llx,
    double lly,
    double urx,
    double ury,
    int rotateDeg,
    double visualWidth,
    double visualHeight,
  }) _resolvePageBoxAndRotate(
    _ExtractedPage page,
    _ParsedPdfDocument parsed,
  ) {
    _PdfValue? resolveVal(_PdfValue? v) {
      if (v is _PdfRef) return parsed.readObject(v.objNum)?.value;
      return v;
    }

    final rawBox = resolveVal(page.dict.entries['CropBox']) ??
        resolveVal(page.inherited['CropBox']) ??
        resolveVal(page.dict.entries['MediaBox']) ??
        resolveVal(page.inherited['MediaBox']);

    var llx = 0.0;
    var lly = 0.0;
    var urx = 595.28;
    var ury = 841.89;

    if (rawBox is _PdfArray && rawBox.items.length >= 4) {
      double numAt(int idx, double fallback) {
        final item = rawBox.items[idx];
        if (item is _PdfInt) return item.value.toDouble();
        if (item is _PdfReal) return double.tryParse(item.raw) ?? fallback;
        return fallback;
      }

      final x0 = numAt(0, 0.0);
      final y0 = numAt(1, 0.0);
      final x1 = numAt(2, 595.28);
      final y1 = numAt(3, 841.89);
      llx = math.min(x0, x1);
      lly = math.min(y0, y1);
      urx = math.max(x0, x1);
      ury = math.max(y0, y1);
    }

    final rawRot = resolveVal(page.dict.entries['Rotate']) ??
        resolveVal(page.inherited['Rotate']);
    var rot = 0;
    if (rawRot is _PdfInt) {
      rot = ((rawRot.value % 360) + 360) % 360;
    }

    final rawW = (urx - llx).abs();
    final rawH = (ury - lly).abs();
    final swapped = rot == 90 || rot == 270;
    return (
      llx: llx,
      lly: lly,
      urx: urx,
      ury: ury,
      rotateDeg: rot,
      visualWidth: swapped ? rawH : rawW,
      visualHeight: swapped ? rawW : rawH,
    );
  }

  static List<double> _normalizationMatrix(
    ({
      double llx,
      double lly,
      double urx,
      double ury,
      int rotateDeg,
      double visualWidth,
      double visualHeight,
    }) box,
  ) {
    return switch (box.rotateDeg) {
      90 => [0.0, -1.0, 1.0, 0.0, -box.lly, box.urx],
      180 => [-1.0, 0.0, 0.0, -1.0, box.urx, box.ury],
      270 => [0.0, 1.0, -1.0, 0.0, box.ury, -box.llx],
      _ => [1.0, 0.0, 0.0, 1.0, -box.llx, -box.lly],
    };
  }

  static String _formatMatrixNum(double val) {
    if ((val - val.roundToDouble()).abs() < 0.0001) {
      return val.round().toString();
    }
    return val.toStringAsFixed(5);
  }

  static _PdfDict _clonePageDict({
    required _ExtractedPage page,
    required _PdfRef newPagesRootRef,
    required _ParsedPdfDocument parsed,
    required Map<int, int> remappedIds,
    required List<int> offsets,
    required int Function() allocateId,
    required List<_PdfRawObject> pendingQueue,
  }) {
    final entries = <String, _PdfValue>{};
    for (final entry in page.dict.entries.entries) {
      // Skip structural back-pointers that would pull in the source Pages tree.
      if (entry.key == 'Parent' ||
          entry.key == 'StructParents' ||
          entry.key == 'B') {
        continue;
      }
      entries[entry.key] = _rewriteRefs(
        entry.value,
        parsed: parsed,
        remappedIds: remappedIds,
        offsets: offsets,
        allocateId: allocateId,
        pendingQueue: pendingQueue,
      );
    }

    entries['Type'] = const _PdfName('/Page');
    entries['Parent'] = newPagesRootRef;

    // Apply inherited page attributes if the leaf Page lacked them.
    for (final inheritedKey in const [
      'Resources',
      'MediaBox',
      'CropBox',
      'Rotate',
    ]) {
      if (!entries.containsKey(inheritedKey) &&
          page.inherited.containsKey(inheritedKey)) {
        entries[inheritedKey] = _rewriteRefs(
          page.inherited[inheritedKey]!,
          parsed: parsed,
          remappedIds: remappedIds,
          offsets: offsets,
          allocateId: allocateId,
          pendingQueue: pendingQueue,
        );
      }
    }

    return _PdfDict(entries);
  }

  static _PdfValue _rewriteRefs(
    _PdfValue value, {
    required _ParsedPdfDocument parsed,
    required Map<int, int> remappedIds,
    required List<int> offsets,
    required int Function() allocateId,
    required List<_PdfRawObject> pendingQueue,
  }) {
    if (value is _PdfRef) {
      final existing = remappedIds[value.objNum];
      if (existing != null) {
        return _PdfRef(existing, 0);
      }

      final rawObj = parsed.readObject(value.objNum);
      if (rawObj == null) {
        return const _PdfNull();
      }

      // Guard against pulling in source Document Catalog, Pages tree, XRef, or ObjStm.
      if (rawObj.value is _PdfDict) {
        final dict = rawObj.value as _PdfDict;
        final typeVal = dict.entries['Type'];
        if (typeVal is _PdfName) {
          final t = typeVal.raw;
          if (t == '/Catalog' ||
              t == '/Pages' ||
              t == '/XRef' ||
              t == '/ObjStm') {
            return const _PdfNull();
          }
        }
      }

      final newId = allocateId();
      offsets.add(0);
      remappedIds[value.objNum] = newId;
      pendingQueue.add(rawObj.withNewId(newId));
      return _PdfRef(newId, 0);
    }

    if (value is _PdfArray) {
      return _PdfArray([
        for (final item in value.items)
          _rewriteRefs(
            item,
            parsed: parsed,
            remappedIds: remappedIds,
            offsets: offsets,
            allocateId: allocateId,
            pendingQueue: pendingQueue,
          ),
      ]);
    }

    if (value is _PdfDict) {
      final out = <String, _PdfValue>{};
      for (final entry in value.entries.entries) {
        // Avoid following StructTreeRoot / ParentTree if present inside subdicts
        if (entry.key == 'ParentTree' || entry.key == 'StructTreeRoot') {
          continue;
        }
        out[entry.key] = _rewriteRefs(
          entry.value,
          parsed: parsed,
          remappedIds: remappedIds,
          offsets: offsets,
          allocateId: allocateId,
          pendingQueue: pendingQueue,
        );
      }
      return _PdfDict(out);
    }

    return value;
  }

  static void _serializePdfValue(_PdfValue value, _PdfBinaryWriter writer) {
    if (value is _PdfNull) {
      writer.writeAscii('null');
    } else if (value is _PdfBool) {
      writer.writeAscii(value.value ? 'true' : 'false');
    } else if (value is _PdfInt) {
      writer.writeAscii('${value.value}');
    } else if (value is _PdfReal) {
      writer.writeAscii(value.raw);
    } else if (value is _PdfName) {
      writer.writeAscii(value.raw);
    } else if (value is _PdfLiteralString) {
      writer.writeBytes(value.rawBytes);
    } else if (value is _PdfHexString) {
      writer.writeAscii(value.raw);
    } else if (value is _PdfRef) {
      writer.writeAscii('${value.objNum} ${value.genNum} R');
    } else if (value is _PdfArray) {
      writer.writeAscii('[ ');
      for (var i = 0; i < value.items.length; i++) {
        if (i > 0) writer.writeAscii(' ');
        _serializePdfValue(value.items[i], writer);
      }
      writer.writeAscii(' ]');
    } else if (value is _PdfDict) {
      writer.writeAscii('<< ');
      for (final entry in value.entries.entries) {
        writer.writeAscii('/${entry.key} ');
        _serializePdfValue(entry.value, writer);
        writer.writeAscii(' ');
      }
      writer.writeAscii('>>');
    }
  }

  static void _writeXrefAndTrailer(
    _PdfBinaryWriter writer,
    List<int> offsets,
    int catalogId,
  ) {
    final xrefOffset = writer.length;
    writer.writeAscii('xref\n');
    writer.writeAscii('0 ${offsets.length}\n');
    writer.writeAscii('0000000000 65535 f \n');
    for (var i = 1; i < offsets.length; i++) {
      final padded = offsets[i].toString().padLeft(10, '0');
      writer.writeAscii('$padded 00000 n \n');
    }
    writer.writeAscii(
      'trailer\n<< /Size ${offsets.length} /Root $catalogId 0 R >>\n'
      'startxref\n$xrefOffset\n%%EOF\n',
    );
  }

  static String _formatDouble(double val) {
    if ((val - val.roundToDouble()).abs() < 0.001) {
      return val.round().toString();
    }
    return val.toStringAsFixed(2);
  }
}

class _PdfBinaryWriter {
  final BytesBuilder _builder = BytesBuilder(copy: false);

  int get length => _builder.length;

  void writeAscii(String s) {
    final units = s.codeUnits;
    final out = Uint8List(units.length);
    for (var i = 0; i < units.length; i++) {
      out[i] = units[i] & 0xFF;
    }
    _builder.add(out);
  }

  void writeBytes(Uint8List bytes) => _builder.add(bytes);

  Uint8List toBytes() => _builder.toBytes();
}

sealed class _PdfValue {
  const _PdfValue();
}

final class _PdfNull extends _PdfValue {
  const _PdfNull();
}

final class _PdfBool extends _PdfValue {
  const _PdfBool(this.value);
  final bool value;
}

final class _PdfInt extends _PdfValue {
  const _PdfInt(this.value);
  final int value;
}

final class _PdfReal extends _PdfValue {
  const _PdfReal(this.raw);
  final String raw;
}

final class _PdfName extends _PdfValue {
  const _PdfName(this.raw);
  final String raw;
  String get name => raw.startsWith('/') ? raw.substring(1) : raw;
}

final class _PdfLiteralString extends _PdfValue {
  const _PdfLiteralString(this.rawBytes);
  final Uint8List rawBytes; // includes leading '(' and trailing ')'
}

final class _PdfHexString extends _PdfValue {
  const _PdfHexString(this.raw);
  final String raw;
}

final class _PdfRef extends _PdfValue {
  const _PdfRef(this.objNum, this.genNum);
  final int objNum;
  final int genNum;
}

final class _PdfArray extends _PdfValue {
  const _PdfArray(this.items);
  final List<_PdfValue> items;
}

final class _PdfDict extends _PdfValue {
  const _PdfDict(this.entries);
  final Map<String, _PdfValue> entries;
}

class _PdfRawObject {
  const _PdfRawObject({
    required this.objNum,
    required this.value,
    this.streamBytes,
    this.assignedNewId = 0,
  });

  final int objNum;
  final _PdfValue value;
  final Uint8List? streamBytes;
  final int assignedNewId;

  _PdfRawObject withNewId(int newId) => _PdfRawObject(
        objNum: objNum,
        value: value,
        streamBytes: streamBytes,
        assignedNewId: newId,
      );
}

class _ExtractedPage {
  const _ExtractedPage({
    required this.dict,
    required this.inherited,
    this.originalObjNum,
  });

  final _PdfDict dict;
  final Map<String, _PdfValue> inherited;
  final int? originalObjNum;
}

class _ParsedPdfDocument {
  _ParsedPdfDocument(this.bytes);

  final Uint8List bytes;
  final Map<int, int> _objectOffsets = {};
  final Map<int, ({int stmObjNum, int indexInStm})> _compressedObjs = {};
  final Set<int> _seenXrefObjNums = {};
  final Map<int, Map<int, _PdfRawObject>> _objStmCache = {};
  final Map<int, _PdfRawObject> _decodedCache = {};
  _PdfRef? _rootRef;

  static _ParsedPdfDocument parse(Uint8List bytes) {
    final doc = _ParsedPdfDocument(bytes);
    doc._parseXrefChain();
    if (doc._rootRef == null) {
      doc._scanObjectsFallback();
    }
    if (doc._rootRef == null) {
      throw const FormatException('Unable to locate PDF Catalog /Root');
    }
    return doc;
  }

  void _parseXrefChain() {
    final startXrefOffset = _findStartXrefOffset();
    if (startXrefOffset == null ||
        startXrefOffset < 0 ||
        startXrefOffset >= bytes.length) {
      return;
    }

    final visitedXref = <int>{};
    var currentOffset = startXrefOffset;
    while (visitedXref.add(currentOffset) &&
        currentOffset >= 0 &&
        currentOffset < bytes.length) {
      final reader = _PdfReader(bytes, currentOffset)
        ..skipWhitespaceAndComments();
      if (reader.startsWithAscii('xref')) {
        reader.pos += 4;
        final trailerDict = _parseClassicXrefSection(reader);
        if (trailerDict != null) {
          _checkNotEncrypted(trailerDict);
          final rootVal = trailerDict.entries['Root'];
          if (_rootRef == null && rootVal is _PdfRef) {
            _rootRef = rootVal;
          }
          final prevVal = trailerDict.entries['Prev'];
          if (prevVal is _PdfInt) {
            currentOffset = prevVal.value;
            continue;
          }
        }
        break;
      } else {
        // Possible PDF 1.5+ Cross-Reference Stream object
        final xrefObj = _readIndirectObjectAt(currentOffset);
        if (xrefObj == null || xrefObj.value is! _PdfDict) break;
        final dict = xrefObj.value as _PdfDict;
        final typeVal = dict.entries['Type'];
        if (typeVal is! _PdfName || typeVal.raw != '/XRef') break;

        _checkNotEncrypted(dict);
        final rootVal = dict.entries['Root'];
        if (_rootRef == null && rootVal is _PdfRef) {
          _rootRef = rootVal;
        }
        _parseXrefStreamEntries(dict, xrefObj.streamBytes);
        final prevVal = dict.entries['Prev'];
        if (prevVal is _PdfInt) {
          currentOffset = prevVal.value;
          continue;
        }
        break;
      }
    }
  }

  void _checkNotEncrypted(_PdfDict trailerOrXref) {
    final enc = trailerOrXref.entries['Encrypt'];
    if (enc != null && enc is! _PdfNull) {
      throw UnsupportedError(
        'Encrypted or password-protected PDF documents cannot be merged directly.',
      );
    }
  }

  int? _findStartXrefOffset() {
    final scanStart = math.max(0, bytes.length - 4096);
    final tail = String.fromCharCodes(bytes.sublist(scanStart));
    final idx = tail.lastIndexOf('startxref');
    if (idx < 0) return null;
    final after = tail.substring(idx + 'startxref'.length).trimLeft();
    final match = RegExp(r'^(\d+)').firstMatch(after);
    if (match == null) return null;
    return int.tryParse(match.group(1)!);
  }

  _PdfDict? _parseClassicXrefSection(_PdfReader reader) {
    while (!reader.isEof) {
      reader.skipWhitespaceAndComments();
      if (reader.startsWithAscii('trailer')) {
        reader.pos += 'trailer'.length;
        reader.skipWhitespaceAndComments();
        final trailerVal = _readValue(reader);
        return trailerVal is _PdfDict ? trailerVal : null;
      }

      final startNum = reader.readInt();
      final count = reader.readInt();
      if (startNum == null || count == null) break;

      for (var i = 0; i < count; i++) {
        reader.skipWhitespaceAndComments();
        final off = reader.readInt();
        final gen = reader.readInt();
        reader.skipWhitespaceAndComments();
        if (reader.isEof) break;
        final flag = bytes[reader.pos++];
        if (off != null && gen != null && _seenXrefObjNums.add(startNum + i)) {
          if (flag == 0x6E /* 'n' */) {
            _objectOffsets[startNum + i] = off;
          }
        }
      }
    }
    return null;
  }

  void _parseXrefStreamEntries(_PdfDict dict, Uint8List? rawStream) {
    if (rawStream == null) return;
    final decoded = _decodeStreamIfNeeded(dict, rawStream);
    final wVal = dict.entries['W'];
    final sizeVal = dict.entries['Size'];
    if (wVal is! _PdfArray || wVal.items.length < 3 || sizeVal is! _PdfInt) {
      return;
    }

    final w0 = (wVal.items[0] as _PdfInt).value;
    final w1 = (wVal.items[1] as _PdfInt).value;
    final w2 = (wVal.items[2] as _PdfInt).value;
    final entryStride = w0 + w1 + w2;
    if (entryStride <= 0) return;

    final ranges = <(int, int)>[];
    final indexVal = dict.entries['Index'];
    if (indexVal is _PdfArray && indexVal.items.length >= 2) {
      for (var i = 0; i + 1 < indexVal.items.length; i += 2) {
        final s = indexVal.items[i];
        final c = indexVal.items[i + 1];
        if (s is _PdfInt && c is _PdfInt) {
          ranges.add((s.value, c.value));
        }
      }
    } else {
      ranges.add((0, sizeVal.value));
    }

    var cursor = 0;
    for (final (startObj, count) in ranges) {
      for (var i = 0; i < count; i++) {
        if (cursor + entryStride > decoded.length) return;
        final type = w0 == 0 ? 1 : _readBigEndianInt(decoded, cursor, w0);
        final field2 = _readBigEndianInt(decoded, cursor + w0, w1);
        final field3 = _readBigEndianInt(decoded, cursor + w0 + w1, w2);
        cursor += entryStride;

        final objNum = startObj + i;
        if (!_seenXrefObjNums.add(objNum)) {
          continue;
        }
        if (type == 1) {
          _objectOffsets[objNum] = field2;
        } else if (type == 2) {
          _compressedObjs[objNum] = (stmObjNum: field2, indexInStm: field3);
        }
      }
    }
  }

  static int _readBigEndianInt(Uint8List data, int offset, int width) {
    var acc = 0;
    for (var i = 0; i < width; i++) {
      acc = (acc << 8) | data[offset + i];
    }
    return acc;
  }

  void _scanObjectsFallback() {
    // Fallback scanner for linearized or incrementally appended PDFs without intact xref.
    final text = String.fromCharCodes(bytes);
    final objPattern = RegExp(r'(?:^|[\r\n])\s*(\d+)\s+\d+\s+obj\b');
    for (final match in objPattern.allMatches(text)) {
      final objNum = int.tryParse(match.group(1)!);
      if (objNum == null) continue;
      // Offset points at the digits of objNum
      final digitIdx = text.indexOf(match.group(1)!, match.start);
      if (digitIdx >= 0) {
        _objectOffsets[objNum] = digitIdx;
      }
    }

    // Find Catalog object as root
    for (final entry in _objectOffsets.entries) {
      final obj = _readIndirectObjectAt(entry.value);
      if (obj?.value is _PdfDict) {
        final dict = obj!.value as _PdfDict;
        final typeVal = dict.entries['Type'];
        if (typeVal is _PdfName && typeVal.raw == '/Catalog') {
          _rootRef = _PdfRef(obj.objNum, 0);
        }
      }
    }
  }

  _PdfRawObject? readObject(int objNum) {
    final cached = _decodedCache[objNum];
    if (cached != null) return cached;

    final offset = _objectOffsets[objNum];
    if (offset != null) {
      final obj = _readIndirectObjectAt(offset);
      if (obj != null) {
        _decodedCache[objNum] = obj;
        return obj;
      }
    }

    final comp = _compressedObjs[objNum];
    if (comp != null) {
      final stmMap = _loadObjectStream(comp.stmObjNum);
      final obj = stmMap[objNum];
      if (obj != null) {
        _decodedCache[objNum] = obj;
        return obj;
      }
    }
    return null;
  }

  Map<int, _PdfRawObject> _loadObjectStream(int stmObjNum) {
    final existing = _objStmCache[stmObjNum];
    if (existing != null) return existing;

    final out = <int, _PdfRawObject>{};
    _objStmCache[stmObjNum] = out;

    final stmOffset = _objectOffsets[stmObjNum];
    if (stmOffset == null) return out;
    final stmObj = _readIndirectObjectAt(stmOffset);
    if (stmObj == null ||
        stmObj.value is! _PdfDict ||
        stmObj.streamBytes == null) {
      return out;
    }

    final dict = stmObj.value as _PdfDict;
    final nVal = dict.entries['N'];
    final firstVal = dict.entries['First'];
    if (nVal is! _PdfInt || firstVal is! _PdfInt) return out;

    final decoded = _decodeStreamIfNeeded(dict, stmObj.streamBytes!);
    final headerReader = _PdfReader(decoded, 0);
    final pairs = <(int, int)>[];
    for (var i = 0; i < nVal.value; i++) {
      final num = headerReader.readInt();
      final off = headerReader.readInt();
      if (num == null || off == null) break;
      pairs.add((num, off));
    }

    final firstOffset = firstVal.value;
    for (final (objNum, relOff) in pairs) {
      final absStart = firstOffset + relOff;
      if (absStart < 0 || absStart >= decoded.length) continue;
      final valReader = _PdfReader(decoded, absStart);
      final val = _readValue(valReader);
      if (val != null) {
        out[objNum] = _PdfRawObject(objNum: objNum, value: val);
      }
    }
    return out;
  }

  _PdfRawObject? _readIndirectObjectAt(int offset) {
    if (offset < 0 || offset >= bytes.length) return null;
    final reader = _PdfReader(bytes, offset);
    reader.skipWhitespaceAndComments();
    final objNum = reader.readInt();
    final genNum = reader.readInt();
    reader.skipWhitespaceAndComments();
    if (objNum == null || genNum == null || !reader.startsWithAscii('obj')) {
      return null;
    }
    reader.pos += 3;
    final val = _readValue(reader);
    if (val == null) return null;

    reader.skipWhitespaceAndComments();
    Uint8List? streamBytes;
    if (reader.startsWithAscii('stream')) {
      reader.pos += 'stream'.length;
      if (reader.pos < bytes.length && bytes[reader.pos] == 0x0D) {
        reader.pos++;
      }
      if (reader.pos < bytes.length && bytes[reader.pos] == 0x0A) {
        reader.pos++;
      }

      final streamStart = reader.pos;
      int? declaredLen;
      if (val is _PdfDict) {
        declaredLen = _resolveStreamLength(val.entries['Length']);
      }

      if (declaredLen != null &&
          declaredLen >= 0 &&
          streamStart + declaredLen <= bytes.length) {
        streamBytes = bytes.sublist(streamStart, streamStart + declaredLen);
      } else {
        final endPos = _findEndStreamOffset(streamStart);
        if (endPos != null && endPos >= streamStart) {
          streamBytes = bytes.sublist(streamStart, endPos);
        }
      }
    }

    return _PdfRawObject(
      objNum: objNum,
      value: val,
      streamBytes: streamBytes,
    );
  }

  int? _resolveStreamLength(_PdfValue? lenVal) {
    if (lenVal is _PdfInt) return lenVal.value;
    if (lenVal is _PdfRef) {
      final offset = _objectOffsets[lenVal.objNum];
      if (offset != null) {
        final reader = _PdfReader(bytes, offset)..skipWhitespaceAndComments();
        final n = reader.readInt();
        final g = reader.readInt();
        reader.skipWhitespaceAndComments();
        if (n != null && g != null && reader.startsWithAscii('obj')) {
          reader.pos += 3;
          final resolved = _readValue(reader);
          if (resolved is _PdfInt) return resolved.value;
        }
      }
    }
    return null;
  }

  int? _findEndStreamOffset(int start) {
    final needle = 'endstream'.codeUnits;
    for (var i = start; i <= bytes.length - needle.length; i++) {
      var matched = true;
      for (var j = 0; j < needle.length; j++) {
        if (bytes[i + j] != needle[j]) {
          matched = false;
          break;
        }
      }
      if (matched) {
        var end = i;
        if (end > start && bytes[end - 1] == 0x0A) end--;
        if (end > start && bytes[end - 1] == 0x0D) end--;
        return end;
      }
    }
    return null;
  }

  List<_ExtractedPage> collectLeafPages() {
    final rootRef = _rootRef;
    if (rootRef == null) return const [];
    final catalog = readObject(rootRef.objNum);
    if (catalog == null || catalog.value is! _PdfDict) return const [];

    final pagesRef = (catalog.value as _PdfDict).entries['Pages'];
    if (pagesRef is! _PdfRef) return const [];

    final pages = <_ExtractedPage>[];
    final visited = <int>{};
    _traversePageTree(pagesRef, const {}, visited, pages);
    return pages;
  }

  void _traversePageTree(
    _PdfRef nodeRef,
    Map<String, _PdfValue> inherited,
    Set<int> visited,
    List<_ExtractedPage> out,
  ) {
    if (!visited.add(nodeRef.objNum)) return;
    final raw = readObject(nodeRef.objNum);
    if (raw == null || raw.value is! _PdfDict) return;
    final dict = raw.value as _PdfDict;

    final nextInherited = Map<String, _PdfValue>.from(inherited);
    for (final key in const ['Resources', 'MediaBox', 'CropBox', 'Rotate']) {
      final val = dict.entries[key];
      if (val != null) nextInherited[key] = val;
    }

    final typeVal = dict.entries['Type'];
    final kidsVal = dict.entries['Kids'];
    final isPagesNode = (typeVal is _PdfName && typeVal.raw == '/Pages') ||
        kidsVal is _PdfArray;

    if (isPagesNode && kidsVal is _PdfArray) {
      for (final kid in kidsVal.items) {
        if (kid is _PdfRef) {
          _traversePageTree(kid, nextInherited, visited, out);
        }
      }
      return;
    }

    out.add(
      _ExtractedPage(
        dict: dict,
        inherited: inherited,
        originalObjNum: nodeRef.objNum,
      ),
    );
  }

  Uint8List _decodeStreamIfNeeded(_PdfDict dict, Uint8List raw) {
    final filterVal = dict.entries['Filter'];
    final isFlate =
        (filterVal is _PdfName && filterVal.raw == '/FlateDecode') ||
            (filterVal is _PdfArray &&
                filterVal.items
                    .any((e) => e is _PdfName && e.raw == '/FlateDecode'));

    var decoded = raw;
    if (isFlate) {
      decoded = Uint8List.fromList(zlib.decode(raw));
    }

    final paramsVal = dict.entries['DecodeParms'];
    final paramsDict = paramsVal is _PdfDict
        ? paramsVal
        : (paramsVal is _PdfArray &&
                paramsVal.items.isNotEmpty &&
                paramsVal.items.first is _PdfDict)
            ? paramsVal.items.first as _PdfDict
            : null;

    if (paramsDict != null) {
      final pred = paramsDict.entries['Predictor'];
      final cols = paramsDict.entries['Columns'];
      final predictor = pred is _PdfInt ? pred.value : 1;
      final columns = cols is _PdfInt ? cols.value : 1;
      if (predictor >= 10 && columns > 0) {
        return _unpredictPngRows(decoded, columns);
      }
    }

    return decoded;
  }

  static Uint8List _unpredictPngRows(Uint8List data, int columns) {
    final rowStride = columns + 1; // 1 filter byte + column bytes
    if (rowStride <= 1) return data;
    final rowCount = data.length ~/ rowStride;
    final out = Uint8List(rowCount * columns);

    for (var r = 0; r < rowCount; r++) {
      final srcBase = r * rowStride;
      final dstBase = r * columns;
      final filterType = data[srcBase];
      for (var c = 0; c < columns; c++) {
        final rawByte = data[srcBase + 1 + c];
        final left = c > 0 ? out[dstBase + c - 1] : 0;
        final up = r > 0 ? out[dstBase - columns + c] : 0;
        final upLeft = (r > 0 && c > 0) ? out[dstBase - columns + c - 1] : 0;

        final int recon = switch (filterType) {
          0 => rawByte,
          1 => (rawByte + left) & 0xFF,
          2 => (rawByte + up) & 0xFF,
          3 => (rawByte + ((left + up) >> 1)) & 0xFF,
          4 => (rawByte + _paeth(left, up, upLeft)) & 0xFF,
          _ => rawByte,
        };
        out[dstBase + c] = recon;
      }
    }
    return out;
  }

  static int _paeth(int a, int b, int c) {
    final p = a + b - c;
    final pa = (p - a).abs();
    final pb = (p - b).abs();
    final pc = (p - c).abs();
    if (pa <= pb && pa <= pc) return a;
    if (pb <= pc) return b;
    return c;
  }

  _PdfValue? _readValue(_PdfReader reader) {
    reader.skipWhitespaceAndComments();
    if (reader.isEof) return null;

    final ch = bytes[reader.pos];

    // Dict << ... >> or Hex string <...>
    if (ch == 0x3C /* '<' */) {
      if (reader.pos + 1 < bytes.length && bytes[reader.pos + 1] == 0x3C) {
        reader.pos += 2;
        final entries = <String, _PdfValue>{};
        while (!reader.isEof) {
          reader.skipWhitespaceAndComments();
          if (reader.startsWithAscii('>>')) {
            reader.pos += 2;
            break;
          }
          final keyVal = _readValue(reader);
          if (keyVal == null) break;
          if (keyVal is! _PdfName) continue;
          final val = _readValue(reader);
          if (val == null) break;
          entries[keyVal.name] = val;
        }
        return _PdfDict(entries);
      } else {
        final start = reader.pos;
        reader.pos++;
        while (!reader.isEof && bytes[reader.pos] != 0x3E /* '>' */) {
          reader.pos++;
        }
        if (!reader.isEof) reader.pos++;
        return _PdfHexString(
            String.fromCharCodes(bytes.sublist(start, reader.pos)));
      }
    }

    // Array [ ... ]
    if (ch == 0x5B /* '[' */) {
      reader.pos++;
      final items = <_PdfValue>[];
      while (!reader.isEof) {
        reader.skipWhitespaceAndComments();
        if (reader.pos < bytes.length && bytes[reader.pos] == 0x5D /* ']' */) {
          reader.pos++;
          break;
        }
        final item = _readValue(reader);
        if (item == null) break;
        items.add(item);
      }
      return _PdfArray(items);
    }

    // Literal string (...)
    if (ch == 0x28 /* '(' */) {
      final start = reader.pos;
      reader.pos++;
      var depth = 1;
      while (!reader.isEof && depth > 0) {
        final b = bytes[reader.pos++];
        if (b == 0x5C /* '\' */) {
          if (!reader.isEof) reader.pos++;
        } else if (b == 0x28) {
          depth++;
        } else if (b == 0x29) {
          depth--;
        }
      }
      return _PdfLiteralString(bytes.sublist(start, reader.pos));
    }

    // Name /...
    if (ch == 0x2F /* '/' */) {
      final start = reader.pos;
      reader.pos++;
      while (!reader.isEof && !_isDelimiterOrWhitespace(bytes[reader.pos])) {
        reader.pos++;
      }
      return _PdfName(String.fromCharCodes(bytes.sublist(start, reader.pos)));
    }

    // Number or indirect reference (N G R) or keyword (true/false/null)
    final token = reader.readToken();
    if (token == null) return null;
    if (token == 'true') return const _PdfBool(true);
    if (token == 'false') return const _PdfBool(false);
    if (token == 'null') return const _PdfNull();

    final intVal = int.tryParse(token);
    if (intVal != null) {
      final savedPos = reader.pos;
      reader.skipWhitespaceAndComments();
      final second = reader.readToken();
      if (second != null) {
        final genVal = int.tryParse(second);
        if (genVal != null) {
          reader.skipWhitespaceAndComments();
          final third = reader.readToken();
          if (third == 'R') {
            return _PdfRef(intVal, genVal);
          }
        }
      }
      reader.pos = savedPos;
      return _PdfInt(intVal);
    }

    if (double.tryParse(token) != null) {
      return _PdfReal(token);
    }

    return null;
  }

  static bool _isDelimiterOrWhitespace(int b) {
    return b == 0x00 ||
        b == 0x09 ||
        b == 0x0A ||
        b == 0x0C ||
        b == 0x0D ||
        b == 0x20 ||
        b == 0x28 ||
        b == 0x29 ||
        b == 0x3C ||
        b == 0x3E ||
        b == 0x5B ||
        b == 0x5D ||
        b == 0x7B ||
        b == 0x7D ||
        b == 0x2F ||
        b == 0x25;
  }
}

class _PdfReader {
  _PdfReader(this.bytes, this.pos);

  final Uint8List bytes;
  int pos;

  bool get isEof => pos >= bytes.length;

  void skipWhitespaceAndComments() {
    while (pos < bytes.length) {
      final b = bytes[pos];
      if (b == 0x00 ||
          b == 0x09 ||
          b == 0x0A ||
          b == 0x0C ||
          b == 0x0D ||
          b == 0x20) {
        pos++;
      } else if (b == 0x25 /* '%' */) {
        while (pos < bytes.length && bytes[pos] != 0x0A && bytes[pos] != 0x0D) {
          pos++;
        }
      } else {
        break;
      }
    }
  }

  bool startsWithAscii(String s) {
    if (pos + s.length > bytes.length) return false;
    for (var i = 0; i < s.length; i++) {
      if (bytes[pos + i] != s.codeUnitAt(i)) return false;
    }
    return true;
  }

  String? readToken() {
    skipWhitespaceAndComments();
    if (isEof) return null;
    final start = pos;
    while (pos < bytes.length &&
        !_ParsedPdfDocument._isDelimiterOrWhitespace(bytes[pos])) {
      pos++;
    }
    if (pos == start) return null;
    return String.fromCharCodes(bytes.sublist(start, pos));
  }

  int? readInt() {
    final tok = readToken();
    return tok != null ? int.tryParse(tok) : null;
  }
}
