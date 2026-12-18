import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme_provider.dart';
import '../../platform/share/share_sheet_bridge.dart';
import '../../platform/usb/hp_firmware_store.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final themeMode = ref.watch(themeModeProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _buildSectionHeader('Privacy & Security', theme),
          const Card(
            child: Column(
              children: [
                ListTile(
                  leading: Icon(Icons.shield_outlined),
                  title: Text('Zero Telemetry'),
                  subtitle: Text(
                      'No tracking, analytics, or third-party monitoring.'),
                ),
                Divider(height: 1),
                ListTile(
                  leading: Icon(Icons.lock_outline),
                  title: Text('Transport Security (IPPS)'),
                  subtitle:
                      Text('Prefers TLS encrypted connections over port 631.'),
                ),
                Divider(height: 1),
                ListTile(
                  leading: Icon(Icons.delete_sweep_outlined),
                  title: Text('Auto Cache Purge'),
                  subtitle: Text(
                      'Temporary conversion artifacts are wiped immediately.'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          _buildSectionHeader('Appearance', theme),
          Card(
            child: ListTile(
              leading: const Icon(Icons.contrast_outlined),
              title: const Text('Theme Mode'),
              subtitle: Text(
                themeMode == ThemeMode.system
                    ? 'Following system theme (${isDark ? "Dark" : "Light"})'
                    : (isDark ? 'Dark mode enabled' : 'Light mode enabled'),
              ),
              trailing: Switch(
                value: isDark,
                onChanged: (val) {
                  ref.read(themeModeProvider.notifier).setThemeMode(
                        val ? ThemeMode.dark : ThemeMode.light,
                      );
                },
              ),
            ),
          ),
          const SizedBox(height: 20),
          _buildSectionHeader('Open Source & Community', theme),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.code_rounded),
                  title: const Text('GitHub Repository'),
                  subtitle: const Text(
                      'Source code, compatibility matrix, and releases'),
                  trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                  onTap: () => _launchExternalUrl(
                      context, ref, 'https://github.com/Abez-B/bureprint'),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.print_outlined),
                  title: const Text('Supported & Unsupported Printers'),
                  subtitle: const Text(
                      'View supported protocols, drivers, and blocked models'),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                  onTap: () => _showPrinterCompatibilityDialog(context, ref),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.memory_rounded),
                  title: const Text('HP USB Firmware (.dl)'),
                  subtitle: const Text(
                      'Import or inspect P1005 / P1006 / P1007 / P1008 / P1505 firmware'),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                  onTap: () => _showHpFirmwareDialog(context, ref),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.merge_type_rounded),
                  title: const Text('Raise a Pull Request'),
                  subtitle: const Text(
                      'Contribute bug fixes or improvements on GitHub'),
                  trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                  onTap: () => _launchExternalUrl(context, ref,
                      'https://github.com/Abez-B/bureprint/pulls'),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.bug_report_outlined),
                  title: const Text('Report an Issue'),
                  subtitle:
                      const Text('File regressions, crashes, or protocol bugs'),
                  trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                  onTap: () => _launchExternalUrl(context, ref,
                      'https://github.com/Abez-B/bureprint/issues'),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.lightbulb_outline_rounded),
                  title: const Text('Request a Feature'),
                  subtitle:
                      const Text('Suggest new printer protocols or workflows'),
                  trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                  onTap: () => _launchExternalUrl(context, ref,
                      'https://github.com/Abez-B/bureprint/issues/new'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          _buildSectionHeader('About', theme),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Image.asset(
                      'assets/brand/icon-512.png',
                      width: 28,
                      height: 28,
                      filterQuality: FilterQuality.medium,
                      errorBuilder: (_, __, ___) =>
                          const Icon(Icons.info_outline),
                    ),
                  ),
                  title: const Text('BurePrint'),
                  subtitle: const Text('Version 0.1.0 · Free & Open-Source'),
                ),
                const Divider(height: 1),
                const ListTile(
                  leading: Icon(Icons.copyright_outlined),
                  title: Text('License'),
                  subtitle: Text('MIT License'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _launchExternalUrl(
      BuildContext context, WidgetRef ref, String url) async {
    try {
      final bridge = ref.read(shareSheetBridgeProvider);
      await bridge.openUrl(url);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not open link: $url'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Future<void> _showPrinterCompatibilityDialog(
      BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final muted = isDark ? const Color(0xFF9E9E9E) : const Color(0xFF616161);

    return showDialog<void>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        backgroundColor: isDark ? const Color(0xFF232323) : Colors.white,
        surfaceTintColor: Colors.transparent,
        title: const Text('Printer Compatibility'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'SUPPORTED (STANDARDS-BASED)',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.7,
                    color: muted,
                  ),
                ),
                const SizedBox(height: 6),
                const _CompatibilityItem(
                  supported: true,
                  title: 'Wi-Fi IPP / IPPS (Mopria, AirPrint, IPP Everywhere)',
                  detail:
                      'Submits transformed PDF or PWG-Raster (RaS2) after Get-Printer-Attributes negotiation.',
                ),
                const _CompatibilityItem(
                  supported: true,
                  title: 'USB OTG IPP-over-USB (USB Class 7/1/4)',
                  detail:
                      'PWG-Raster over HTTP/1.1 IPP Print-Job with duplex support.',
                ),
                const SizedBox(height: 12),
                Text(
                  'DRIVER IMPLEMENTED (REQUIRES MODEL VALIDATION)',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.7,
                    color: muted,
                  ),
                ),
                const SizedBox(height: 6),
                const _CompatibilityItem(
                  supported: true,
                  title:
                      'HP LaserJet P1005/P1006/P1007/P1008/P1505 & M1005/M1120',
                  detail: 'USB XQX (ZjStream) + bundled P1005/P1006 firmware.',
                ),
                const _CompatibilityItem(
                  supported: true,
                  title:
                      'Brother HL-L23xx / HL-22xx / DCP & Samsung ML/SCX/SL-M',
                  detail: 'Brother PJL/brlaser and Samsung QPDL/SPL drivers.',
                ),
                const _CompatibilityItem(
                  supported: true,
                  title: 'Epson EcoTank / WorkForce / Stylus / XP',
                  detail: 'Epson ESC/P-R 360/720 DPI raster driver.',
                ),
                const _CompatibilityItem(
                  supported: true,
                  title: 'HP, Canon, Xerox, Lexmark, Kyocera, Ricoh, Pantum',
                  detail:
                      'Universal PCL3/PCL5e & PostScript where model supports PCL/PS.',
                ),
                const _CompatibilityItem(
                  supported: true,
                  title: 'Zebra (ZPL II), TSC/Rollo/Munbyn (TSPL2), ESC/POS',
                  detail: 'USB 203 DPI thermal labels and 58mm/80mm receipts.',
                ),
                const SizedBox(height: 12),
                Text(
                  'NOT SUPPORTED (BLOCKED SAFELY OR UNAVAILABLE)',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.7,
                    color: muted,
                  ),
                ),
                const SizedBox(height: 6),
                const _CompatibilityItem(
                  supported: false,
                  title:
                      'Canon CAPT / CARPS (LBP2900, LBP3000, LBP3100, LBP6000)',
                  detail:
                      'Proprietary host-based protocol; blocked for hardware safety.',
                ),
                const _CompatibilityItem(
                  supported: false,
                  title: 'HP LaserJet 1018 / 1020',
                  detail:
                      'Proprietary ZjStream/ARM variant; blocked for hardware safety.',
                ),
                const _CompatibilityItem(
                  supported: false,
                  title: 'URF-Only Wi-Fi Printers (No PDF or PWG-Raster)',
                  detail:
                      'Strict Apple URF (UNIRAST) only printers are not supported yet.',
                ),
                const _CompatibilityItem(
                  supported: false,
                  title: 'Bluetooth SPP/BLE & Cloud-Only Printers',
                  detail:
                      'Only local Wi-Fi IPP/IPPS and USB OTG are supported.',
                ),
                const _CompatibilityItem(
                  supported: false,
                  title: 'Budget USB-Only GDI / PCL3GUI / PCLm Printers',
                  detail:
                      'Models lacking IPP-over-USB or PCL5e cannot print reliably.',
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(dlgCtx).pop();
              _launchExternalUrl(
                context,
                ref,
                'https://github.com/Abez-B/bureprint/blob/main/docs/supported-printers.md',
              );
            },
            child: const Text('Full Matrix (GitHub)'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dlgCtx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _showHpFirmwareDialog(BuildContext context, WidgetRef ref) {
    return showDialog<void>(
      context: context,
      builder: (_) => _HpFirmwareDialog(
        onOpenReleases: () => _launchExternalUrl(
          context,
          ref,
          'https://github.com/Abez-B/bureprint/releases',
        ),
      ),
    );
  }

  Widget _buildSectionHeader(String title, ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title,
        style: theme.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
        ),
      ),
    );
  }
}

class _CompatibilityItem extends StatelessWidget {
  const _CompatibilityItem({
    required this.supported,
    required this.title,
    required this.detail,
  });

  final bool supported;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              supported
                  ? Icons.check_circle_outline_rounded
                  : Icons.block_rounded,
              size: 16,
              color: supported
                  ? (isDark ? const Color(0xFFE0E0E0) : const Color(0xFF1E1E1E))
                  : (isDark
                      ? const Color(0xFFEF9A9A)
                      : const Color(0xFFC62828)),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  detail,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: isDark
                        ? const Color(0xFF9E9E9E)
                        : const Color(0xFF616161),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HpFirmwareDialog extends StatefulWidget {
  const _HpFirmwareDialog({required this.onOpenReleases});

  final VoidCallback onOpenReleases;

  @override
  State<_HpFirmwareDialog> createState() => _HpFirmwareDialogState();
}

class _HpFirmwareDialogState extends State<_HpFirmwareDialog> {
  final HpFirmwareStore _store = const HpFirmwareStore();
  Map<String, FirmwareAvailability> _status = const {};
  bool _loading = true;
  String? _statusNote;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final next = <String, FirmwareAvailability>{};
    for (final name in HpFirmwareStore.knownFirmwareFiles) {
      next[name] = await _store.inspectAvailability(name);
    }
    if (mounted) {
      setState(() {
        _status = next;
        _loading = false;
      });
    }
  }

  Future<void> _pickAndImport() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        allowMultiple: false,
        withData: false,
      );
      if (result == null || result.files.isEmpty) return;
      final path = result.files.single.path;
      if (path == null) return;

      final savedName = await _store.importFirmwareFile(path);
      if (!mounted) return;
      setState(() {
        _statusNote = 'Imported $savedName into local app storage.';
      });
      await _refresh();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusNote = 'Could not import firmware: $e';
      });
    }
  }

  Future<void> _deleteImported(String name) async {
    await _store.removeImportedFirmware(name);
    if (!mounted) return;
    setState(() {
      _statusNote = 'Removed imported $name.';
    });
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final muted = isDark ? const Color(0xFF9E9E9E) : const Color(0xFF616161);

    return AlertDialog(
      backgroundColor: isDark ? const Color(0xFF232323) : Colors.white,
      surfaceTintColor: Colors.transparent,
      title: const Text('HP USB Firmware (.dl)'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Cold-booted HP LaserJet P1005, P1006, P1007, P1008, and P1505 printers need a host .dl firmware image uploaded once per power-on. Imported files are cached locally and never leave your device.',
                style: TextStyle(fontSize: 12.5, color: muted),
              ),
              const SizedBox(height: 12),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Center(child: CircularProgressIndicator()),
                )
              else
                for (final name in HpFirmwareStore.knownFirmwareFiles)
                  _buildRow(name, _status[name] ?? FirmwareAvailability.missing,
                      muted),
              if (_statusNote != null) ...[
                const SizedBox(height: 8),
                Text(
                  _statusNote!,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
              ],
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: widget.onOpenReleases,
                  icon: const Icon(Icons.open_in_new_rounded, size: 16),
                  label: const Text('Download .dl (GitHub Releases)'),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: _pickAndImport,
          icon: const Icon(Icons.upload_file_outlined, size: 18),
          label: const Text('Import .dl File'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }

  Widget _buildRow(
    String name,
    FirmwareAvailability availability,
    Color muted,
  ) {
    final statusLabel = switch (availability) {
      FirmwareAvailability.imported => 'Imported (Local Storage)',
      FirmwareAvailability.bundled => 'Bundled (Built-in)',
      FirmwareAvailability.missing => 'Not loaded',
    };

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Icon(
            availability == FirmwareAvailability.missing
                ? Icons.radio_button_unchecked
                : Icons.check_circle_outline_rounded,
            size: 18,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
                Text(
                  statusLabel,
                  style: TextStyle(fontSize: 11.5, color: muted),
                ),
              ],
            ),
          ),
          if (availability == FirmwareAvailability.imported)
            IconButton(
              tooltip: 'Remove imported $name',
              icon: const Icon(Icons.delete_outline, size: 18),
              onPressed: () => _deleteImported(name),
            ),
        ],
      ),
    );
  }
}
