import 'dart:io';

import 'package:bureprint/domain/models/print_request.dart';
import 'package:bureprint/platform/usb/hp_firmware_store.dart';
import 'package:bureprint/platform/usb/usb_print_transport.dart';
import 'package:bureprint/platform/usb/usb_printer_device.dart';
import 'package:flutter_test/flutter_test.dart';

import 'usb_transport_test.dart';

void main() {
  group('HpFirmwareStore', () {
    late Directory tempRoot;
    late HpFirmwareStore store;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('hp_fw_test_');
      store = HpFirmwareStore(baseDirectory: tempRoot);
    });

    tearDown(() async {
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('maps cold-boot HP LaserJet PIDs to canonical .dl firmware filenames',
        () {
      expect(
        store.requiredFirmwareName(0x03F0, 0x3D17),
        equals('sihpP1005.dl'),
      );
      expect(
        store.requiredFirmwareName(0x03F0, 0x4817),
        equals('sihpP1005.dl'),
      );
      expect(
        store.requiredFirmwareName(0x03F0, 0x3E17),
        equals('sihpP1006.dl'),
      );
      expect(
        store.requiredFirmwareName(0x03F0, 0x4917),
        equals('sihpP1006.dl'),
      );
      expect(
        store.requiredFirmwareName(0x03F0, 0x3F17),
        equals('sihpP1505.dl'),
      );
      expect(
        store.requiredFirmwareName(0x03F0, 0x3B17),
        isNull,
      );
    });

    test('imports, loads, inspects, and removes user-provided .dl firmware',
        () async {
      final src = File('${tempRoot.path}/SIHPP1006.DL');
      await src.writeAsBytes(const [0x1B, 0x25, 0x48, 0x50, 0x46, 0x57]);

      final canonical = await store.importFirmwareFile(src.path);
      expect(canonical, equals('sihpP1006.dl'));
      expect(
        await store.inspectAvailability('sihpP1006.dl'),
        equals(FirmwareAvailability.imported),
      );

      final loaded = await store.loadFirmwareBytes(0x03F0, 0x4917); // P1008
      expect(loaded, equals(const [0x1B, 0x25, 0x48, 0x50, 0x46, 0x57]));

      await store.removeImportedFirmware('sihpP1006.dl');
      expect(
        await File('${store.storageDirectory.path}/sihpP1006.dl').exists(),
        isFalse,
      );
    });

    test('rejects non-.dl or empty firmware imports', () async {
      final wrongExt = File('${tempRoot.path}/notes.txt');
      await wrongExt.writeAsString('not firmware');
      expect(
        () => store.importFirmwareFile(wrongExt.path),
        throwsFormatException,
      );

      final emptyDl = File('${tempRoot.path}/sihpP1005.dl');
      await emptyDl.writeAsBytes(const []);
      expect(
        () => store.importFirmwareFile(emptyDl.path),
        throwsFormatException,
      );
    });

    test('UsbPrintTransport uploads user-imported firmware before XQX job',
        () async {
      final src = File('${tempRoot.path}/sihpP1005.dl');
      final fwHeader = List<int>.filled(64, 0x5A);
      await src.writeAsBytes(fwHeader);
      await store.importFirmwareFile(src.path);

      final sentPayloads = <List<int>>[];
      final bridge = _RecordingUsbBridge()..onSend = sentPayloads.add;
      const p1005Device = UsbPrinterDevice(
        deviceId: 55,
        vendorId: 0x03F0,
        productId: 0x3D17,
        deviceName: '/dev/bus/usb/001/055',
        manufacturerName: 'HP',
        productName: 'HP LaserJet P1005',
        hasPermission: true,
      );

      final transport = UsbPrintTransport(
        device: p1005Device,
        bridge: bridge,
        firmwareStore: store,
      );

      final result = await transport.submit(
        const PrintRequest(
          jobName: 'fw_test.pdf',
          filePath: '/tmp/nonexistent_fw_test.pdf',
          mimeType: 'application/pdf',
          printerId: 'usb-55',
        ),
      );

      expect(result.accepted, isTrue);
      expect(sentPayloads.length, equals(2));
      expect(sentPayloads.first, equals(fwHeader));
    });
  });
}

class _RecordingUsbBridge extends FakeUsbHostBridge {
  _RecordingUsbBridge() : super(permissionGranted: true, sendSuccess: true);

  void Function(List<int> bytes)? onSend;

  @override
  Future<bool> sendBytes(int deviceId, List<int> bytes) async {
    onSend?.call(bytes);
    return super.sendBytes(deviceId, bytes);
  }
}
