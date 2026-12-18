import 'package:flutter/material.dart';

import '../../core/raster/printer_driver_registry.dart';
import '../../domain/models/print_request.dart';
import '../../domain/models/printer_device.dart';
import '../printers/printers_provider.dart';
import 'duplex_info_dialog.dart';

/// Current mutable snapshot passed between Print Preview and Print Settings dialogs.
class PrintSettingsDraft {
  PrintSettingsDraft({
    required this.copies,
    required this.collate,
    required this.paperSize,
    required this.landscape,
    PrintOrientation? orientation,
    required this.color,
    required this.duplexMode,
    required this.scalingMode,
    required this.quality,
    required this.pageSelectionMode,
    required this.customPageRange,
    required this.pagesPerSheet,
    required this.totalPages,
    this.hasMixedOrientations = false,
    this.marginMode = MarginMode.standard,
    this.customMarginTopMm = 10.0,
    this.customMarginRightMm = 10.0,
    this.customMarginBottomMm = 10.0,
    this.customMarginLeftMm = 10.0,
  }) : orientation = orientation ??
            (landscape ? PrintOrientation.landscape : PrintOrientation.auto);

  int copies;
  bool collate;
  String paperSize;
  bool landscape;
  PrintOrientation orientation;
  bool hasMixedOrientations;
  bool color;
  DuplexMode duplexMode;
  ScalingMode scalingMode;
  PrintQuality quality;
  PageSelectionMode pageSelectionMode;
  String customPageRange;
  PagesPerSheet pagesPerSheet;
  int totalPages;
  MarginMode marginMode;
  double customMarginTopMm;
  double customMarginRightMm;
  double customMarginBottomMm;
  double customMarginLeftMm;

  static const supportedPaperSizes = [
    'iso_a4_210x297mm',
    'iso_a3_297x420mm',
    'iso_a5_148x210mm',
    'na_letter_8.5x11in',
    'na_legal_8.5x14in',
    'na_tabloid_11x17in',
    'na_index-4x6_4x6in',
    'na_5x7_5x7in',
    'roll_58mm_receipt',
    'roll_80mm_receipt',
  ];

  static String shortPaperName(String raw) {
    final lower = raw.toLowerCase();
    if (lower.contains('a4')) return 'A4';
    if (lower.contains('a3')) return 'A3';
    if (lower.contains('a5')) return 'A5';
    if (lower.contains('letter')) return 'Letter';
    if (lower.contains('legal')) return 'Legal';
    if (lower.contains('tabloid')) return 'Tabloid';
    if (lower.contains('4x6')) return '4×6" Photo';
    if (lower.contains('5x7')) return '5×7" Photo';
    if (lower.contains('58mm')) return '58mm Roll';
    if (lower.contains('80mm')) return '80mm Roll';
    return raw;
  }

  static String fullPaperName(String raw) {
    final lower = raw.toLowerCase();
    if (lower.contains('a4')) return 'A4 (210 × 297 mm)';
    if (lower.contains('a3')) return 'A3 (297 × 420 mm)';
    if (lower.contains('a5')) return 'A5 (148 × 210 mm)';
    if (lower.contains('letter')) return 'US Letter (8.5 × 11 in)';
    if (lower.contains('legal')) return 'US Legal (8.5 × 14 in)';
    if (lower.contains('tabloid')) return 'Tabloid (11 × 17 in)';
    if (lower.contains('4x6')) return 'Photo 4 × 6 in';
    if (lower.contains('5x7')) return 'Photo 5 × 7 in';
    if (lower.contains('58mm')) return '58mm Thermal Receipt';
    if (lower.contains('80mm')) return '80mm Thermal Receipt';
    return raw;
  }

  String get pagesSummary {
    return switch (pageSelectionMode) {
      PageSelectionMode.all => 'All',
      PageSelectionMode.oddOnly => 'Odd only',
      PageSelectionMode.evenOnly => 'Even only',
      PageSelectionMode.custom =>
        customPageRange.trim().isEmpty ? 'Custom' : customPageRange.trim(),
    };
  }

  String get multiPageSummary {
    return switch (pagesPerSheet) {
      PagesPerSheet.one => 'Singly',
      PagesPerSheet.two => '2 pages per sheet (2-Up)',
      PagesPerSheet.four => '4 pages per sheet (4-Up)',
    };
  }

  String get duplexSummary {
    return switch (duplexMode) {
      DuplexMode.oneSided => 'One side only',
      DuplexMode.longEdge => 'Two-sided (Long Edge)',
      DuplexMode.shortEdge => 'Two-sided (Short Edge)',
    };
  }

  String get scalingShortLabel {
    return switch (scalingMode) {
      ScalingMode.fitPrintableArea => 'Scale to fit',
      ScalingMode.fillPage => 'Fill page',
      ScalingMode.originalSize => 'Original size',
      ScalingMode.fitWidth => 'Fit width',
      ScalingMode.fitHeight => 'Fit height',
    };
  }

  String get qualityShortLabel {
    return switch (quality) {
      PrintQuality.draft => 'Draft',
      PrintQuality.normal => 'Normal',
      PrintQuality.high => 'High',
    };
  }

  String get marginsShortLabel {
    return switch (marginMode) {
      MarginMode.standard => 'Standard',
      MarginMode.narrow => 'Narrow Margins',
      MarginMode.none => 'No Margins',
      MarginMode.wide => 'Wide Margins',
      MarginMode.custom => 'Custom Margins',
    };
  }

  String get orientationShortLabel {
    return switch (orientation) {
      PrintOrientation.portrait => 'Portrait',
      PrintOrientation.landscape => 'Landscape',
      PrintOrientation.auto => hasMixedOrientations
          ? 'Auto (Mixed)'
          : (landscape ? 'Landscape' : 'Portrait'),
    };
  }

  String get sizeAndLayoutSummary {
    final base = '$scalingShortLabel | $orientationShortLabel';
    return marginMode == MarginMode.standard
        ? base
        : '$base | $marginsShortLabel';
  }

  String get paperAndPrintingSummary =>
      '${shortPaperName(paperSize)} | $qualityShortLabel | ${color ? "Color" : "B&W"}';
}

/// Modal bottom sheet to pick a destination printer (USB OTG, Wi-Fi, Saved, or Save as PDF).
class PrinterPickerBottomSheet {
  static Future<PrinterDevice?> show(
    BuildContext context, {
    required PrinterRegistryState printerState,
    required PrinterDevice? selectedPrinter,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // Build deduplicated list matching the registry categorization rules.
    final seenIds = <String>{PrinterRegistryNotifier.saveAsPdfPrinter.id};
    final printers = <PrinterDevice>[PrinterRegistryNotifier.saveAsPdfPrinter];

    for (final p in printerState.savedPrinters) {
      if (seenIds.add(p.id)) {
        printers.add(p);
      }
    }

    for (final u in printerState.usbPrinters) {
      final alreadySaved = printerState.savedPrinters.any(
        (sp) => sp.vendorId == u.vendorId && sp.productId == u.productId,
      );
      if (alreadySaved) continue;
      final p = u.toPrinterDevice();
      if (seenIds.add(p.id)) {
        printers.add(p);
      }
    }

    for (final p in printerState.discoveredPrinters) {
      if (p.connectionType != PrinterConnectionType.network) continue;
      if (seenIds.add(p.id)) {
        printers.add(p);
      }
    }

    return showModalBottomSheet<PrinterDevice>(
      context: context,
      isScrollControlled: true,
      backgroundColor: isDark ? const Color(0xFF141414) : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(sheetCtx).size.height * 0.72,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF444444)
                        : const Color(0xFFD0D0D0),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 16, 10),
                  child: Row(
                    children: [
                      const Text(
                        'Select Printer',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        icon: const Icon(Icons.close, size: 20),
                        onPressed: () => Navigator.of(sheetCtx).pop(),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: printers.length,
                    separatorBuilder: (_, __) => const Divider(
                      height: 1,
                      indent: 64,
                    ),
                    itemBuilder: (_, index) {
                      final p = printers[index];
                      final isVirtual = p.id == 'save-as-pdf-virtual';
                      final isUsb =
                          p.connectionType == PrinterConnectionType.usb;
                      final isSelected = selectedPrinter?.id == p.id;
                      final driver = isVirtual
                          ? null
                          : PrinterDriverRegistry.resolveDriver(p);

                      final subtitleParts = <String>[
                        if (isVirtual)
                          'Export to device storage'
                        else
                          isUsb ? 'USB OTG' : 'Wi-Fi / IPP',
                        if (driver != null) driver.displayName,
                      ];

                      return ListTile(
                        leading: Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: isDark
                                ? const Color(0xFF222222)
                                : const Color(0xFFF0F0F0),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            isVirtual
                                ? Icons.download_rounded
                                : (isUsb
                                    ? Icons.usb_rounded
                                    : Icons.wifi_rounded),
                            size: 20,
                            color: isDark ? Colors.white : Colors.black,
                          ),
                        ),
                        title: Text(
                          isVirtual ? 'Save as PDF' : p.name,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 14,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          subtitleParts.join(' · '),
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark
                                ? const Color(0xFF9E9E9E)
                                : const Color(0xFF666666),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: isSelected
                            ? Icon(
                                Icons.check_circle,
                                color: isDark ? Colors.white : Colors.black,
                                size: 22,
                              )
                            : null,
                        onTap: () => Navigator.of(sheetCtx).pop(p),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Clean 6-item Print Settings menu dialog modeled on the simplified Print Settings UI.
class PrintSettingsMenuDialog {
  static Future<void> show(
    BuildContext context, {
    required PrintSettingsDraft draft,
    required VoidCallback onDraftChanged,
    required VoidCallback onSaveAsDefault,
  }) {
    return showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            final isDark = Theme.of(ctx).brightness == Brightness.dark;
            void notifyChanged() {
              onDraftChanged();
              setDialogState(() {});
            }

            return Dialog(
              backgroundColor: isDark ? const Color(0xFF232323) : Colors.white,
              surfaceTintColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(
                  color: isDark
                      ? const Color(0xFF3A3A3A)
                      : const Color(0xFFE0E0E0),
                ),
              ),
              insetPadding:
                  const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: 420,
                  maxHeight: MediaQuery.of(ctx).size.height * 0.82,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 22, 24, 8),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Expanded(
                            child: Text(
                              'Print Settings',
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Close',
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.close, size: 20),
                            onPressed: () => Navigator.of(dialogCtx).pop(),
                          ),
                        ],
                      ),
                    ),
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _SettingsMenuItem(
                              title: 'Copies',
                              subtitle: draft.copies > 1
                                  ? '${draft.copies} · ${draft.collate ? "Collated" : "Grouped"}'
                                  : '${draft.copies}',
                              onTap: () => _showCopiesDialog(
                                ctx,
                                draft: draft,
                                onChanged: notifyChanged,
                              ),
                            ),
                            _SettingsMenuItem(
                              title: 'Pages',
                              subtitle: draft.pagesSummary,
                              onTap: () => _showPagesDialog(
                                ctx,
                                draft: draft,
                                onChanged: notifyChanged,
                              ),
                            ),
                            _SettingsMenuItem(
                              title: 'Multi-Page Printing',
                              subtitle: draft.multiPageSummary,
                              onTap: () => _showMultiPageDialog(
                                ctx,
                                draft: draft,
                                onChanged: notifyChanged,
                              ),
                            ),
                            _SettingsMenuItem(
                              title: 'Double-Sided Printing',
                              subtitle: draft.duplexSummary,
                              onTap: () => _showDuplexDialog(
                                ctx,
                                draft: draft,
                                onChanged: notifyChanged,
                              ),
                            ),
                            _SettingsMenuItem(
                              title: 'Size and Layout Options',
                              subtitle: draft.sizeAndLayoutSummary,
                              onTap: () => _showSizeAndLayoutDialog(
                                ctx,
                                draft: draft,
                                onChanged: notifyChanged,
                              ),
                            ),
                            _SettingsMenuItem(
                              title: 'Paper and Printing Options',
                              subtitle: draft.paperAndPrintingSummary,
                              onTap: () => _showPaperAndPrintingDialog(
                                ctx,
                                draft: draft,
                                onChanged: notifyChanged,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const Divider(height: 1),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 8),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Flexible(
                            child: TextButton.icon(
                              onPressed: () {
                                Navigator.of(dialogCtx).pop();
                                onSaveAsDefault();
                              },
                              icon:
                                  const Icon(Icons.bookmark_outline, size: 17),
                              label: const Text(
                                'Save Default',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            onPressed: () => Navigator.of(dialogCtx).pop(),
                            child: const Text('Done'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  static Future<void> _showCopiesDialog(
    BuildContext context, {
    required PrintSettingsDraft draft,
    required VoidCallback onChanged,
  }) {
    return showDialog<void>(
      context: context,
      builder: (dlgCtx) => _CopiesSelectionDialog(
        draft: draft,
        onChanged: onChanged,
      ),
    );
  }

  static Future<void> _showPagesDialog(
    BuildContext context, {
    required PrintSettingsDraft draft,
    required VoidCallback onChanged,
  }) {
    return showDialog<void>(
      context: context,
      builder: (dlgCtx) => _PagesSelectionDialog(
        draft: draft,
        onChanged: onChanged,
      ),
    );
  }

  static Future<void> _showMultiPageDialog(
    BuildContext context, {
    required PrintSettingsDraft draft,
    required VoidCallback onChanged,
  }) {
    return showDialog<void>(
      context: context,
      builder: (dlgCtx) {
        final isDark = Theme.of(dlgCtx).brightness == Brightness.dark;
        return AlertDialog(
          backgroundColor: isDark ? const Color(0xFF232323) : Colors.white,
          surfaceTintColor: Colors.transparent,
          title: const Text('Multi-Page Printing'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _RadioOptionTile(
                  title: 'Singly (1 page per sheet)',
                  selected: draft.pagesPerSheet == PagesPerSheet.one,
                  onTap: () {
                    draft.pagesPerSheet = PagesPerSheet.one;
                    onChanged();
                    Navigator.of(dlgCtx).pop();
                  },
                ),
                _RadioOptionTile(
                  title: '2 pages per sheet (2-Up)',
                  selected: draft.pagesPerSheet == PagesPerSheet.two,
                  onTap: () {
                    draft.pagesPerSheet = PagesPerSheet.two;
                    onChanged();
                    Navigator.of(dlgCtx).pop();
                  },
                ),
                _RadioOptionTile(
                  title: '4 pages per sheet (4-Up)',
                  selected: draft.pagesPerSheet == PagesPerSheet.four,
                  onTap: () {
                    draft.pagesPerSheet = PagesPerSheet.four;
                    onChanged();
                    Navigator.of(dlgCtx).pop();
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dlgCtx).pop(),
              child: const Text('Cancel'),
            ),
          ],
        );
      },
    );
  }

  static Future<void> _showDuplexDialog(
    BuildContext context, {
    required PrintSettingsDraft draft,
    required VoidCallback onChanged,
  }) {
    return showDialog<void>(
      context: context,
      builder: (dlgCtx) {
        final isDark = Theme.of(dlgCtx).brightness == Brightness.dark;
        return AlertDialog(
          backgroundColor: isDark ? const Color(0xFF232323) : Colors.white,
          surfaceTintColor: Colors.transparent,
          title: Row(
            children: [
              const Expanded(child: Text('Double-Sided Printing')),
              IconButton(
                tooltip: 'How manual duplex works',
                icon: const Icon(Icons.help_outline, size: 20),
                onPressed: () => DuplexInfoDialog.show(context),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final mode in DuplexMode.values)
                  _RadioOptionTile(
                    title: mode == DuplexMode.oneSided
                        ? 'One side only'
                        : mode.displayName,
                    selected: draft.duplexMode == mode,
                    onTap: () {
                      draft.duplexMode = mode;
                      onChanged();
                      Navigator.of(dlgCtx).pop();
                    },
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dlgCtx).pop(),
              child: const Text('Cancel'),
            ),
          ],
        );
      },
    );
  }

  static Future<void> _showSizeAndLayoutDialog(
    BuildContext context, {
    required PrintSettingsDraft draft,
    required VoidCallback onChanged,
  }) {
    return showDialog<void>(
      context: context,
      builder: (dlgCtx) {
        return StatefulBuilder(
          builder: (ctx, setLocal) {
            final isDark = Theme.of(ctx).brightness == Brightness.dark;
            return AlertDialog(
              backgroundColor: isDark ? const Color(0xFF232323) : Colors.white,
              surfaceTintColor: Colors.transparent,
              title: const Text('Size and Layout Options'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'ORIENTATION',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8,
                        color: isDark
                            ? const Color(0xFF9E9E9E)
                            : const Color(0xFF666666),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Builder(
                      builder: (layoutCtx) {
                        final availWidth =
                            (MediaQuery.sizeOf(layoutCtx).width - 104)
                                .clamp(180.0, 420.0);
                        final useVerticalList = availWidth < 210;
                        final buttons = [
                          _SegmentChoiceButton(
                            icon: Icons.auto_awesome_outlined,
                            label: 'Auto',
                            stacked: !useVerticalList,
                            selected:
                                draft.orientation == PrintOrientation.auto,
                            onTap: () {
                              draft.orientation = PrintOrientation.auto;
                              draft.landscape = false;
                              onChanged();
                              setLocal(() {});
                            },
                          ),
                          _SegmentChoiceButton(
                            icon: Icons.stay_current_portrait,
                            label: 'Portrait',
                            stacked: !useVerticalList,
                            selected:
                                draft.orientation == PrintOrientation.portrait,
                            onTap: () {
                              draft.orientation = PrintOrientation.portrait;
                              draft.landscape = false;
                              onChanged();
                              setLocal(() {});
                            },
                          ),
                          _SegmentChoiceButton(
                            icon: Icons.stay_current_landscape,
                            label: 'Landscape',
                            stacked: !useVerticalList,
                            selected:
                                draft.orientation == PrintOrientation.landscape,
                            onTap: () {
                              draft.orientation = PrintOrientation.landscape;
                              draft.landscape = true;
                              onChanged();
                              setLocal(() {});
                            },
                          ),
                        ];

                        if (useVerticalList) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (int i = 0; i < buttons.length; i++) ...[
                                if (i > 0) const SizedBox(height: 6),
                                buttons[i],
                              ],
                            ],
                          );
                        }

                        return Row(
                          children: [
                            Expanded(child: buttons[0]),
                            const SizedBox(width: 8),
                            Expanded(child: buttons[1]),
                            const SizedBox(width: 8),
                            Expanded(child: buttons[2]),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'SCALING',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8,
                        color: isDark
                            ? const Color(0xFF9E9E9E)
                            : const Color(0xFF666666),
                      ),
                    ),
                    const SizedBox(height: 6),
                    for (final mode in ScalingMode.values)
                      _RadioOptionTile(
                        title: mode.displayName,
                        selected: draft.scalingMode == mode,
                        onTap: () {
                          draft.scalingMode = mode;
                          onChanged();
                          setLocal(() {});
                        },
                      ),
                    const SizedBox(height: 16),
                    Text(
                      'MARGINS',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8,
                        color: isDark
                            ? const Color(0xFF9E9E9E)
                            : const Color(0xFF666666),
                      ),
                    ),
                    const SizedBox(height: 6),
                    for (final margin in MarginMode.values)
                      _RadioOptionTile(
                        title: margin.displayName,
                        selected: draft.marginMode == margin,
                        onTap: () {
                          draft.marginMode = margin;
                          onChanged();
                          setLocal(() {});
                        },
                      ),
                    if (draft.marginMode == MarginMode.custom) ...[
                      const SizedBox(height: 8),
                      _CustomMarginRow(
                        label: 'Top (mm)',
                        value: draft.customMarginTopMm,
                        onChanged: (v) {
                          draft.customMarginTopMm = v;
                          onChanged();
                          setLocal(() {});
                        },
                      ),
                      _CustomMarginRow(
                        label: 'Bottom (mm)',
                        value: draft.customMarginBottomMm,
                        onChanged: (v) {
                          draft.customMarginBottomMm = v;
                          onChanged();
                          setLocal(() {});
                        },
                      ),
                      _CustomMarginRow(
                        label: 'Left (mm)',
                        value: draft.customMarginLeftMm,
                        onChanged: (v) {
                          draft.customMarginLeftMm = v;
                          onChanged();
                          setLocal(() {});
                        },
                      ),
                      _CustomMarginRow(
                        label: 'Right (mm)',
                        value: draft.customMarginRightMm,
                        onChanged: (v) {
                          draft.customMarginRightMm = v;
                          onChanged();
                          setLocal(() {});
                        },
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dlgCtx).pop(),
                  child: const Text('Done'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  static Future<void> _showPaperAndPrintingDialog(
    BuildContext context, {
    required PrintSettingsDraft draft,
    required VoidCallback onChanged,
  }) {
    return showDialog<void>(
      context: context,
      builder: (dlgCtx) {
        return StatefulBuilder(
          builder: (ctx, setLocal) {
            final isDark = Theme.of(ctx).brightness == Brightness.dark;
            return AlertDialog(
              backgroundColor: isDark ? const Color(0xFF232323) : Colors.white,
              surfaceTintColor: Colors.transparent,
              title: const Text('Paper and Printing Options'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'COLOR MODE',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8,
                        color: isDark
                            ? const Color(0xFF9E9E9E)
                            : const Color(0xFF666666),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: _SegmentChoiceButton(
                            icon: Icons.contrast,
                            label: 'Black & White',
                            selected: !draft.color,
                            onTap: () {
                              draft.color = false;
                              onChanged();
                              setLocal(() {});
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _SegmentChoiceButton(
                            icon: Icons.palette_outlined,
                            label: 'Color',
                            selected: draft.color,
                            onTap: () {
                              draft.color = true;
                              onChanged();
                              setLocal(() {});
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'PRINT QUALITY',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8,
                        color: isDark
                            ? const Color(0xFF9E9E9E)
                            : const Color(0xFF666666),
                      ),
                    ),
                    const SizedBox(height: 6),
                    for (final q in PrintQuality.values)
                      _RadioOptionTile(
                        title: q.displayName,
                        selected: draft.quality == q,
                        onTap: () {
                          draft.quality = q;
                          onChanged();
                          setLocal(() {});
                        },
                      ),
                    const SizedBox(height: 16),
                    Text(
                      'PAPER SIZE',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8,
                        color: isDark
                            ? const Color(0xFF9E9E9E)
                            : const Color(0xFF666666),
                      ),
                    ),
                    const SizedBox(height: 6),
                    for (final size in PrintSettingsDraft.supportedPaperSizes)
                      _RadioOptionTile(
                        title: PrintSettingsDraft.fullPaperName(size),
                        selected: draft.paperSize == size,
                        onTap: () {
                          draft.paperSize = size;
                          onChanged();
                          setLocal(() {});
                        },
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dlgCtx).pop(),
                  child: const Text('Done'),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _CustomMarginRow extends StatelessWidget {
  const _CustomMarginRow({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final double value;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: const TextStyle(fontSize: 13)),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.remove_circle_outline, size: 18),
            onPressed: value >= 1.0
                ? () => onChanged((value - 1.0).clamp(0.0, 50.0))
                : null,
          ),
          SizedBox(
            width: 44,
            child: Text(
              '${value.toStringAsFixed(0)} mm',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.add_circle_outline, size: 18),
            onPressed: value <= 49.0
                ? () => onChanged((value + 1.0).clamp(0.0, 50.0))
                : null,
          ),
        ],
      ),
    );
  }
}

class _SettingsMenuItem extends StatelessWidget {
  const _SettingsMenuItem({
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 2),
      title: Text(
        title,
        style: const TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w500,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: TextStyle(
          fontSize: 13.5,
          color: isDark ? const Color(0xFFB5B5B5) : const Color(0xFF666666),
        ),
      ),
      trailing: Icon(
        Icons.chevron_right,
        size: 18,
        color: isDark ? const Color(0xFF777777) : const Color(0xFF999999),
      ),
      onTap: onTap,
    );
  }
}

class _RadioOptionTile extends StatelessWidget {
  const _RadioOptionTile({
    required this.title,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      leading: Icon(
        selected ? Icons.radio_button_checked : Icons.radio_button_off,
        size: 20,
        color: selected
            ? (isDark ? Colors.white : Colors.black)
            : (isDark ? const Color(0xFF777777) : const Color(0xFF888888)),
      ),
      title: Text(
        title,
        style: TextStyle(
          fontSize: 14,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
        ),
      ),
      onTap: onTap,
    );
  }
}

class _SegmentChoiceButton extends StatelessWidget {
  const _SegmentChoiceButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.stacked = false,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool stacked;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final selectedBg = isDark ? Colors.white : Colors.black;
    final selectedFg = isDark ? Colors.black : Colors.white;
    final unselectedBg =
        isDark ? const Color(0xFF2E2E2E) : const Color(0xFFF3F3F3);
    final unselectedFg = isDark ? Colors.white70 : Colors.black87;
    final fg = selected ? selectedFg : unselectedFg;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: stacked ? 6 : 10,
          vertical: stacked ? 10 : 10,
        ),
        decoration: BoxDecoration(
          color: selected ? selectedBg : unselectedBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected
                ? selectedBg
                : (isDark ? const Color(0xFF444444) : const Color(0xFFD5D5D5)),
          ),
        ),
        child: stacked
            ? Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 18, color: fg),
                  const SizedBox(height: 5),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: fg,
                      ),
                    ),
                  ),
                ],
              )
            : Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 16, color: fg),
                  const SizedBox(width: 6),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        label,
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: fg,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

class _PagesSelectionDialog extends StatefulWidget {
  const _PagesSelectionDialog({
    required this.draft,
    required this.onChanged,
  });

  final PrintSettingsDraft draft;
  final VoidCallback onChanged;

  @override
  State<_PagesSelectionDialog> createState() => _PagesSelectionDialogState();
}

class _PagesSelectionDialogState extends State<_PagesSelectionDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.draft.customPageRange);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final draft = widget.draft;
    return AlertDialog(
      backgroundColor: isDark ? const Color(0xFF232323) : Colors.white,
      surfaceTintColor: Colors.transparent,
      title: Text('Pages (${draft.totalPages} total)'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final mode in PageSelectionMode.values)
              _RadioOptionTile(
                title: mode.displayName,
                selected: draft.pageSelectionMode == mode,
                onTap: () {
                  draft.pageSelectionMode = mode;
                  widget.onChanged();
                  if (mode != PageSelectionMode.custom) {
                    Navigator.of(context).pop();
                  } else {
                    setState(() {});
                  }
                },
              ),
            if (draft.pageSelectionMode == PageSelectionMode.custom) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _controller,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: 'Page range',
                  hintText: 'e.g. 1-3, 5 (max ${draft.totalPages})',
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (val) {
                  draft.customPageRange = val;
                  widget.onChanged();
                },
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            if (draft.pageSelectionMode == PageSelectionMode.custom) {
              draft.customPageRange = _controller.text.trim();
              widget.onChanged();
            }
            Navigator.of(context).pop();
          },
          child: const Text('Done'),
        ),
      ],
    );
  }
}

class _CopiesSelectionDialog extends StatefulWidget {
  const _CopiesSelectionDialog({
    required this.draft,
    required this.onChanged,
  });

  final PrintSettingsDraft draft;
  final VoidCallback onChanged;

  @override
  State<_CopiesSelectionDialog> createState() => _CopiesSelectionDialogState();
}

class _CopiesSelectionDialogState extends State<_CopiesSelectionDialog> {
  void _setCopies(int next) {
    final clamped = next.clamp(1, 99);
    if (clamped == widget.draft.copies) return;
    widget.draft.copies = clamped;
    widget.onChanged();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final draft = widget.draft;
    final cardBg = isDark ? const Color(0xFF2C2C2C) : const Color(0xFFF5F5F5);
    final borderClr =
        isDark ? const Color(0xFF3E3E3E) : const Color(0xFFE0E0E0);
    final mutedClr = isDark ? const Color(0xFF9E9E9E) : const Color(0xFF666666);

    return AlertDialog(
      backgroundColor: isDark ? const Color(0xFF232323) : Colors.white,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      titlePadding: const EdgeInsets.fromLTRB(24, 20, 20, 8),
      contentPadding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
      title: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          const Text(
            'Copies',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: borderClr),
            ),
            child: Text(
              '1–99',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: mutedClr,
              ),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Main Stepper Card
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: borderClr),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton.outlined(
                    tooltip: 'Decrease copies',
                    style: IconButton.styleFrom(
                      minimumSize: const Size(44, 44),
                    ),
                    onPressed: draft.copies > 1
                        ? () => _setCopies(draft.copies - 1)
                        : null,
                    icon: const Icon(Icons.remove),
                  ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${draft.copies}',
                        style: const TextStyle(
                          fontSize: 32,
                          fontWeight: FontWeight.w800,
                          height: 1.05,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        draft.copies == 1 ? 'copy' : 'copies',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: mutedClr,
                        ),
                      ),
                    ],
                  ),
                  IconButton.outlined(
                    tooltip: 'Increase copies',
                    style: IconButton.styleFrom(
                      minimumSize: const Size(44, 44),
                    ),
                    onPressed: draft.copies < 99
                        ? () => _setCopies(draft.copies + 1)
                        : null,
                    icon: const Icon(Icons.add),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'QUICK SELECT',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.8,
                color: mutedClr,
              ),
            ),
            const SizedBox(height: 8),
            // Single clean row for presets without awkward wrapping
            Row(
              children: [
                for (final preset in const [1, 2, 3, 5, 10])
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(right: preset == 10 ? 0 : 6),
                      child: InkWell(
                        onTap: () => _setCopies(preset),
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          decoration: BoxDecoration(
                            color: draft.copies == preset
                                ? (isDark ? Colors.white : Colors.black)
                                : cardBg,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: draft.copies == preset
                                  ? (isDark ? Colors.white : Colors.black)
                                  : borderClr,
                            ),
                          ),
                          child: Center(
                            child: Text(
                              '$preset',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: draft.copies == preset
                                    ? (isDark ? Colors.black : Colors.white)
                                    : (isDark
                                        ? Colors.white70
                                        : Colors.black87),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            // Collation toggle card (always laid out cleanly without modal height jumps)
            Material(
              color: cardBg,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: borderClr),
              ),
              clipBehavior: Clip.antiAlias,
              child: SwitchListTile(
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                dense: true,
                title: Text(
                  'Collate Copies',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: draft.copies > 1
                        ? (isDark ? Colors.white : Colors.black)
                        : mutedClr,
                  ),
                ),
                subtitle: Text(
                  draft.copies <= 1
                      ? 'Available for 2 or more copies'
                      : (draft.collate
                          ? 'Sets: (1, 2, 3), (1, 2, 3)'
                          : 'Grouped: (1, 1), (2, 2), (3, 3)'),
                  style: TextStyle(fontSize: 11.5, color: mutedClr),
                ),
                value: draft.collate,
                onChanged: draft.copies > 1
                    ? (val) {
                        draft.collate = val;
                        widget.onChanged();
                        setState(() {});
                      }
                    : null,
              ),
            ),
          ],
        ),
      ),
      actions: [
        if (draft.copies > 1)
          TextButton(
            onPressed: () => _setCopies(1),
            child: const Text('Reset'),
          ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Done'),
        ),
      ],
    );
  }
}
