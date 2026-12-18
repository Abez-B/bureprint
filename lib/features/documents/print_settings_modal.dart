import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;

import '../../core/document/file_exporter_service.dart';
import '../../core/document/pure_dart_pdf_merger.dart';
import '../../core/document/universal_pdf_renderer.dart';
import '../../core/raster/document_rasterizer_engine.dart';
import '../../core/raster/printer_driver_registry.dart';
import '../../data/ipp/ipp_client.dart';
import '../../domain/models/imported_document.dart';
import '../../domain/models/print_job.dart';
import '../../domain/models/print_request.dart';
import '../../domain/models/printer_capabilities.dart';
import '../../domain/models/printer_device.dart';
import '../../platform/usb/usb_host_bridge.dart';
import '../../platform/usb/usb_print_transport.dart';
import '../../platform/usb/usb_printer_device.dart';
import '../printers/printers_provider.dart';
import '../queue/queue_provider.dart';
import 'document_preview_carousel.dart';
import 'document_provider.dart';
import 'print_settings_dialogs.dart';

class PrintSettingsModal extends ConsumerStatefulWidget {
  const PrintSettingsModal({
    required this.document,
    super.key,
  });

  final ImportedDocument document;

  static Future<void> show(BuildContext context, ImportedDocument doc) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => PrintSettingsModal(document: doc),
      ),
    );
  }

  @override
  ConsumerState<PrintSettingsModal> createState() => _PrintSettingsModalState();
}

class _PrintSettingsModalState extends ConsumerState<PrintSettingsModal> {
  late int _copies;
  late String _paperSize;
  late bool _landscape;
  late PrintOrientation _orientation;
  bool _hasMixedOrientations = false;
  late bool _color;
  late DuplexMode _duplexMode;
  late ScalingMode _scalingMode;
  late PrintQuality _quality;
  late PageSelectionMode _pageSelectionMode;
  late PagesPerSheet _pagesPerSheet;
  late MarginMode _marginMode;
  late double _customMarginTopMm;
  late double _customMarginRightMm;
  late double _customMarginBottomMm;
  late double _customMarginLeftMm;
  late String _customPageRange;
  int? _resolvedTotalPages;
  bool _collate = true;

  @override
  void initState() {
    super.initState();
    final current = ref.read(documentManagerProvider).currentSettings;
    _copies = current.copies;
    _paperSize = current.paperSize;
    _orientation = current.orientation;
    _landscape =
        current.orientation == PrintOrientation.landscape || current.landscape;
    _color = current.color;
    _duplexMode = current.duplexMode;
    _scalingMode = current.scalingMode;
    _quality = current.quality;
    _pageSelectionMode = current.pageSelectionMode;
    _pagesPerSheet = current.pagesPerSheet;
    _marginMode = current.marginMode;
    _customMarginTopMm = current.customMarginTopMm;
    _customMarginRightMm = current.customMarginRightMm;
    _customMarginBottomMm = current.customMarginBottomMm;
    _customMarginLeftMm = current.customMarginLeftMm;
    _resolvedTotalPages = widget.document.pageCount;
    _customPageRange = current.customPageRange;
    _detectDocumentOrientation();
  }

  void _detectDocumentOrientation() async {
    final mime = widget.document.mimeType;
    if (mime.startsWith('image/')) {
      final file = File(widget.document.filePath);
      if (await file.exists()) {
        try {
          final bytes = await file.readAsBytes();
          final decoder =
              img.findDecoderForNamedImage(widget.document.filePath) ??
                  img.findDecoderForData(bytes);
          final info = decoder?.startDecode(bytes);
          if (info != null && info.width > info.height) {
            if (mounted && _orientation == PrintOrientation.auto) {
              setState(() {
                _landscape = true;
                _hasMixedOrientations = false;
              });
            }
          }
        } catch (_) {}
      }
    } else {
      try {
        final dimsMap = await UniversalPdfRenderer.instance
            .getAllPageDimensions(widget.document.filePath);
        if (dimsMap.isEmpty) return;

        var hasPortrait = false;
        var hasLandscape = false;
        for (final dims in dimsMap.values) {
          if (dims.width > dims.height + 1.0) {
            hasLandscape = true;
          } else {
            hasPortrait = true;
          }
        }
        if (mounted) {
          setState(() {
            _hasMixedOrientations = hasPortrait && hasLandscape;
            if (_orientation == PrintOrientation.auto) {
              // Only display Landscape if every page is landscape; mixed docs
              // preserve each page's own orientation in Auto mode.
              _landscape = hasLandscape && !hasPortrait;
            }
          });
        }
      } catch (_) {}
    }
  }

  PrintSettingsDraft _buildDraft(int totalPages) {
    return PrintSettingsDraft(
      copies: _copies,
      collate: _collate,
      paperSize: _paperSize,
      landscape: _landscape,
      orientation: _orientation,
      hasMixedOrientations: _hasMixedOrientations,
      color: _color,
      duplexMode: _duplexMode,
      scalingMode: _scalingMode,
      quality: _quality,
      pageSelectionMode: _pageSelectionMode,
      customPageRange: _customPageRange.trim(),
      pagesPerSheet: _pagesPerSheet,
      totalPages: totalPages,
      marginMode: _marginMode,
      customMarginTopMm: _customMarginTopMm,
      customMarginRightMm: _customMarginRightMm,
      customMarginBottomMm: _customMarginBottomMm,
      customMarginLeftMm: _customMarginLeftMm,
    );
  }

  Future<void> _openSettingsMenu(
    BuildContext context,
    bool isDark,
    int totalPages,
  ) async {
    final draft = _buildDraft(totalPages);
    await PrintSettingsMenuDialog.show(
      context,
      draft: draft,
      onDraftChanged: () {
        if (!mounted) return;
        setState(() {
          _copies = draft.copies;
          _collate = draft.collate;
          _paperSize = draft.paperSize;
          _orientation = draft.orientation;
          _landscape = draft.orientation == PrintOrientation.landscape ||
              (draft.orientation == PrintOrientation.auto && draft.landscape);
          _color = draft.color;
          _duplexMode = draft.duplexMode;
          _scalingMode = draft.scalingMode;
          _quality = draft.quality;
          _pageSelectionMode = draft.pageSelectionMode;
          _pagesPerSheet = draft.pagesPerSheet;
          _marginMode = draft.marginMode;
          _customMarginTopMm = draft.customMarginTopMm;
          _customMarginRightMm = draft.customMarginRightMm;
          _customMarginBottomMm = draft.customMarginBottomMm;
          _customMarginLeftMm = draft.customMarginLeftMm;
          _customPageRange = draft.customPageRange.trim();
        });
      },
      onSaveAsDefault: () => _saveSettingsAsDefault(context, isDark),
    );
  }

  Future<void> _pickPrinter(PrinterRegistryState printerState) async {
    final picked = await PrinterPickerBottomSheet.show(
      context,
      printerState: printerState,
      selectedPrinter: printerState.selectedPrinter,
    );
    if (picked != null && mounted) {
      ref.read(printerRegistryProvider.notifier).selectPrinter(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final printerState = ref.watch(printerRegistryProvider);
    final selectedPrinter = printerState.selectedPrinter;
    final totalPages = _resolvedTotalPages ?? widget.document.pageCount ?? 1;
    final draft = _buildDraft(totalPages);

    return Scaffold(
      resizeToAvoidBottomInset: false,
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.of(context).pop(),
        ),
        titleSpacing: 4,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Print Preview',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
            ),
            Text(
              widget.document.name,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w400,
                color:
                    isDark ? const Color(0xFF9E9E9E) : const Color(0xFF666666),
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Export PDF',
            icon: const Icon(Icons.download_outlined),
            onPressed: () => _handleExportPdf(context),
          ),
          IconButton(
            tooltip: 'Print Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => _openSettingsMenu(context, isDark, totalPages),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final previewWidget = DocumentPreviewCarousel(
              document: widget.document,
              landscape: _landscape,
              orientation: _orientation,
              scalingMode: _scalingMode,
              paperSize: _paperSize,
              pagesPerSheet: _pagesPerSheet,
              pageSelectionMode: _pageSelectionMode,
              customPageRange: _customPageRange.trim(),
              marginMode: _marginMode,
              customMarginTopMm: _customMarginTopMm,
              customMarginRightMm: _customMarginRightMm,
              customMarginBottomMm: _customMarginBottomMm,
              customMarginLeftMm: _customMarginLeftMm,
              heroHorizontal: true,
              color: _color,
              onPageCountResolved: (count) {
                if (mounted && _resolvedTotalPages != count) {
                  setState(() => _resolvedTotalPages = count);
                }
              },
            );

            final printerBanner = _buildPrinterBanner(
              context,
              isDark: isDark,
              printerState: printerState,
              selectedPrinter: selectedPrinter,
            );
            final summaryBanner = _buildSettingsSummaryBanner(
              context,
              isDark: isDark,
              draft: draft,
              totalPages: totalPages,
            );

            // Responsive split-pane in landscape or wide compact screens prevents vertical overflow.
            final useSplitPane = constraints.maxWidth >= 520 &&
                (constraints.maxWidth > constraints.maxHeight ||
                    constraints.maxHeight < 460);

            if (useSplitPane) {
              final leftPaneWidth =
                  (constraints.maxWidth * 0.43).clamp(240.0, 380.0);
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: leftPaneWidth,
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          printerBanner,
                          summaryBanner,
                        ],
                      ),
                    ),
                  ),
                  VerticalDivider(
                    width: 1,
                    thickness: 1,
                    color: isDark
                        ? const Color(0xFF2B2B2B)
                        : const Color(0xFFE0E0E0),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: previewWidget,
                    ),
                  ),
                ],
              );
            }

            // Guard against ultra-short split-screen portrait heights (< 340dp).
            if (constraints.maxHeight < 340) {
              return SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    printerBanner,
                    summaryBanner,
                    SizedBox(
                      height: 240,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: previewWidget,
                      ),
                    ),
                  ],
                ),
              );
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                printerBanner,
                summaryBanner,
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: previewWidget,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildPrinterBanner(
    BuildContext context, {
    required bool isDark,
    required PrinterRegistryState printerState,
    required PrinterDevice? selectedPrinter,
  }) {
    final isUsb = selectedPrinter?.connectionType == PrinterConnectionType.usb;
    final isVirtual = selectedPrinter?.id == 'save-as-pdf-virtual';
    final matchedDriver = selectedPrinter != null && !isVirtual
        ? PrinterDriverRegistry.resolveDriver(selectedPrinter)
        : null;
    final supplies = selectedPrinter != null
        ? (printerState.capabilitiesMap[selectedPrinter.id]?.markerSupplies ??
            const [])
        : const [];

    final String subtitleText;
    if (selectedPrinter == null) {
      subtitleText = 'Tap to select a printer';
    } else if (isVirtual) {
      subtitleText = 'Export to device storage';
    } else if (matchedDriver != null) {
      subtitleText =
          '${isUsb ? "USB OTG" : "Wi-Fi"} · ${matchedDriver.displayName}';
    } else {
      subtitleText = isUsb ? 'USB OTG Printer' : 'Wi-Fi / IPP Printer';
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF151515) : const Color(0xFFF5F5F5),
        border: Border(
          bottom: BorderSide(
            color: isDark ? const Color(0xFF2B2B2B) : const Color(0xFFE0E0E0),
          ),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: () => _pickPrinter(printerState),
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                child: Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: isDark
                            ? const Color(0xFF252525)
                            : const Color(0xFFE6E6E6),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        selectedPrinter == null
                            ? Icons.print_outlined
                            : (isVirtual
                                ? Icons.download_rounded
                                : (isUsb
                                    ? Icons.usb_rounded
                                    : Icons.wifi_rounded)),
                        size: 22,
                        color: isDark ? Colors.white : Colors.black,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  selectedPrinter == null
                                      ? 'Not selected'
                                      : (isVirtual
                                          ? 'Save as PDF'
                                          : selectedPrinter.name),
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Icon(
                                Icons.keyboard_arrow_down_rounded,
                                size: 18,
                                color: isDark
                                    ? const Color(0xFFAAAAAA)
                                    : const Color(0xFF666666),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            subtitleText,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: isDark
                                  ? const Color(0xFF9E9E9E)
                                  : const Color(0xFF666666),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (supplies.isNotEmpty) ...[
                            const SizedBox(height: 5),
                            Wrap(
                              spacing: 6,
                              children: supplies.map((s) {
                                final color = Color(
                                  int.parse(
                                        s.colorHex
                                            .replaceFirst('#', '')
                                            .padLeft(6, '0'),
                                        radix: 16,
                                      ) |
                                      0xFF000000,
                                );
                                return Tooltip(
                                  message:
                                      '${s.name}: ${s.levelPercent.clamp(0, 100)}%',
                                  child: Container(
                                    width: 10,
                                    height: 10,
                                    decoration: BoxDecoration(
                                      color: color,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: isDark
                                            ? Colors.white54
                                            : Colors.black26,
                                        width: 0.6,
                                      ),
                                    ),
                                  ),
                                );
                              }).toList(),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          FilledButton(
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: () => _executePrint(context, isDark, selectedPrinter),
            child: Text(
              isVirtual ? 'SAVE PDF' : 'PRINT',
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.7,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSettingsSummaryBanner(
    BuildContext context, {
    required bool isDark,
    required PrintSettingsDraft draft,
    required int totalPages,
  }) {
    final textColor =
        isDark ? const Color(0xFFE0E0E0) : const Color(0xFF222222);
    final mutedColor =
        isDark ? const Color(0xFF9E9E9E) : const Color(0xFF666666);

    final line1 =
        '${PrintSettingsDraft.shortPaperName(_paperSize)} | ${draft.qualityShortLabel} | ${draft.orientationShortLabel} | ${_color ? "Color" : "B&W"}';
    final marginSuffix = _marginMode == MarginMode.standard
        ? ''
        : ' | ${draft.marginsShortLabel}';
    final line2 =
        '${draft.scalingShortLabel} | ${draft.multiPageSummary} | ${draft.duplexSummary}$marginSuffix';
    final line3 =
        'Copies: $_copies${_copies > 1 ? (_collate ? " (Collated)" : " (Grouped)") : ""} | ${draft.pagesSummary}';

    return InkWell(
      onTap: () => _openSettingsMenu(context, isDark, totalPages),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 14, 10),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: isDark ? const Color(0xFF2B2B2B) : const Color(0xFFE8E8E8),
            ),
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    line1,
                    style: TextStyle(fontSize: 13, color: textColor),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    line2,
                    style: TextStyle(fontSize: 13, color: textColor),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    line3,
                    style: TextStyle(fontSize: 13, color: textColor),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.tune_rounded, size: 18, color: mutedColor),
                const SizedBox(height: 2),
                Text(
                  'Edit',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: mutedColor,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  PrintSettings _buildCurrentPrintSettings() {
    return PrintSettings(
      copies: _copies,
      paperSize: _paperSize,
      landscape: _orientation == PrintOrientation.landscape ||
          (_orientation == PrintOrientation.auto && _landscape),
      orientation: _orientation,
      color: _color,
      duplex: _duplexMode != DuplexMode.oneSided,
      duplexMode: _duplexMode,
      scalingMode: _scalingMode,
      quality: _quality,
      pageSelectionMode: _pageSelectionMode,
      customPageRange: _customPageRange.trim(),
      pagesPerSheet: _pagesPerSheet,
      marginMode: _marginMode,
      customMarginTopMm: _customMarginTopMm,
      customMarginRightMm: _customMarginRightMm,
      customMarginBottomMm: _customMarginBottomMm,
      customMarginLeftMm: _customMarginLeftMm,
    );
  }

  void _saveSettingsAsDefault(BuildContext context, bool isDark) {
    final newSettings = _buildCurrentPrintSettings();
    ref.read(documentManagerProvider.notifier).updateSettings(newSettings);

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Print settings saved as default',
          style: TextStyle(color: isDark ? Colors.black : Colors.white),
        ),
        backgroundColor: isDark ? Colors.white : Colors.black,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _executePrint(
    BuildContext context,
    bool isDark,
    PrinterDevice? targetPrinter,
  ) {
    // If 'Save as PDF' virtual printer is selected, export to device directly
    if (targetPrinter?.id == 'save-as-pdf-virtual') {
      _handleExportPdf(context);
      return;
    }

    if (targetPrinter == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Please select a destination printer first!')),
      );
      return;
    }

    final isUsb = targetPrinter.connectionType == PrinterConnectionType.usb;
    final jobId = 'job-${DateTime.now().millisecondsSinceEpoch}';
    final resolvedPages = _resolvedTotalPages ?? widget.document.pageCount ?? 1;

    // Enqueue print job into the Print Queue
    final printJob = PrintJob(
      id: jobId,
      name: widget.document.name,
      status: PrintJobStatus.printing,
      printerId: targetPrinter.id,
      printerName: targetPrinter.name,
      createdAt: DateTime.now(),
      copies: _copies,
      pageCount: resolvedPages,
      message: isUsb
          ? 'Rasterizing & transmitting to USB...'
          : 'Transmitting (${_quality.name.toUpperCase()}) via IPP...',
    );

    final printQueueNotifier = ref.read(printQueueProvider.notifier);
    final printerRegistryNotifier = ref.read(printerRegistryProvider.notifier);
    final bridge = ref.read(usbHostBridgeProvider);
    final usbPrinters = ref.read(printerRegistryProvider).usbPrinters;

    printQueueNotifier.addJob(printJob);
    Navigator.of(context).pop();

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Submitted "${widget.document.name}" to ${targetPrinter.name}!',
          style: TextStyle(color: isDark ? Colors.black : Colors.white),
        ),
        backgroundColor: isDark ? Colors.white : Colors.black,
        duration: const Duration(seconds: 3),
      ),
    );

    final settings = _buildCurrentPrintSettings();

    // If USB printer, execute transmission directly
    if (isUsb) {
      final matchedUsb = usbPrinters.cast<UsbPrinterDevice?>().firstWhere(
                (u) =>
                    u != null &&
                    (u.deviceId == targetPrinter.usbDeviceId ||
                        (targetPrinter.vendorId != null &&
                            targetPrinter.productId != null &&
                            u.vendorId == targetPrinter.vendorId &&
                            u.productId == targetPrinter.productId) ||
                        'usb-${u.deviceId}' == targetPrinter.id ||
                        (targetPrinter.vendorId == null &&
                            targetPrinter.id
                                .contains(u.vendorId.toRadixString(16)))),
                orElse: () => null,
              ) ??
          ((targetPrinter.vendorId == null && usbPrinters.isNotEmpty)
              ? usbPrinters.first
              : UsbPrinterDevice.fromPrinterDevice(targetPrinter));

      final transport = UsbPrintTransport(
        device: matchedUsb,
        bridge: bridge,
      );

      final request = PrintRequest(
        jobName: widget.document.name,
        filePath: widget.document.filePath,
        mimeType: widget.document.mimeType,
        printerId: targetPrinter.id,
        settings: settings,
      );

      transport.submit(
        request,
        onProgress: (current, total, stage) {
          printQueueNotifier.updateJobStatus(
            jobId,
            PrintJobStatus.printing,
            message: stage,
            sheetsCompleted: current,
          );
        },
      ).then((result) {
        printQueueNotifier.updateJobStatus(
          jobId,
          result.accepted ? PrintJobStatus.completed : PrintJobStatus.failed,
          message: result.message,
        );
      }).catchError((err) {
        printQueueNotifier.updateJobStatus(
          jobId,
          PrintJobStatus.failed,
          message: 'USB Print Error: $err',
        );
      });
    } else {
      // Wi-Fi / Network IPP printer transmission
      final ippClient = IppClient();
      final docFile = File(widget.document.filePath);
      docFile.readAsBytes().then((bytes) async {
        final printerState = ref.read(printerRegistryProvider);
        var caps = printerState.capabilitiesMap[targetPrinter.id];
        if (caps == null) {
          try {
            caps = await ippClient.getCapabilities(targetPrinter);
            printerRegistryNotifier.setPrinterCapabilities(
                targetPrinter.id, caps);
          } catch (_) {
            caps = PrinterCapabilities(
              printerName: targetPrinter.name,
              operationsSupported: const [0x0002],
              documentFormats: const [
                'application/pdf',
                'application/octet-stream',
              ],
            );
          }
        }

        final supportsPdf = caps.documentFormats.contains('application/pdf');
        final supportsPwg = caps.documentFormats.contains('image/pwg-raster');
        final supportsUrf = caps.documentFormats.contains('image/urf');
        final needsRasterTransform =
            _pageSelectionMode != PageSelectionMode.all ||
                _pagesPerSheet != PagesPerSheet.one ||
                _scalingMode != ScalingMode.fitPrintableArea ||
                _marginMode != MarginMode.standard ||
                _orientation != PrintOrientation.auto ||
                !_color ||
                _landscape;
        final canDirectPdf = supportsPdf &&
            widget.document.mimeType.contains('pdf') &&
            (!needsRasterTransform || (!supportsPwg && !supportsUrf));

        final List<int> jobBytes;
        final String submitMime;
        var submitSettings = settings;
        final effectiveTotalPages =
            _resolvedTotalPages ?? widget.document.pageCount ?? 1;
        if (submitSettings.duplex &&
            effectiveTotalPages <= 1 &&
            _pagesPerSheet == PagesPerSheet.one) {
          submitSettings = submitSettings.copyWith(
            duplex: false,
            duplexMode: DuplexMode.oneSided,
          );
        }

        if (canDirectPdf) {
          // Direct PDF submission; transform PDF bytes structurally if layout settings override defaults
          final rawPdf = await docFile.readAsBytes();
          List<int> resolvedBytes = rawPdf;
          if (needsRasterTransform) {
            try {
              resolvedBytes =
                  PureDartPdfMerger.transformPdfBytes(rawPdf, submitSettings);
              // Orientation/layout is now baked into the PDF MediaBox.
              submitSettings = submitSettings.copyWith(landscape: false);
            } catch (_) {
              resolvedBytes = rawPdf;
            }
          }
          jobBytes = resolvedBytes;
          submitMime = 'application/pdf';
        } else {
          // Rasterized submission (PWG-Raster or PCL)
          printQueueNotifier.updateJobStatus(
            jobId,
            PrintJobStatus.printing,
            message: 'Rasterizing document for Wi-Fi printer...',
          );
          const rasterEngine = DocumentRasterizerEngine();
          final rasterBytes = await rasterEngine.rasterizeDocument(
            filePath: widget.document.filePath,
            mimeType: widget.document.mimeType,
            settings: submitSettings,
            device: targetPrinter,
            jobName: widget.document.name,
            onProgress: (current, total) {
              printQueueNotifier.updateJobStatus(
                jobId,
                PrintJobStatus.printing,
                message: 'Rasterizing sheet $current of $total...',
                sheetsCompleted: current,
              );
            },
          );

          if (supportsPwg) {
            submitMime = 'image/pwg-raster';
            jobBytes = rasterBytes;
          } else if (supportsUrf) {
            submitMime = 'image/urf';
            jobBytes = rasterBytes;
          } else {
            submitMime = caps.documentFormats.isNotEmpty
                ? caps.documentFormats.first
                : 'application/octet-stream';
            jobBytes = rasterBytes;
          }
        }

        final jobIdNum = await ippClient.submitJob(
          printer: targetPrinter,
          capabilities: caps,
          jobName: widget.document.name,
          mimeType: submitMime,
          documentBytes: jobBytes,
          copies: _copies,
          settings: submitSettings,
        );

        printQueueNotifier.updateJobStatus(
          jobId,
          PrintJobStatus.completed,
          message: 'IPP Job #$jobIdNum finished successfully',
        );
      }).catchError((err) {
        printQueueNotifier.updateJobStatus(
          jobId,
          PrintJobStatus.failed,
          message: 'Network Print Error: $err',
        );
      });
    }
  }

  Future<void> _handleExportPdf(BuildContext context) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const exporter = FileExporterService();

    try {
      final savedPath = await exporter.exportDocument(
        widget.document,
        printSettings: _buildCurrentPrintSettings(),
      );
      if (savedPath != null && context.mounted) {
        Navigator.of(context).pop();
        final decodedName = Uri.decodeComponent(savedPath.split('/').last);
        final displayPath = savedPath.contains('/BurePrint/')
            ? 'BurePrint/$decodedName'
            : decodedName;

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'PDF exported successfully to $displayPath',
              style: TextStyle(color: isDark ? Colors.black : Colors.white),
            ),
            backgroundColor: isDark ? Colors.white : Colors.black,
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Failed to export PDF: $e',
              style: TextStyle(color: isDark ? Colors.black : Colors.white),
            ),
            backgroundColor: isDark ? Colors.white : Colors.black,
          ),
        );
      }
    }
  }
}
