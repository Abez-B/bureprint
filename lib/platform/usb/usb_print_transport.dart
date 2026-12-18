import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/foundation.dart';

import '../../core/ipp/ipp_codec.dart';
import '../../core/ipp/ipp_constants.dart';
import '../../core/ipp/ipp_message.dart';
import '../../core/raster/document_rasterizer_engine.dart';
import '../../core/raster/drivers/pwg_rasterizer.dart';
import '../../core/raster/printer_driver_registry.dart';
import '../../domain/interfaces/print_transport.dart';
import '../../domain/models/print_request.dart';
import 'hp_firmware_store.dart';
import 'usb_host_bridge.dart';
import 'usb_printer_device.dart';

/// Print transport routing document rasterization and raw byte transmission
/// directly to USB OTG connected printers.
class UsbPrintTransport implements PrintTransport {
  const UsbPrintTransport({
    required this.device,
    required this.bridge,
    DocumentRasterizerEngine? rasterEngine,
    HpFirmwareStore? firmwareStore,
  })  : _rasterEngine = rasterEngine ?? const DocumentRasterizerEngine(),
        _firmwareStore = firmwareStore ?? const HpFirmwareStore();

  final UsbPrinterDevice device;
  final UsbHostBridge bridge;
  final DocumentRasterizerEngine _rasterEngine;
  final HpFirmwareStore _firmwareStore;

  static final Set<int> _uploadedFirmwareDeviceIds = <int>{};

  @override
  Future<PrintJobResult> submit(
    PrintRequest request, {
    void Function(int currentSheet, int totalSheets, String stage)? onProgress,
  }) async {
    var activeDeviceId = device.deviceId;

    // 1. Resolve live USB deviceId if stale/zero (e.g., loaded from saved disk storage)
    var hasPerm =
        activeDeviceId > 0 ? await bridge.hasPermission(activeDeviceId) : false;
    if (!hasPerm) {
      try {
        final liveDevices = await bridge.enumerateDevices();
        final matched = liveDevices.cast<UsbPrinterDevice?>().firstWhere(
              (d) =>
                  d != null &&
                  ((device.vendorId > 0 &&
                          device.productId > 0 &&
                          d.vendorId == device.vendorId &&
                          d.productId == device.productId) ||
                      d.deviceId == activeDeviceId),
              orElse: () => null,
            );
        if (matched != null) {
          activeDeviceId = matched.deviceId;
          hasPerm = await bridge.hasPermission(activeDeviceId);
        }
      } catch (_) {}
    }

    if (activeDeviceId <= 0) {
      return const PrintJobResult(
        jobId: '',
        accepted: false,
        message:
            'USB printer is not connected. Plug in the OTG cable and try again.',
      );
    }

    // 2. Verify USB permission
    if (!hasPerm) {
      final granted = await bridge.requestPermission(activeDeviceId);
      if (!granted) {
        return const PrintJobResult(
          jobId: '',
          accepted: false,
          message: 'USB permission was denied by user',
        );
      }
    }

    // 2. Hardware firmware upload for HP LaserJet host-based printers requiring firmware
    // (Note: HP LaserJet M1005 MFP [0x3B17] has onboard ROM firmware and does NOT require upload)
    final requiredFirmware =
        _firmwareStore.requiredFirmwareName(device.vendorId, device.productId);

    if (requiredFirmware != null &&
        !_uploadedFirmwareDeviceIds.contains(activeDeviceId)) {
      try {
        final fwBytes = await _firmwareStore.loadFirmwareBytes(
          device.vendorId,
          device.productId,
        );
        if (fwBytes != null && fwBytes.isNotEmpty) {
          onProgress?.call(
              0, 1, 'Uploading printer firmware (${device.displayName})...');
          final ok = await bridge.sendBytes(activeDeviceId, fwBytes);
          if (ok) {
            _uploadedFirmwareDeviceIds.add(activeDeviceId);
            // Wait 2.5 seconds for printer CPU reboot & motor reinitialization
            await Future.delayed(const Duration(milliseconds: 2500));
            // Refresh active device ID in case USB re-enumerated post reboot
            try {
              final fresh = await bridge.enumerateDevices();
              final match = fresh.firstWhere(
                (d) =>
                    d.vendorId == device.vendorId &&
                    d.productId == device.productId,
                orElse: () => device,
              );
              activeDeviceId = match.deviceId;
              _uploadedFirmwareDeviceIds.add(activeDeviceId);
              if (!await bridge.hasPermission(activeDeviceId)) {
                await bridge.requestPermission(activeDeviceId);
              }
            } catch (_) {}
          }
        }
      } catch (e) {
        debugPrint('Firmware upload skipped ($requiredFirmware): $e');
      }
    }

    final printerDevice = device.toPrinterDevice();
    final driver = PrinterDriverRegistry.resolveDriver(printerDevice) ??
        (device.isIppOverUsb ? const PwgRasterizer() : null);

    if (driver == null) {
      final name = '${device.displayName} ${device.deviceName}'.toLowerCase();
      String detail;
      if (name.contains('capt') || name.contains('carps')) {
        detail =
            'Canon CAPT/CARPS is a proprietary host-based protocol requiring closed-source firmware/drivers. Direct byte dumping is disabled for hardware safety.';
      } else if (name.contains('1020') || name.contains('1018')) {
        detail =
            'HP LaserJet 1018/1020 uses ZjStream/ARM protocol and requires firmware upload. Direct byte dumping is disabled for hardware safety.';
      } else {
        detail =
            'Printer does not support standard IPP-over-USB protocol. Direct byte dumping is disabled for hardware safety.';
      }

      return PrintJobResult(
        jobId: '',
        accepted: false,
        message: detail,
      );
    }

    try {
      final fileExists = File(request.filePath).existsSync();
      final List<int> payloadBytes;

      if (fileExists) {
        // 3. Rasterize document to the printer's specific native language stream
        payloadBytes = await _rasterEngine.rasterizeDocument(
          filePath: request.filePath,
          mimeType: request.mimeType,
          settings: request.settings,
          device: printerDevice,
          jobName: request.jobName,
          onProgress: (current, total) {
            onProgress?.call(
                current, total, 'Rasterizing page $current of $total...');
          },
        );
      } else {
        // Safe fallback for mock / virtual environments
        payloadBytes =
            driver.createJobHeader(request.settings, request.jobName);
      }

      if (payloadBytes.isEmpty) {
        return const PrintJobResult(
          jobId: '',
          accepted: false,
          message: 'Rasterization produced an empty document stream',
        );
      }

      // 4. Transmit payload over USB bulk endpoint
      onProgress?.call(1, 1, 'Transmitting data to printer...');
      final bool success;
      if (driver is PwgRasterizer && device.isIppOverUsb) {
        final httpIppFrame = _wrapPwgAsHttpIppPrintJob(
          pwgBytes: payloadBytes,
          jobName: request.jobName,
          settings: request.settings,
        );
        success = await bridge.sendIppOverUsb(activeDeviceId, httpIppFrame);
      } else {
        success = await bridge.sendBytes(activeDeviceId, payloadBytes);
      }
      if (!success) {
        return const PrintJobResult(
          jobId: '',
          accepted: false,
          message: 'Failed to write bytes to USB endpoint',
        );
      }

      final jobId =
          'usb-$activeDeviceId-${DateTime.now().millisecondsSinceEpoch}';
      return PrintJobResult(
        jobId: jobId,
        accepted: true,
        message: 'Printed successfully using ${driver.displayName}',
      );
    } catch (e) {
      return PrintJobResult(
        jobId: '',
        accepted: false,
        message: 'USB Printing Error: $e',
      );
    }
  }

  /// Wraps a PWG Raster stream in a standard RFC 8010/8011 IPP Print-Job message
  /// over an HTTP/1.1 POST envelope as required by IPP-over-USB (USB class 7/1/4).
  static Uint8List _wrapPwgAsHttpIppPrintJob({
    required List<int> pwgBytes,
    required String jobName,
    required PrintSettings settings,
  }) {
    final sides = settings.duplex
        ? (settings.duplexMode == DuplexMode.shortEdge
            ? 'two-sided-short-edge'
            : 'two-sided-long-edge')
        : 'one-sided';

    final ippMessage = IppMessage(
      operationOrStatus: IppConstants.opPrintJob,
      requestId: 1,
      attributeGroups: [
        IppAttributeGroup(
          tag: IppConstants.operationAttributesTag,
          attributes: [
            const IppAttribute(
              name: 'attributes-charset',
              tag: IppConstants.tagCharset,
              values: ['utf-8'],
            ),
            const IppAttribute(
              name: 'attributes-natural-language',
              tag: IppConstants.tagNaturalLanguage,
              values: ['en'],
            ),
            const IppAttribute(
              name: 'printer-uri',
              tag: IppConstants.tagUri,
              values: ['ipp://localhost:631/ipp/print'],
            ),
            IppAttribute(
              name: 'job-name',
              tag: IppConstants.tagNameWithoutLanguage,
              values: [jobName],
            ),
            const IppAttribute(
              name: 'document-format',
              tag: IppConstants.tagMimeMediaType,
              values: ['image/pwg-raster'],
            ),
          ],
        ),
        IppAttributeGroup(
          tag: IppConstants.jobAttributesTag,
          attributes: [
            IppAttribute(
              name: 'copies',
              tag: IppConstants.tagInteger,
              values: [math.max(1, settings.copies)],
            ),
            IppAttribute(
              name: 'sides',
              tag: IppConstants.tagKeyword,
              values: [sides],
            ),
          ],
        ),
      ],
      data: pwgBytes,
    );

    final ippBytes = const IppCodec().encode(ippMessage);
    final httpHeaders = 'POST /ipp/print HTTP/1.1\r\n'
        'Host: localhost:631\r\n'
        'Content-Type: application/ipp\r\n'
        'Content-Length: ${ippBytes.length}\r\n'
        'Connection: close\r\n'
        '\r\n';

    final builder = BytesBuilder()
      ..add(ascii.encode(httpHeaders))
      ..add(ippBytes);
    return builder.toBytes();
  }

  @override
  Future<void> cancel(String jobId) async {
    // USB cancellation
  }
}
