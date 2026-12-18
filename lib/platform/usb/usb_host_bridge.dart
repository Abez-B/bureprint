import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'usb_printer_device.dart';

/// Dart abstract interface for Android USB Host communication.
abstract interface class UsbHostBridge {
  Future<List<UsbPrinterDevice>> enumerateDevices();
  Future<bool> requestPermission(int deviceId);
  Future<bool> hasPermission(int deviceId);
  Future<bool> sendBytes(int deviceId, List<int> bytes);
  Future<bool> sendIppOverUsb(int deviceId, List<int> httpIppBytes);
  Future<bool> openUsbSession(int deviceId, {bool preferIppOverUsb = false});
  Future<bool> writeUsbChunk(int deviceId, List<int> bytes);
  Future<void> closeUsbSession(int deviceId);
  Stream<UsbPrinterDevice> get onDeviceAttached;
  Stream<int> get onDeviceDetached;
}

/// Production implementation communicating with Kotlin via Flutter Platform Channels.
class AndroidUsbHostBridge implements UsbHostBridge {
  AndroidUsbHostBridge({
    MethodChannel? methodChannel,
    EventChannel? eventChannel,
  })  : _methodChannel =
            methodChannel ?? const MethodChannel('org.bureprint/usb_host'),
        _eventChannel =
            eventChannel ?? const EventChannel('org.bureprint/usb_events') {
    _initEventListener();
  }

  final MethodChannel _methodChannel;
  final EventChannel _eventChannel;

  final _attachedController = StreamController<UsbPrinterDevice>.broadcast();
  final _detachedController = StreamController<int>.broadcast();

  StreamSubscription<dynamic>? _eventSubscription;

  bool get _isSupportedPlatform =>
      Platform.isAndroid || Platform.environment.containsKey('FLUTTER_TEST');

  void _initEventListener() {
    if (!_isSupportedPlatform) return;
    try {
      _eventSubscription = _eventChannel.receiveBroadcastStream().listen(
        (dynamic event) {
          if (event is Map) {
            final type = event['type'] as String?;
            if (type == 'attached') {
              final deviceData =
                  Map<String, dynamic>.from(event['device'] as Map);
              _attachedController.add(UsbPrinterDevice.fromJson(deviceData));
            } else if (type == 'detached') {
              final deviceId = event['deviceId'] as int;
              _detachedController.add(deviceId);
            }
          }
        },
        onError: (_) {
          // Gracefully ignore event stream errors
        },
      );
    } catch (_) {
      // Platform channels may be unmocked in pure Dart test runners
    }
  }

  @override
  Stream<UsbPrinterDevice> get onDeviceAttached => _attachedController.stream;

  @override
  Stream<int> get onDeviceDetached => _detachedController.stream;

  @override
  Future<List<UsbPrinterDevice>> enumerateDevices() async {
    if (!_isSupportedPlatform) return const [];
    try {
      final List<dynamic>? result =
          await _methodChannel.invokeListMethod<dynamic>('enumerateDevices');
      if (result == null) return const [];
      return result
          .map((item) =>
              UsbPrinterDevice.fromJson(Map<String, dynamic>.from(item as Map)))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<bool> hasPermission(int deviceId) async {
    if (!_isSupportedPlatform) return false;
    try {
      final bool? result = await _methodChannel
          .invokeMethod<bool>('hasPermission', {'deviceId': deviceId});
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> requestPermission(int deviceId) async {
    if (!_isSupportedPlatform) return false;
    try {
      final bool? result = await _methodChannel
          .invokeMethod<bool>('requestPermission', {'deviceId': deviceId});
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> openUsbSession(
    int deviceId, {
    bool preferIppOverUsb = false,
  }) async {
    if (!_isSupportedPlatform) return false;
    try {
      final bool? result = await _methodChannel.invokeMethod<bool>(
        'openUsbSession',
        {'deviceId': deviceId, 'preferIppOverUsb': preferIppOverUsb},
      );
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> writeUsbChunk(int deviceId, List<int> bytes) async {
    if (!_isSupportedPlatform) return false;
    try {
      final typedBytes = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
      final bool? result = await _methodChannel.invokeMethod<bool>(
        'writeUsbChunk',
        {'deviceId': deviceId, 'bytes': typedBytes},
      );
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> closeUsbSession(int deviceId) async {
    if (!_isSupportedPlatform) return;
    try {
      await _methodChannel
          .invokeMethod<bool>('closeUsbSession', {'deviceId': deviceId});
    } catch (_) {}
  }

  @override
  Future<bool> sendBytes(int deviceId, List<int> bytes) async {
    if (!_isSupportedPlatform) return false;
    try {
      final typedBytes = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
      final opened = await openUsbSession(deviceId);
      if (!opened) return false;

      const chunkSize = 128 * 1024; // 128 KB chunks
      try {
        for (int i = 0; i < typedBytes.length; i += chunkSize) {
          final end = (i + chunkSize < typedBytes.length)
              ? i + chunkSize
              : typedBytes.length;
          final chunk = Uint8List.sublistView(typedBytes, i, end);
          final success = await writeUsbChunk(deviceId, chunk);
          if (!success) {
            return false;
          }
        }
        return true;
      } finally {
        await closeUsbSession(deviceId);
      }
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> sendIppOverUsb(int deviceId, List<int> httpIppBytes) async {
    if (!_isSupportedPlatform) return false;
    try {
      final typedBytes = httpIppBytes is Uint8List
          ? httpIppBytes
          : Uint8List.fromList(httpIppBytes);
      final opened = await openUsbSession(deviceId, preferIppOverUsb: true);
      if (!opened) return false;

      const chunkSize = 128 * 1024;
      try {
        for (int i = 0; i < typedBytes.length; i += chunkSize) {
          final end = (i + chunkSize < typedBytes.length)
              ? i + chunkSize
              : typedBytes.length;
          final chunk = Uint8List.sublistView(typedBytes, i, end);
          final success = await writeUsbChunk(deviceId, chunk);
          if (!success) {
            return false;
          }
        }
        // Drain HTTP/IPP response from Bulk IN endpoint so printer completes transaction
        await _methodChannel
            .invokeMethod<bool>('finishIppOverUsb', {'deviceId': deviceId});
        return true;
      } finally {
        await closeUsbSession(deviceId);
      }
    } catch (_) {
      return false;
    }
  }

  void dispose() {
    _eventSubscription?.cancel();
    _attachedController.close();
    _detachedController.close();
  }
}

final usbHostBridgeProvider = Provider<UsbHostBridge>((ref) {
  final bridge = AndroidUsbHostBridge();
  ref.onDispose(bridge.dispose);
  return bridge;
});
