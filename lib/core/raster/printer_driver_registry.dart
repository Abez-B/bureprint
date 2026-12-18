import '../../domain/models/printer_device.dart';
import 'drivers/brother_pjl_rasterizer.dart';
import 'drivers/epson_escpr_rasterizer.dart';
import 'drivers/hp_xqx_rasterizer.dart';
import 'drivers/postscript_rasterizer.dart';
import 'drivers/pwg_rasterizer.dart';
import 'drivers/samsung_spl_rasterizer.dart';
import 'drivers/standard_rasterizers.dart';
import 'drivers/tspl_rasterizer.dart';
import 'drivers/zpl_rasterizer.dart';
import 'printer_rasterizer.dart';

/// Central registry managing all brand-specific and standard printer drivers.
class PrinterDriverRegistry {
  static final List<PrinterRasterizer> _drivers = [
    // Brand-specific & thermal protocols take precedence over generic PWG/PCL
    const HpLaserJetP1000Rasterizer(),
    const BrotherPjlRasterizer(),
    const SamsungSplRasterizer(),
    const EpsonEscprRasterizer(),
    const ZplRasterizer(),
    const TsplRasterizer(),
    const EscPosRasterizer(),
    const PostScriptRasterizer(),
    // Universal AirPrint / Mopria / IPP-over-USB driver
    const PwgRasterizer(),
    // Universal PCL3/PCL5e fallback across HP, Canon, Xerox, Lexmark, Kyocera, Ricoh, etc.
    const StandardPclRasterizer(),
  ];

  /// Resolves the optimal driver for a connected printer device, or null if unsupported.
  static PrinterRasterizer? resolveDriver(PrinterDevice device) {
    for (final driver in _drivers) {
      if (driver.canHandle(device)) {
        return driver;
      }
    }
    return null;
  }

  /// Registers a custom driver into the registry (enables plugins/extensions).
  static void registerDriver(PrinterRasterizer driver) {
    _drivers.insert(0, driver);
  }

  /// All supported driver descriptors.
  static List<PrinterRasterizer> get availableDrivers =>
      List.unmodifiable(_drivers);
}
