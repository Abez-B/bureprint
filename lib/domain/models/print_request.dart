import 'package:flutter/foundation.dart';

enum DuplexMode {
  oneSided,
  longEdge,
  shortEdge;

  String get displayName => switch (this) {
        DuplexMode.oneSided => 'One-Sided',
        DuplexMode.longEdge => 'Two-Sided (Long Edge)',
        DuplexMode.shortEdge => 'Two-Sided (Short Edge)',
      };
}

enum ScalingMode {
  fitPrintableArea,
  fillPage,
  originalSize,
  fitWidth,
  fitHeight;

  String get displayName => switch (this) {
        ScalingMode.fitPrintableArea => 'Fit to Printable Area (Best Fit)',
        ScalingMode.fillPage => 'Fill Entire Page (Crop Edge Margins)',
        ScalingMode.originalSize => '100% Original Size (No Scaling)',
        ScalingMode.fitWidth => 'Fit to Page Width',
        ScalingMode.fitHeight => 'Fit to Page Height',
      };
}

enum PrintQuality {
  draft,
  normal,
  high;

  String get displayName => switch (this) {
        PrintQuality.draft => 'Draft (Fast / Low Ink)',
        PrintQuality.normal => 'Normal (Standard)',
        PrintQuality.high => 'High Quality (Photo / Best)',
      };
}

enum PageSelectionMode {
  all,
  oddOnly,
  evenOnly,
  custom;

  String get displayName => switch (this) {
        PageSelectionMode.all => 'All Pages',
        PageSelectionMode.oddOnly => 'Odd Pages Only',
        PageSelectionMode.evenOnly => 'Even Pages Only',
        PageSelectionMode.custom => 'Custom Range',
      };
}

enum PagesPerSheet {
  one,
  two,
  four;

  int get count => switch (this) {
        PagesPerSheet.one => 1,
        PagesPerSheet.two => 2,
        PagesPerSheet.four => 4,
      };

  String get displayName => switch (this) {
        PagesPerSheet.one => '1 page per sheet',
        PagesPerSheet.two => '2 pages per sheet (2-Up)',
        PagesPerSheet.four => '4 pages per sheet (4-Up)',
      };
}

enum MarginMode {
  standard,
  narrow,
  none,
  wide,
  custom;

  String get displayName => switch (this) {
        MarginMode.standard => 'Standard (6 mm)',
        MarginMode.narrow => 'Narrow (3 mm)',
        MarginMode.none => 'Borderless / None (0 mm)',
        MarginMode.wide => 'Wide (15 mm)',
        MarginMode.custom => 'Custom Margins',
      };
}

enum PrintOrientation {
  auto,
  portrait,
  landscape;

  String get displayName => switch (this) {
        PrintOrientation.auto => 'Auto (Original Per Page)',
        PrintOrientation.portrait => 'Portrait',
        PrintOrientation.landscape => 'Landscape',
      };
}

/// Physical dimensions and aspect ratio for standard paper sizes.
@immutable
class PaperDimensions {
  const PaperDimensions({
    required this.widthMm,
    required this.heightMm,
  });

  final double widthMm;
  final double heightMm;

  /// Aspect ratio (width / height) in portrait orientation.
  double get portraitAspectRatio => widthMm / heightMm;

  /// Aspect ratio in landscape orientation.
  double get landscapeAspectRatio => heightMm / widthMm;

  /// Resolves standard PaperDimensions for an IPP paper size string.
  static PaperDimensions fromPaperSize(String paperSize) {
    final lower = paperSize.toLowerCase();
    if (lower.contains('a3')) {
      return const PaperDimensions(widthMm: 297, heightMm: 420);
    }
    if (lower.contains('a5')) {
      return const PaperDimensions(widthMm: 148, heightMm: 210);
    }
    if (lower.contains('letter')) {
      return const PaperDimensions(widthMm: 215.9, heightMm: 279.4);
    }
    if (lower.contains('legal')) {
      return const PaperDimensions(widthMm: 215.9, heightMm: 355.6);
    }
    if (lower.contains('tabloid')) {
      return const PaperDimensions(widthMm: 279.4, heightMm: 431.8);
    }
    if (lower.contains('4x6')) {
      return const PaperDimensions(widthMm: 101.6, heightMm: 152.4);
    }
    if (lower.contains('5x7')) {
      return const PaperDimensions(widthMm: 127.0, heightMm: 177.8);
    }
    // Default: ISO A4 (210 x 297 mm)
    return const PaperDimensions(widthMm: 210, heightMm: 297);
  }
}

@immutable
class PrintSettings {
  const PrintSettings({
    this.copies = 1,
    this.paperSize = 'iso_a4_210x297mm',
    this.landscape = false,
    PrintOrientation? orientation,
    this.color = true,
    this.duplex = false,
    this.duplexMode = DuplexMode.oneSided,
    this.quality = PrintQuality.normal,
    this.pageSelectionMode = PageSelectionMode.all,
    this.customPageRange = '',
    this.firstPage = 1,
    this.lastPage,
    this.scalingFitToPage = true,
    this.scalingMode = ScalingMode.fitPrintableArea,
    this.pagesPerSheet = PagesPerSheet.one,
    this.marginMode = MarginMode.standard,
    this.customMarginTopMm = 10.0,
    this.customMarginRightMm = 10.0,
    this.customMarginBottomMm = 10.0,
    this.customMarginLeftMm = 10.0,
  }) : orientation = orientation ??
            (landscape ? PrintOrientation.landscape : PrintOrientation.auto);

  final int copies;
  final String paperSize;
  final bool landscape;
  final PrintOrientation orientation;
  final bool color;
  final bool duplex;
  final DuplexMode duplexMode;
  final PrintQuality quality;
  final PageSelectionMode pageSelectionMode;
  final String customPageRange;
  final int firstPage;
  final int? lastPage;
  final bool scalingFitToPage;
  final ScalingMode scalingMode;
  final PagesPerSheet pagesPerSheet;
  final MarginMode marginMode;
  final double customMarginTopMm;
  final double customMarginRightMm;
  final double customMarginBottomMm;
  final double customMarginLeftMm;

  /// Effective margin insets in millimeters for the active [marginMode].
  ({double top, double right, double bottom, double left})
      get resolvedMarginsMm {
    return switch (marginMode) {
      MarginMode.standard => (top: 6.0, right: 6.0, bottom: 6.0, left: 6.0),
      MarginMode.narrow => (top: 3.0, right: 3.0, bottom: 3.0, left: 3.0),
      MarginMode.none => (top: 0.0, right: 0.0, bottom: 0.0, left: 0.0),
      MarginMode.wide => (top: 15.0, right: 15.0, bottom: 15.0, left: 15.0),
      MarginMode.custom => (
          top: customMarginTopMm.clamp(0.0, 50.0),
          right: customMarginRightMm.clamp(0.0, 50.0),
          bottom: customMarginBottomMm.clamp(0.0, 50.0),
          left: customMarginLeftMm.clamp(0.0, 50.0),
        ),
    };
  }

  PrintSettings copyWith({
    int? copies,
    String? paperSize,
    bool? landscape,
    PrintOrientation? orientation,
    bool? color,
    bool? duplex,
    DuplexMode? duplexMode,
    PrintQuality? quality,
    PageSelectionMode? pageSelectionMode,
    String? customPageRange,
    int? firstPage,
    int? lastPage,
    bool? scalingFitToPage,
    ScalingMode? scalingMode,
    PagesPerSheet? pagesPerSheet,
    MarginMode? marginMode,
    double? customMarginTopMm,
    double? customMarginRightMm,
    double? customMarginBottomMm,
    double? customMarginLeftMm,
  }) {
    final resolvedOrientation = orientation ??
        (landscape != null
            ? (landscape
                ? PrintOrientation.landscape
                : PrintOrientation.portrait)
            : this.orientation);
    final resolvedLandscape =
        landscape ?? (resolvedOrientation == PrintOrientation.landscape);
    return PrintSettings(
      copies: copies ?? this.copies,
      paperSize: paperSize ?? this.paperSize,
      landscape: resolvedLandscape,
      orientation: resolvedOrientation,
      color: color ?? this.color,
      duplex: duplex ?? this.duplex,
      duplexMode: duplexMode ?? this.duplexMode,
      quality: quality ?? this.quality,
      pageSelectionMode: pageSelectionMode ?? this.pageSelectionMode,
      customPageRange: customPageRange ?? this.customPageRange,
      firstPage: firstPage ?? this.firstPage,
      lastPage: lastPage ?? this.lastPage,
      scalingFitToPage: scalingFitToPage ?? this.scalingFitToPage,
      scalingMode: scalingMode ?? this.scalingMode,
      pagesPerSheet: pagesPerSheet ?? this.pagesPerSheet,
      marginMode: marginMode ?? this.marginMode,
      customMarginTopMm: customMarginTopMm ?? this.customMarginTopMm,
      customMarginRightMm: customMarginRightMm ?? this.customMarginRightMm,
      customMarginBottomMm: customMarginBottomMm ?? this.customMarginBottomMm,
      customMarginLeftMm: customMarginLeftMm ?? this.customMarginLeftMm,
    );
  }

  Map<String, dynamic> toJson() => {
        'copies': copies,
        'paperSize': paperSize,
        'landscape': landscape,
        'orientation': orientation.name,
        'color': color,
        'duplex': duplex,
        'duplexMode': duplexMode.name,
        'quality': quality.name,
        'pageSelectionMode': pageSelectionMode.name,
        'customPageRange': customPageRange,
        'firstPage': firstPage,
        if (lastPage != null) 'lastPage': lastPage,
        'scalingFitToPage': scalingFitToPage,
        'scalingMode': scalingMode.name,
        'pagesPerSheet': pagesPerSheet.name,
        'marginMode': marginMode.name,
        'customMarginTopMm': customMarginTopMm,
        'customMarginRightMm': customMarginRightMm,
        'customMarginBottomMm': customMarginBottomMm,
        'customMarginLeftMm': customMarginLeftMm,
      };

  factory PrintSettings.fromJson(Map<String, dynamic> json) {
    final legacyLandscape = json['landscape'] as bool? ?? false;
    final parsedOrientation = json['orientation'] != null
        ? PrintOrientation.values.byName(json['orientation'] as String)
        : (legacyLandscape
            ? PrintOrientation.landscape
            : PrintOrientation.auto);
    return PrintSettings(
      copies: json['copies'] as int? ?? 1,
      paperSize: json['paperSize'] as String? ?? 'iso_a4_210x297mm',
      landscape:
          legacyLandscape || parsedOrientation == PrintOrientation.landscape,
      orientation: parsedOrientation,
      color: json['color'] as bool? ?? true,
      duplex: json['duplex'] as bool? ?? false,
      duplexMode: json['duplexMode'] != null
          ? DuplexMode.values.byName(json['duplexMode'] as String)
          : DuplexMode.oneSided,
      quality: json['quality'] != null
          ? PrintQuality.values.byName(json['quality'] as String)
          : PrintQuality.normal,
      pageSelectionMode: json['pageSelectionMode'] != null
          ? PageSelectionMode.values.byName(json['pageSelectionMode'] as String)
          : PageSelectionMode.all,
      customPageRange: json['customPageRange'] as String? ?? '',
      firstPage: json['firstPage'] as int? ?? 1,
      lastPage: json['lastPage'] as int?,
      scalingFitToPage: json['scalingFitToPage'] as bool? ?? true,
      scalingMode: json['scalingMode'] != null
          ? ScalingMode.values.byName(json['scalingMode'] as String)
          : ScalingMode.fitPrintableArea,
      pagesPerSheet: json['pagesPerSheet'] != null
          ? PagesPerSheet.values.byName(json['pagesPerSheet'] as String)
          : PagesPerSheet.one,
      marginMode: json['marginMode'] != null
          ? MarginMode.values.byName(json['marginMode'] as String)
          : MarginMode.standard,
      customMarginTopMm:
          (json['customMarginTopMm'] as num?)?.toDouble() ?? 10.0,
      customMarginRightMm:
          (json['customMarginRightMm'] as num?)?.toDouble() ?? 10.0,
      customMarginBottomMm:
          (json['customMarginBottomMm'] as num?)?.toDouble() ?? 10.0,
      customMarginLeftMm:
          (json['customMarginLeftMm'] as num?)?.toDouble() ?? 10.0,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PrintSettings &&
          runtimeType == other.runtimeType &&
          copies == other.copies &&
          paperSize == other.paperSize &&
          landscape == other.landscape &&
          orientation == other.orientation &&
          color == other.color &&
          duplex == other.duplex &&
          duplexMode == other.duplexMode &&
          quality == other.quality &&
          pageSelectionMode == other.pageSelectionMode &&
          customPageRange == other.customPageRange &&
          firstPage == other.firstPage &&
          lastPage == other.lastPage &&
          scalingFitToPage == other.scalingFitToPage &&
          scalingMode == other.scalingMode &&
          pagesPerSheet == other.pagesPerSheet &&
          marginMode == other.marginMode &&
          customMarginTopMm == other.customMarginTopMm &&
          customMarginRightMm == other.customMarginRightMm &&
          customMarginBottomMm == other.customMarginBottomMm &&
          customMarginLeftMm == other.customMarginLeftMm;

  @override
  int get hashCode => Object.hashAll([
        copies,
        paperSize,
        landscape,
        orientation,
        color,
        duplex,
        duplexMode,
        quality,
        pageSelectionMode,
        customPageRange,
        firstPage,
        lastPage,
        scalingFitToPage,
        scalingMode,
        pagesPerSheet,
        marginMode,
        customMarginTopMm,
        customMarginRightMm,
        customMarginBottomMm,
        customMarginLeftMm,
      ]);
}

@immutable
class PrintRequest {
  const PrintRequest({
    required this.jobName,
    required this.filePath,
    required this.mimeType,
    required this.printerId,
    this.settings = const PrintSettings(),
  });

  final String jobName;
  final String filePath;
  final String mimeType;
  final String printerId;
  final PrintSettings settings;

  PrintRequest copyWith({
    String? jobName,
    String? filePath,
    String? mimeType,
    String? printerId,
    PrintSettings? settings,
  }) {
    return PrintRequest(
      jobName: jobName ?? this.jobName,
      filePath: filePath ?? this.filePath,
      mimeType: mimeType ?? this.mimeType,
      printerId: printerId ?? this.printerId,
      settings: settings ?? this.settings,
    );
  }

  Map<String, dynamic> toJson() => {
        'jobName': jobName,
        'filePath': filePath,
        'mimeType': mimeType,
        'printerId': printerId,
        'settings': settings.toJson(),
      };

  factory PrintRequest.fromJson(Map<String, dynamic> json) {
    return PrintRequest(
      jobName: json['jobName'] as String,
      filePath: json['filePath'] as String,
      mimeType: json['mimeType'] as String,
      printerId: json['printerId'] as String,
      settings:
          PrintSettings.fromJson(json['settings'] as Map<String, dynamic>),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PrintRequest &&
          runtimeType == other.runtimeType &&
          jobName == other.jobName &&
          filePath == other.filePath &&
          mimeType == other.mimeType &&
          printerId == other.printerId &&
          settings == other.settings;

  @override
  int get hashCode =>
      Object.hash(jobName, filePath, mimeType, printerId, settings);
}
