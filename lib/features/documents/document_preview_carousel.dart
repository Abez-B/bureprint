import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

import '../../core/document/document_pipeline_engine.dart';
import '../../core/document/office_document_converter.dart';
import '../../core/document/universal_pdf_renderer.dart';
import '../../domain/models/imported_document.dart';
import '../../domain/models/print_request.dart';
import 'enlarge_preview_dialog.dart';

class DocumentPreviewCarousel extends StatefulWidget {
  const DocumentPreviewCarousel({
    required this.document,
    required this.landscape,
    required this.scalingMode,
    this.orientation = PrintOrientation.auto,
    this.paperSize = 'iso_a4_210x297mm',
    this.pagesPerSheet = PagesPerSheet.one,
    this.pageSelectionMode = PageSelectionMode.all,
    this.customPageRange = '',
    this.marginMode = MarginMode.standard,
    this.customMarginTopMm = 10.0,
    this.customMarginRightMm = 10.0,
    this.customMarginBottomMm = 10.0,
    this.customMarginLeftMm = 10.0,
    this.compact = false,
    this.heroHorizontal = false,
    this.color = true,
    this.onPageCountResolved,
    super.key,
  });

  final ImportedDocument document;
  final bool landscape;
  final PrintOrientation orientation;
  final ScalingMode scalingMode;
  final String paperSize;
  final PagesPerSheet pagesPerSheet;
  final PageSelectionMode pageSelectionMode;
  final String customPageRange;
  final MarginMode marginMode;
  final double customMarginTopMm;
  final double customMarginRightMm;
  final double customMarginBottomMm;
  final double customMarginLeftMm;
  final bool compact;
  final bool heroHorizontal;
  final bool color;
  final ValueChanged<int>? onPageCountResolved;

  @override
  State<DocumentPreviewCarousel> createState() =>
      _DocumentPreviewCarouselState();
}

class _DocumentPreviewCarouselState extends State<DocumentPreviewCarousel> {
  int _currentSheet = 1;
  int _rawTotalPages = 1;
  List<int> _printablePages = [1];
  // Map of physical page number -> rendered bytes
  final Map<int, Uint8List> _pageCache = {};
  final Map<int, ({double width, double height})> _pageDimensions = {};
  final Set<int> _renderingPages = {};
  bool _isLoading = false;
  String? _renderError;
  PageController? _heroPageController;

  @override
  void initState() {
    super.initState();
    _rawTotalPages = (widget.document.pageCount ?? 1).clamp(1, 999999);
    _computePrintablePages();
    if (widget.heroHorizontal) {
      _heroPageController = PageController(
        initialPage: 0,
        viewportFraction: 0.90,
      );
    }
    _loadPdfIfNeeded();
  }

  void _syncHeroController() {
    if (!widget.heroHorizontal) return;
    final totalSheets = _calculateTotalSheets();
    final targetPage = (_currentSheet - 1).clamp(0, totalSheets - 1);
    _heroPageController ??= PageController(
      initialPage: targetPage,
      viewportFraction: 0.90,
    );
    if (_heroPageController!.hasClients) {
      final currentPage = _heroPageController!.page?.round();
      if (currentPage != targetPage) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              _heroPageController != null &&
              _heroPageController!.hasClients) {
            _heroPageController!.jumpToPage(targetPage);
          }
        });
      }
    }
  }

  @override
  void didUpdateWidget(covariant DocumentPreviewCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final docChanged = oldWidget.document.id != widget.document.id ||
        oldWidget.document.filePath != widget.document.filePath;
    final selectionChanged =
        oldWidget.pageSelectionMode != widget.pageSelectionMode ||
            oldWidget.customPageRange != widget.customPageRange ||
            oldWidget.pagesPerSheet != widget.pagesPerSheet;
    final layoutChanged = oldWidget.landscape != widget.landscape ||
        oldWidget.orientation != widget.orientation ||
        oldWidget.scalingMode != widget.scalingMode ||
        oldWidget.paperSize != widget.paperSize ||
        oldWidget.color != widget.color ||
        oldWidget.heroHorizontal != widget.heroHorizontal ||
        oldWidget.marginMode != widget.marginMode ||
        oldWidget.customMarginTopMm != widget.customMarginTopMm ||
        oldWidget.customMarginRightMm != widget.customMarginRightMm ||
        oldWidget.customMarginBottomMm != widget.customMarginBottomMm ||
        oldWidget.customMarginLeftMm != widget.customMarginLeftMm;

    if (docChanged) {
      _currentSheet = 1;
      _rawTotalPages = (widget.document.pageCount ?? 1).clamp(1, 999999);
      _computePrintablePages();
      _pageCache.clear();
      _pageDimensions.clear();
      _renderingPages.clear();
      _syncHeroController();
      _loadPdfIfNeeded();
    } else if (selectionChanged) {
      _computePrintablePages();
      _currentSheet = 1;
      _syncHeroController();
      _renderCurrentSheetPages();
    } else if (layoutChanged) {
      _syncHeroController();
    }
  }

  void _computePrintablePages() {
    const engine = DocumentPipelineEngine();
    final filtered = engine.filterPagesByMode(
      mode: widget.pageSelectionMode,
      totalPages: _rawTotalPages,
      customRange: widget.customPageRange,
    );
    _printablePages = filtered.isEmpty ? [1] : filtered;
    final totalSheets = _calculateTotalSheets();
    if (_currentSheet > totalSheets) {
      _currentSheet = totalSheets.clamp(1, 999999);
    }
  }

  int _calculateTotalSheets() {
    final n = widget.pagesPerSheet.count;
    return (_printablePages.length / n).ceil().clamp(1, 999999);
  }

  List<int> _pagesForSheet(int sheetNumber) {
    final n = widget.pagesPerSheet.count;
    final startIndex = (sheetNumber - 1) * n;
    final pages = <int>[];
    for (int i = 0; i < n; i++) {
      final index = startIndex + i;
      if (index < _printablePages.length) {
        pages.add(_printablePages[index]);
      }
    }
    return pages;
  }

  List<int> _pagesForCurrentSheet() => _pagesForSheet(_currentSheet);

  bool _isSheetLandscape(List<int> pagesOnSheet) {
    return switch (widget.orientation) {
      PrintOrientation.portrait => false,
      PrintOrientation.landscape => true,
      PrintOrientation.auto => () {
          if (pagesOnSheet.isNotEmpty) {
            final dims = _pageDimensions[pagesOnSheet.first];
            if (dims != null) {
              return dims.width > dims.height + 1.0;
            }
          }
          return widget.landscape;
        }(),
    };
  }

  Future<void> _loadPdfIfNeeded() async {
    final isPdfOrConvertible = widget.document.mimeType == 'application/pdf' ||
        OfficeDocumentConverter.isConvertibleOfficeDocument(
            widget.document.filePath, widget.document.mimeType);

    final file = File(widget.document.filePath);
    if (!isPdfOrConvertible) {
      if (await file.exists()) {
        try {
          final bytes = await file.readAsBytes();
          final decoder =
              img.findDecoderForNamedImage(widget.document.filePath) ??
                  img.findDecoderForData(bytes);
          final info = decoder?.startDecode(bytes);
          if (info != null && info.width > 0 && info.height > 0) {
            _pageDimensions[1] = (
              width: info.width.toDouble(),
              height: info.height.toDouble(),
            );
          }
        } catch (_) {}
      }
      if (mounted) {
        setState(() {
          _rawTotalPages = 1;
          _computePrintablePages();
          _syncHeroController();
        });
      }
      return;
    }

    if (!await file.exists()) {
      if (mounted) {
        setState(() {
          _renderError = 'File not found';
        });
      }
      return;
    }

    try {
      final total = await UniversalPdfRenderer.instance
          .getPageCount(widget.document.filePath);
      final dimsMap = await UniversalPdfRenderer.instance
          .getAllPageDimensions(widget.document.filePath);
      if (mounted) {
        final count = total > 0 ? total : 1;
        setState(() {
          _rawTotalPages = count;
          _pageDimensions
            ..clear()
            ..addAll(dimsMap);
          _computePrintablePages();
          _syncHeroController();
        });
        widget.onPageCountResolved?.call(count);
        await _renderCurrentSheetPages();
      }
    } catch (e) {
      if (mounted) {
        final msg = e is Exception
            ? e.toString().replaceFirst('Exception: ', '')
            : 'Cannot open document';
        setState(() {
          _renderError = msg;
        });
      }
    }
  }

  Future<void> _renderCurrentSheetPages() async {
    final isImage = widget.document.mimeType.startsWith('image/');
    if (isImage) {
      if (mounted) setState(() => _isLoading = false);
      return;
    }

    final targetPages = <int>{..._pagesForCurrentSheet()};
    if (widget.heroHorizontal) {
      final totalSheets = _calculateTotalSheets();
      if (_currentSheet < totalSheets) {
        targetPages.addAll(_pagesForSheet(_currentSheet + 1));
      }
      if (_currentSheet > 1) {
        targetPages.addAll(_pagesForSheet(_currentSheet - 1));
      }
    }

    final missing = targetPages
        .where(
            (p) => !_pageCache.containsKey(p) && !_renderingPages.contains(p))
        .toList();

    if (missing.isEmpty) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _renderError = null;
        });
      }
      return;
    }

    _renderingPages.addAll(missing);
    if (!widget.heroHorizontal) {
      setState(() => _isLoading = true);
    }

    try {
      for (final p in missing) {
        final bytes = await UniversalPdfRenderer.instance.renderPageImage(
          filePath: widget.document.filePath,
          pageNumber: p,
          dpi: 150,
        );
        _renderingPages.remove(p);
        if (bytes != null) {
          _pageCache[p] = bytes;
        }
      }

      if (mounted) {
        setState(() {
          _isLoading = false;
          _renderError = null;
        });
      }
    } catch (e) {
      _renderingPages.removeAll(missing);
      if (mounted) {
        setState(() {
          _isLoading = false;
          _renderError = 'Render error';
        });
      }
    }
  }

  @override
  void dispose() {
    _heroPageController?.dispose();
    super.dispose();
  }

  BoxFit _resolveBoxFit(ScalingMode mode) {
    return switch (mode) {
      ScalingMode.fitPrintableArea => BoxFit.contain,
      ScalingMode.fillPage => BoxFit.cover,
      ScalingMode.originalSize => BoxFit.contain,
      ScalingMode.fitWidth => BoxFit.fitWidth,
      ScalingMode.fitHeight => BoxFit.fitHeight,
    };
  }

  String _formatPaperBadge(String raw) {
    final lower = raw.toLowerCase();
    if (lower.contains('a4')) return 'A4';
    if (lower.contains('a3')) return 'A3';
    if (lower.contains('a5')) return 'A5';
    if (lower.contains('letter')) return 'Letter';
    if (lower.contains('legal')) return 'Legal';
    if (lower.contains('tabloid')) return 'Tabloid';
    if (lower.contains('4x6')) return '4×6"';
    if (lower.contains('5x7')) return '5×7"';
    return raw;
  }

  EdgeInsets _resolveSheetPadding(double sheetW, double sheetH,
      PaperDimensions paperDims, bool isLandscape) {
    if (widget.scalingMode == ScalingMode.fillPage &&
        widget.marginMode == MarginMode.standard) {
      return EdgeInsets.zero;
    }
    final physW = isLandscape ? paperDims.heightMm : paperDims.widthMm;
    final physH = isLandscape ? paperDims.widthMm : paperDims.heightMm;
    final margins = PrintSettings(
      marginMode: widget.marginMode,
      customMarginTopMm: widget.customMarginTopMm,
      customMarginRightMm: widget.customMarginRightMm,
      customMarginBottomMm: widget.customMarginBottomMm,
      customMarginLeftMm: widget.customMarginLeftMm,
    ).resolvedMarginsMm;

    return EdgeInsets.fromLTRB(
      (sheetW * (margins.left / physW)).clamp(0.0, sheetW * 0.4),
      (sheetH * (margins.top / physH)).clamp(0.0, sheetH * 0.4),
      (sheetW * (margins.right / physW)).clamp(0.0, sheetW * 0.4),
      (sheetH * (margins.bottom / physH)).clamp(0.0, sheetH * 0.4),
    );
  }

  void _openEnlargedPreview(int initialPage) {
    EnlargePreviewDialog.show(
      context,
      document: widget.document,
      initialPage: initialPage,
      paperSize: widget.paperSize,
      landscape: widget.landscape,
      orientation: widget.orientation,
      color: widget.color,
      scalingMode: widget.scalingMode,
      marginMode: widget.marginMode,
      customMarginTopMm: widget.customMarginTopMm,
      customMarginRightMm: widget.customMarginRightMm,
      customMarginBottomMm: widget.customMarginBottomMm,
      customMarginLeftMm: widget.customMarginLeftMm,
      pagesPerSheet: widget.pagesPerSheet,
      pageSelectionMode: widget.pageSelectionMode,
      customPageRange: widget.customPageRange,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final totalSheets = _calculateTotalSheets();
    final isImage = widget.document.mimeType.startsWith('image/');
    final file = File(widget.document.filePath);
    final fileExists = file.existsSync();

    if (widget.heroHorizontal) {
      return _buildHeroHorizontalPreview(
        context,
        isDark: isDark,
        totalSheets: totalSheets,
        isImage: isImage,
        file: file,
        fileExists: fileExists,
      );
    }

    final paperDims = PaperDimensions.fromPaperSize(widget.paperSize);
    final maxDimension = widget.compact ? 175.0 : 250.0;
    final portraitRatio = paperDims.portraitAspectRatio;
    final currentPagesOnSheet = _pagesForCurrentSheet();
    final currentLandscape = _isSheetLandscape(currentPagesOnSheet);

    // Calculate sheetWidth and sheetHeight preserving paper aspect ratio within fixed bounds
    final double sheetWidth;
    final double sheetHeight;
    if (currentLandscape) {
      sheetWidth = maxDimension;
      sheetHeight = (maxDimension * portraitRatio).clamp(60.0, maxDimension);
    } else {
      sheetHeight = maxDimension;
      sheetWidth = (maxDimension * portraitRatio).clamp(60.0, maxDimension);
    }

    final paperLabel = _formatPaperBadge(widget.paperSize);
    final initialPageForDialog =
        currentPagesOnSheet.isNotEmpty ? currentPagesOnSheet.first : 1;
    final sheetPadding = _resolveSheetPadding(
        sheetWidth, sheetHeight, paperDims, currentLandscape);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Clickable paper sheet preview within fixed-height stage to guarantee zero layout shift
        SizedBox(
          height: maxDimension,
          child: Center(
            child: GestureDetector(
              onTap: () => _openEnlargedPreview(initialPageForDialog),
              child: Tooltip(
                message: 'Tap to enlarge preview ($paperLabel)',
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeInOut,
                  width: sheetWidth,
                  height: sheetHeight,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: isDark
                          ? const Color(0xFF555555)
                          : const Color(0xFFD0D0D0),
                      width: 1.5,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color:
                            Colors.black.withValues(alpha: isDark ? 0.4 : 0.12),
                        blurRadius: 8,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: Stack(
                      children: [
                        // Rendered Sheet Content (Single or N-Up)
                        Positioned.fill(
                          child: Padding(
                            padding: sheetPadding,
                            child: ClipRect(
                              child: _buildSheetContent(
                                  isImage, fileExists, file, isDark),
                            ),
                          ),
                        ),

                        // Top-left Paper Size and N-Up Badge
                        Positioned(
                          top: 4,
                          left: 4,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 4, vertical: 1),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? Colors.black.withValues(alpha: 0.85)
                                      : Colors.white.withValues(alpha: 0.85),
                                  borderRadius: BorderRadius.circular(3),
                                  border: Border.all(
                                    color: isDark
                                        ? const Color(0xFF555555)
                                        : const Color(0xFFCCCCCC),
                                    width: 0.8,
                                  ),
                                ),
                                child: Text(
                                  paperLabel,
                                  style: TextStyle(
                                    fontSize: 9,
                                    fontWeight: FontWeight.bold,
                                    color: isDark
                                        ? Colors.white70
                                        : Colors.black87,
                                  ),
                                ),
                              ),
                              if (widget.pagesPerSheet !=
                                  PagesPerSheet.one) ...[
                                const SizedBox(width: 3),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 4, vertical: 1),
                                  decoration: BoxDecoration(
                                    color: isDark
                                        ? Colors.white24
                                        : Colors.black87,
                                    borderRadius: BorderRadius.circular(3),
                                  ),
                                  child: Text(
                                    '${widget.pagesPerSheet.count}-Up',
                                    style: const TextStyle(
                                      fontSize: 9,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),

                        // Top-right Enlarge Icon Button
                        Positioned(
                          top: 4,
                          right: 4,
                          child: Container(
                            padding: const EdgeInsets.all(2),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? Colors.black.withValues(alpha: 0.87)
                                  : Colors.white.withValues(alpha: 0.87),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(
                                color: isDark
                                    ? const Color(0xFF444444)
                                    : const Color(0xFFCCCCCC),
                              ),
                            ),
                            child: InkWell(
                              onTap: () =>
                                  _openEnlargedPreview(initialPageForDialog),
                              child: Icon(
                                Icons.fullscreen,
                                size: widget.compact ? 14 : 16,
                                color: isDark ? Colors.white : Colors.black,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),

        const SizedBox(height: 6),

        // Multi-sheet navigation stepper with fixed height to prevent vertical jitter
        SizedBox(
          height: 36,
          child: Center(
            child: totalSheets > 1
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        icon: const Icon(Icons.chevron_left, size: 20),
                        onPressed: _currentSheet > 1
                            ? () {
                                setState(() => _currentSheet--);
                                _renderCurrentSheetPages();
                              }
                            : null,
                      ),
                      Text(
                        widget.pagesPerSheet == PagesPerSheet.one
                            ? (_printablePages.length == _rawTotalPages
                                ? 'Page $_currentSheet of $_rawTotalPages'
                                : 'Page ${currentPagesOnSheet.isNotEmpty ? currentPagesOnSheet.first : _currentSheet} of $_rawTotalPages ($_currentSheet/${_printablePages.length})')
                            : 'Sheet $_currentSheet/$totalSheets (p.${currentPagesOnSheet.join(", ")})',
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 11),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        icon: const Icon(Icons.chevron_right, size: 20),
                        onPressed: _currentSheet < totalSheets
                            ? () {
                                setState(() => _currentSheet++);
                                _renderCurrentSheetPages();
                              }
                            : null,
                      ),
                    ],
                  )
                : Text(
                    widget.pagesPerSheet != PagesPerSheet.one
                        ? 'Sheet 1/1 (p.${currentPagesOnSheet.join(", ")}) of $_rawTotalPages pages'
                        : (_printablePages.length == _rawTotalPages
                            ? 'Page 1/$_rawTotalPages'
                            : 'Page ${currentPagesOnSheet.isNotEmpty ? currentPagesOnSheet.first : 1} of $_rawTotalPages (1/${_printablePages.length} to print)'),
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: isDark
                          ? const Color(0xFF888888)
                          : const Color(0xFF777777),
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  static const ColorFilter _grayscaleFilter = ColorFilter.matrix(<double>[
    0.2126,
    0.7152,
    0.0722,
    0,
    0,
    0.2126,
    0.7152,
    0.0722,
    0,
    0,
    0.2126,
    0.7152,
    0.0722,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
  ]);

  Widget _buildHeroHorizontalPreview(
    BuildContext context, {
    required bool isDark,
    required int totalSheets,
    required bool isImage,
    required File file,
    required bool fileExists,
  }) {
    final paperDims = PaperDimensions.fromPaperSize(widget.paperSize);
    final portraitRatio = paperDims.portraitAspectRatio;
    final paperLabel = _formatPaperBadge(widget.paperSize);

    return LayoutBuilder(
      builder: (context, outerConstraints) {
        final isTightHeight = outerConstraints.maxHeight < 220;
        final headerVPad = isTightHeight ? 2.0 : 4.0;
        final headerBottom = isTightHeight ? 2.0 : 8.0;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(16, headerVPad, 16, headerBottom),
              child: Row(
                children: [
                  Text(
                    'Pages',
                    style: TextStyle(
                      fontSize: isTightHeight ? 14 : 17,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.2,
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (widget.pagesPerSheet != PagesPerSheet.one)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: isDark ? Colors.white12 : Colors.black87,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        '${widget.pagesPerSheet.count}-Up',
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  const Spacer(),
                  Flexible(
                    child: Text(
                      'Tap page to zoom',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: isDark
                            ? const Color(0xFF999999)
                            : const Color(0xFF666666),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Stack(
                children: [
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final safeMaxH =
                          math.max(32.0, constraints.maxHeight - 12);
                      final slotW = math.max(
                        32.0,
                        (constraints.maxWidth * 0.90) - 22,
                      );

                      return PageView.builder(
                        controller: _heroPageController,
                        padEnds: totalSheets <= 1,
                        itemCount: totalSheets,
                        onPageChanged: (index) {
                          setState(() {
                            _currentSheet = index + 1;
                          });
                          _renderCurrentSheetPages();
                        },
                        itemBuilder: (context, index) {
                          final sheetNum = index + 1;
                          final pagesOnSheet = _pagesForSheet(sheetNum);
                          final initialPageForDialog =
                              pagesOnSheet.isNotEmpty ? pagesOnSheet.first : 1;
                          final sheetLandscape =
                              _isSheetLandscape(pagesOnSheet);
                          final sheetTargetAspect = sheetLandscape
                              ? (1.0 / portraitRatio)
                              : portraitRatio;

                          final double cardW;
                          final double cardH;
                          if (slotW / safeMaxH > sheetTargetAspect) {
                            cardH = safeMaxH;
                            cardW = (safeMaxH * sheetTargetAspect)
                                .clamp(24.0, slotW);
                          } else {
                            cardW = slotW.clamp(24.0, 900.0);
                            cardH = (cardW / sheetTargetAspect)
                                .clamp(24.0, safeMaxH);
                          }

                          return Padding(
                            padding: EdgeInsets.only(
                              left: totalSheets > 1 ? 16 : 8,
                              right: totalSheets > 1 ? 6 : 8,
                              bottom: isTightHeight ? 6 : 12,
                            ),
                            child: Align(
                              alignment: totalSheets > 1
                                  ? Alignment.centerLeft
                                  : Alignment.center,
                              child: GestureDetector(
                                onTap: () =>
                                    _openEnlargedPreview(initialPageForDialog),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 220),
                                  curve: Curves.easeInOut,
                                  width: cardW,
                                  height: cardH,
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(
                                      color: isDark
                                          ? const Color(0xFF4A4A4A)
                                          : const Color(0xFFD0D0D0),
                                      width: 1.2,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withValues(
                                            alpha: isDark ? 0.45 : 0.14),
                                        blurRadius: 10,
                                        offset: const Offset(0, 3),
                                      ),
                                    ],
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(3),
                                    child: Padding(
                                      padding: _resolveSheetPadding(cardW,
                                          cardH, paperDims, sheetLandscape),
                                      child: ClipRect(
                                        child: _buildSheetContentForSheet(
                                          sheetNum,
                                          isImage,
                                          fileExists,
                                          file,
                                          isDark,
                                          sheetIsLandscape: sheetLandscape,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
                  // Floating bottom page counter pill
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: isTightHeight ? 8 : 24,
                    child: IgnorePointer(
                      child: Center(
                        child: Container(
                          padding: EdgeInsets.symmetric(
                            horizontal: isTightHeight ? 12 : 18,
                            vertical: isTightHeight ? 4 : 8,
                          ),
                          decoration: BoxDecoration(
                            color: isDark
                                ? const Color(0xFF262626)
                                    .withValues(alpha: 0.92)
                                : const Color(0xFFEBEBEB)
                                    .withValues(alpha: 0.94),
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(
                              color: isDark
                                  ? const Color(0xFF444444)
                                  : const Color(0xFFD4D4D4),
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.14),
                                blurRadius: 8,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                          child: Tooltip(
                            message: paperLabel,
                            child: Text(
                              '$_currentSheet / $totalSheets',
                              style: TextStyle(
                                fontSize: isTightHeight ? 13 : 18,
                                fontWeight: FontWeight.w500,
                                color: isDark ? Colors.white : Colors.black,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildSheetContent(
      bool isImage, bool fileExists, File file, bool isDark) {
    return _buildSheetContentForSheet(
      _currentSheet,
      isImage,
      fileExists,
      file,
      isDark,
      sheetIsLandscape: _isSheetLandscape(_pagesForCurrentSheet()),
    );
  }

  Widget _buildSheetContentForSheet(
    int sheetNumber,
    bool isImage,
    bool fileExists,
    File file,
    bool isDark, {
    bool? sheetIsLandscape,
  }) {
    if (!widget.heroHorizontal && _isLoading) {
      return Center(
        child: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: isDark ? Colors.white : Colors.black,
          ),
        ),
      );
    }

    if (_renderError != null) {
      return Center(
        child: Text(
          _renderError!,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 9),
        ),
      );
    }

    if (!fileExists) {
      return Center(
        child: Icon(
          Icons.description_outlined,
          size: widget.compact ? 32 : 48,
          color: Colors.black26,
        ),
      );
    }

    if (isImage && fileExists) {
      return _maybeApplyGrayscale(
        _wrapScalingMode(
          Image.file(
            file,
            fit: _resolveBoxFit(widget.scalingMode),
          ),
          isDark,
        ),
      );
    }

    final pages = _pagesForSheet(sheetNumber);
    if (pages.isEmpty) {
      return Center(
        child: Icon(
          Icons.description_outlined,
          size: widget.compact ? 32 : 48,
          color: isDark ? Colors.white38 : Colors.black38,
        ),
      );
    }

    if (widget.pagesPerSheet == PagesPerSheet.one) {
      final pageNum = pages.first;
      final bytes = _pageCache[pageNum];
      if (bytes != null) {
        return _maybeApplyGrayscale(
          _wrapScalingMode(
            Image.memory(
              bytes,
              fit: _resolveBoxFit(widget.scalingMode),
            ),
            isDark,
          ),
        );
      }
      return Center(
        child: SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: isDark ? Colors.white : Colors.black,
          ),
        ),
      );
    }

    // N-Up Sheet Rendering (2-Up or 4-Up)
    final nUpLandscape = sheetIsLandscape ?? _isSheetLandscape(pages);
    final grid = widget.pagesPerSheet == PagesPerSheet.two
        ? (nUpLandscape
            ? Row(
                children: [
                  Expanded(child: _buildNUpSlot(pages, 0, isDark)),
                  Container(
                      width: 1,
                      color: isDark ? Colors.white12 : Colors.black12,
                      margin: const EdgeInsets.symmetric(horizontal: 2)),
                  Expanded(child: _buildNUpSlot(pages, 1, isDark)),
                ],
              )
            : Column(
                children: [
                  Expanded(child: _buildNUpSlot(pages, 0, isDark)),
                  Container(
                      height: 1,
                      color: isDark ? Colors.white12 : Colors.black12,
                      margin: const EdgeInsets.symmetric(vertical: 2)),
                  Expanded(child: _buildNUpSlot(pages, 1, isDark)),
                ],
              ))
        : Column(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Expanded(child: _buildNUpSlot(pages, 0, isDark)),
                    Container(
                        width: 1,
                        color: isDark ? Colors.white12 : Colors.black12,
                        margin: const EdgeInsets.symmetric(horizontal: 2)),
                    Expanded(child: _buildNUpSlot(pages, 1, isDark)),
                  ],
                ),
              ),
              Container(
                  height: 1,
                  color: isDark ? Colors.white12 : Colors.black12,
                  margin: const EdgeInsets.symmetric(vertical: 2)),
              Expanded(
                child: Row(
                  children: [
                    Expanded(child: _buildNUpSlot(pages, 2, isDark)),
                    Container(
                        width: 1,
                        color: isDark ? Colors.white12 : Colors.black12,
                        margin: const EdgeInsets.symmetric(horizontal: 2)),
                    Expanded(child: _buildNUpSlot(pages, 3, isDark)),
                  ],
                ),
              ),
            ],
          );

    return _maybeApplyGrayscale(grid);
  }

  Widget _maybeApplyGrayscale(Widget child) {
    if (widget.color) return child;
    return ColorFiltered(
      colorFilter: _grayscaleFilter,
      child: child,
    );
  }

  Widget _buildNUpSlot(List<int> pages, int slotIndex, bool isDark) {
    if (slotIndex >= pages.length) {
      // Empty slot on final sheet
      return Container(
        margin: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: const Color(0xFFF7F7F7),
          borderRadius: BorderRadius.circular(2),
          border: Border.all(
            color: const Color(0xFFEAEAEA),
            style: BorderStyle.solid,
            width: 0.5,
          ),
        ),
      );
    }

    final pageNum = pages[slotIndex];
    final bytes = _pageCache[pageNum];

    return Container(
      margin: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(2),
        border: Border.all(
          color: const Color(0xFFDADADA),
          width: 0.8,
        ),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: bytes != null
                ? Image.memory(
                    bytes,
                    fit: _resolveBoxFit(widget.scalingMode),
                  )
                : const Center(
                    child: SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.5,
                        color: Colors.black54,
                      ),
                    ),
                  ),
          ),
          Positioned(
            bottom: 2,
            right: 2,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 0.5),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.black.withValues(alpha: 0.75)
                    : Colors.white.withValues(alpha: 0.75),
                borderRadius: BorderRadius.circular(2),
              ),
              child: Text(
                '$pageNum',
                style: TextStyle(
                  fontSize: 7,
                  fontWeight: FontWeight.bold,
                  color: isDark ? Colors.white70 : Colors.black87,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _wrapScalingMode(Widget child, bool isDark) {
    if (widget.scalingMode == ScalingMode.originalSize) {
      // 100% Original Size: Display centered with clean document margins and subtle outline
      return Center(
        child: FractionallySizedBox(
          widthFactor: 0.88,
          heightFactor: 0.88,
          child: Container(
            decoration: BoxDecoration(
              border: Border.all(
                color:
                    isDark ? const Color(0xFF444444) : const Color(0xFFCCCCCC),
                width: 0.8,
              ),
              boxShadow: [
                BoxShadow(
                  color: isDark ? Colors.white.withAlpha(12) : Colors.black12,
                  blurRadius: 3,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
            child: child,
          ),
        ),
      );
    }
    return child;
  }
}
