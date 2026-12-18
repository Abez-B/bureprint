import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Manages optional HP LaserJet ZjStream/XQX cold-boot firmware files
/// (`sihpP1005.dl`, `sihpP1006.dl`, `sihpP1505.dl`).
///
/// Lookup order preserves full out-of-the-box support when firmware is bundled
/// while keeping F-Droid / FOSS builds cleanly functional via user-imported `.dl`
/// files cached in app-private storage:
/// 1. User-imported firmware file in app storage
/// 2. Bundled Flutter asset under `assets/firmware/` (if present in build)
class HpFirmwareStore {
  const HpFirmwareStore({Directory? baseDirectory})
      : _baseDirectory = baseDirectory;

  final Directory? _baseDirectory;

  static const int hpVendorId = 0x03F0;
  static const int maxFirmwareBytes = 5 * 1024 * 1024;

  static const Map<int, String> _productFirmwareMap = {
    0x3D17: 'sihpP1005.dl', // HP LaserJet P1005
    0x4817: 'sihpP1005.dl', // HP LaserJet P1007
    0x3E17: 'sihpP1006.dl', // HP LaserJet P1006
    0x4917: 'sihpP1006.dl', // HP LaserJet P1008
    0x3F17: 'sihpP1505.dl', // HP LaserJet P1505
    0x4017: 'sihpP1505.dl', // HP LaserJet P1505n
  };

  static const Map<String, String> _canonicalFilenames = {
    'sihpp1005.dl': 'sihpP1005.dl',
    'sihpp1006.dl': 'sihpP1006.dl',
    'sihpp1505.dl': 'sihpP1505.dl',
  };

  static List<String> get knownFirmwareFiles => const [
        'sihpP1005.dl',
        'sihpP1006.dl',
        'sihpP1505.dl',
      ];

  /// Returns the canonical `.dl` firmware filename required for a cold-booted
  /// HP host-based printer, or `null` if the device does not require `.dl` upload.
  String? requiredFirmwareName(int vendorId, int productId) {
    if (vendorId != hpVendorId) return null;
    return _productFirmwareMap[productId];
  }

  Directory get storageDirectory {
    final root = _baseDirectory ?? Directory.systemTemp.parent;
    return Directory('${root.path}/files/hp_firmware');
  }

  /// Loads firmware bytes from user-imported storage first, falling back to
  /// bundled assets if present. Returns `null` when unavailable.
  Future<Uint8List?> loadFirmwareBytes(int vendorId, int productId) async {
    final primary = requiredFirmwareName(vendorId, productId);
    if (primary == null) return null;

    final candidates = <String>[
      primary,
      if (primary == 'sihpP1505.dl') 'sihpP1006.dl',
    ];

    // 1. Prefer user-imported firmware stored on device
    for (final name in candidates) {
      final cachedFile = File('${storageDirectory.path}/$name');
      if (await cachedFile.exists()) {
        final bytes = await cachedFile.readAsBytes();
        if (bytes.isNotEmpty) return bytes;
      }
    }

    // 2. Fallback to bundled asset in full/non-FOSS builds
    for (final name in candidates) {
      try {
        final data = await rootBundle.load('assets/firmware/$name');
        final bytes = data.buffer.asUint8List();
        if (bytes.isNotEmpty) return bytes;
      } catch (_) {
        // Expected in stripped FOSS/F-Droid builds where assets/firmware/ is absent.
      }
    }

    return null;
  }

  /// Checks whether firmware is currently available via local import or bundled asset.
  Future<FirmwareAvailability> inspectAvailability(String firmwareName) async {
    final canonical = canonicalizeFilename(firmwareName) ?? firmwareName;
    final cachedFile = File('${storageDirectory.path}/$canonical');
    if (cachedFile.existsSync() && cachedFile.lengthSync() > 0) {
      return FirmwareAvailability.imported;
    }

    try {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      if (manifest.listAssets().contains('assets/firmware/$canonical')) {
        return FirmwareAvailability.bundled;
      }
    } catch (_) {}

    return FirmwareAvailability.missing;
  }

  /// Imports a user-selected `.dl` firmware file into app-private storage.
  Future<String> importFirmwareFile(String sourcePath) async {
    final sourceFile = File(sourcePath);
    if (!await sourceFile.exists()) {
      throw const FileSystemException('Selected firmware file was not found.');
    }

    final rawName = sourcePath.split(RegExp(r'[/\\]')).last.trim();
    if (!rawName.toLowerCase().endsWith('.dl')) {
      throw const FormatException(
        'Expected an HP `.dl` firmware file (e.g. sihpP1005.dl or sihpP1006.dl).',
      );
    }

    final length = await sourceFile.length();
    if (length <= 0 || length > maxFirmwareBytes) {
      throw FormatException(
        'Invalid firmware size ($length bytes). Expected a valid .dl image under 5 MB.',
      );
    }

    final canonical = canonicalizeFilename(rawName) ?? rawName;
    final dir = storageDirectory;
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    final target = File('${dir.path}/$canonical');
    await sourceFile.copy(target.path);
    return canonical;
  }

  /// Deletes a user-imported firmware file from local storage.
  Future<void> removeImportedFirmware(String firmwareName) async {
    final canonical = canonicalizeFilename(firmwareName) ?? firmwareName;
    final cachedFile = File('${storageDirectory.path}/$canonical');
    if (await cachedFile.exists()) {
      await cachedFile.delete();
    }
  }

  @visibleForTesting
  static String? canonicalizeFilename(String filename) {
    final base = filename.split(RegExp(r'[/\\]')).last.trim().toLowerCase();
    return _canonicalFilenames[base];
  }
}

enum FirmwareAvailability {
  imported,
  bundled,
  missing,
}
