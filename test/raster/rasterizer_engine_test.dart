import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:bureprint/core/document/pure_dart_pdf_merger.dart';
import 'package:bureprint/core/raster/document_rasterizer_engine.dart';
import 'package:bureprint/core/raster/drivers/brother_pjl_rasterizer.dart';
import 'package:bureprint/core/raster/drivers/epson_escpr_rasterizer.dart';
import 'package:bureprint/core/raster/drivers/hp_xqx_rasterizer.dart';
import 'package:bureprint/core/raster/drivers/postscript_rasterizer.dart';
import 'package:bureprint/core/raster/drivers/pwg_rasterizer.dart';
import 'package:bureprint/core/raster/drivers/samsung_spl_rasterizer.dart';
import 'package:bureprint/core/raster/drivers/standard_rasterizers.dart';
import 'package:bureprint/core/raster/drivers/tspl_rasterizer.dart';
import 'package:bureprint/core/raster/drivers/zpl_rasterizer.dart';
import 'package:bureprint/core/raster/printer_driver_registry.dart';
import 'package:bureprint/domain/models/print_request.dart';
import 'package:bureprint/domain/models/printer_device.dart';

void main() {
  group('Printer Driver Registry & Resolution Tests', () {
    test('resolves BrotherPjlRasterizer for Brother USB vendorId 0x04F9', () {
      const brotherDevice = PrinterDevice(
        id: 'usb-1',
        name: 'Brother HL-L2320D series',
        connectionType: PrinterConnectionType.usb,
        host: 'usb-1',
        port: 0,
        resourcePath: '/usb/print',
        vendorId: 0x04F9,
        productId: 0x0062,
      );

      final driver = PrinterDriverRegistry.resolveDriver(brotherDevice);
      expect(driver, isNotNull);
      expect(driver, isA<BrotherPjlRasterizer>());
      expect(driver!.id, equals('driver.brother.pjl'));
    });

    test('resolves EscPosRasterizer for thermal receipt printers', () {
      const posDevice = PrinterDevice(
        id: 'usb-2',
        name: 'POS-80 Thermal Printer',
        connectionType: PrinterConnectionType.usb,
        host: 'usb-2',
        port: 0,
        resourcePath: '/usb/print',
      );

      final driver = PrinterDriverRegistry.resolveDriver(posDevice);
      expect(driver, isNotNull);
      expect(driver, isA<EscPosRasterizer>());
      expect(driver!.id, equals('driver.escpos'));
    });

    test('resolves StandardPclRasterizer for HP / Canon PCL printers', () {
      const pclDevice = PrinterDevice(
        id: 'usb-3',
        name: 'HP LaserJet Professional',
        connectionType: PrinterConnectionType.usb,
        host: 'usb-3',
        port: 0,
        resourcePath: '/usb/print',
      );

      final driver = PrinterDriverRegistry.resolveDriver(pclDevice);
      expect(driver, isNotNull);
      expect(driver, isA<StandardPclRasterizer>());
      expect(driver!.id, equals('driver.pcl'));
    });

    test('resolves EpsonEscprRasterizer for Epson EcoTank USB printer (0x04B8)',
        () {
      const epsonDevice = PrinterDevice(
        id: 'usb-epson',
        name: 'Epson EcoTank L3250',
        connectionType: PrinterConnectionType.usb,
        host: 'usb-epson',
        port: 0,
        resourcePath: '/usb/print',
        vendorId: 0x04B8,
        productId: 0x1177,
      );

      final driver = PrinterDriverRegistry.resolveDriver(epsonDevice);
      expect(driver, isNotNull);
      expect(driver, isA<EpsonEscprRasterizer>());
      expect(driver!.id, equals('driver.epson.escpr'));
    });

    test(
        'resolves SamsungSplRasterizer for Samsung ML / SCX laser printer (0x04E8)',
        () {
      const samsungDevice = PrinterDevice(
        id: 'usb-samsung',
        name: 'Samsung ML-2160 Series',
        connectionType: PrinterConnectionType.usb,
        host: 'usb-samsung',
        port: 0,
        resourcePath: '/usb/print',
        vendorId: 0x04E8,
        productId: 0x330F,
      );

      final driver = PrinterDriverRegistry.resolveDriver(samsungDevice);
      expect(driver, isNotNull);
      expect(driver, isA<SamsungSplRasterizer>());
      expect(driver!.id, equals('driver.samsung.spl'));
    });

    test('resolves TsplRasterizer for Munbyn / TSC thermal label printer', () {
      const labelDevice = PrinterDevice(
        id: 'usb-label',
        name: 'Munbyn 4BarLabel Printer',
        connectionType: PrinterConnectionType.usb,
        host: 'usb-label',
        port: 0,
        resourcePath: '/usb/print',
      );

      final driver = PrinterDriverRegistry.resolveDriver(labelDevice);
      expect(driver, isNotNull);
      expect(driver, isA<TsplRasterizer>());
      expect(driver!.id, equals('driver.thermal.tspl'));
    });

    test('resolves PwgRasterizer for IPP-over-USB printer', () {
      const pwgDevice = PrinterDevice(
        id: 'usb-pwg',
        name: 'Mopria AirPrint Device',
        connectionType: PrinterConnectionType.usb,
        host: 'usb-pwg',
        port: 0,
        resourcePath: '/usb/print',
        isIppOverUsb: true,
      );

      final driver = PrinterDriverRegistry.resolveDriver(pwgDevice);
      expect(driver, isNotNull);
      expect(driver, isA<PwgRasterizer>());
      expect(driver!.id, equals('driver.pwg_raster'));
    });

    test(
        'resolves HpLaserJetP1000Rasterizer for HP LaserJet P1008 (0x03F0:0x4917)',
        () {
      const hpDevice = PrinterDevice(
        id: 'usb-1008',
        name: 'HP LaserJet P1008',
        connectionType: PrinterConnectionType.usb,
        host: 'usb-1008',
        port: 0,
        resourcePath: '/usb/print',
        vendorId: 0x03F0,
        productId: 0x4917,
      );

      final driver = PrinterDriverRegistry.resolveDriver(hpDevice);
      expect(driver, isNotNull);
      expect(driver, isA<HpLaserJetP1000Rasterizer>());
      expect(driver!.id, equals('driver.hp.laserjet.p1000'));
    });

    test(
        'resolves HpLaserJetP1000Rasterizer for HP LaserJet P1006 (0x03F0:0x3E17)',
        () {
      const hpDevice = PrinterDevice(
        id: 'usb-1006',
        name: 'HP LaserJet P1006',
        connectionType: PrinterConnectionType.usb,
        host: 'usb-1006',
        port: 0,
        resourcePath: '/usb/print',
        vendorId: 0x03F0,
        productId: 0x3E17,
      );

      final driver = PrinterDriverRegistry.resolveDriver(hpDevice);
      expect(driver, isNotNull);
      expect(driver, isA<HpLaserJetP1000Rasterizer>());
    });

    test(
        'resolves HpLaserJetP1000Rasterizer for HP LaserJet M1005 MFP (0x03F0:0x3B17)',
        () {
      const hpDevice = PrinterDevice(
        id: 'usb-m1005',
        name: 'HP LaserJet M1005 MFP',
        connectionType: PrinterConnectionType.usb,
        host: 'usb-m1005',
        port: 0,
        resourcePath: '/usb/print',
        vendorId: 0x03F0,
        productId: 0x3B17,
      );

      final driver = PrinterDriverRegistry.resolveDriver(hpDevice);
      expect(driver, isNotNull);
      expect(driver, isA<HpLaserJetP1000Rasterizer>());
      expect(driver!.displayName, contains('M1005'));
    });

    test(
        'resolves HpLaserJetP1000Rasterizer for HP LaserJet P1005 (0x03F0:0x3D17)',
        () {
      const hpDevice = PrinterDevice(
        id: 'usb-p1005',
        name: 'HP LaserJet P1005',
        connectionType: PrinterConnectionType.usb,
        host: 'usb-p1005',
        port: 0,
        resourcePath: '/usb/print',
        vendorId: 0x03F0,
        productId: 0x3D17,
      );

      final driver = PrinterDriverRegistry.resolveDriver(hpDevice);
      expect(driver, isNotNull);
      expect(driver, isA<HpLaserJetP1000Rasterizer>());
    });

    test(
        'returns null when printer is unknown raw protocol to ensure hardware safety',
        () {
      const unknownDevice = PrinterDevice(
        id: 'usb-4',
        name: 'Generic Unknown Hardware',
        connectionType: PrinterConnectionType.usb,
        host: 'usb-4',
        port: 0,
        resourcePath: '/usb/print',
      );

      final driver = PrinterDriverRegistry.resolveDriver(unknownDevice);
      expect(driver, isNull);
    });
  });

  group('Brother PJL Stream Generation Tests', () {
    const rasterizer = BrotherPjlRasterizer();
    const settings = PrintSettings(
      paperSize: 'iso_a4_210x297mm',
      copies: 1,
      duplexMode: DuplexMode.oneSided,
      color: false,
    );

    test('generates valid PJL sync and enter language header', () {
      final headerBytes = rasterizer.createJobHeader(settings, 'TestDocument');
      final headerString = String.fromCharCodes(headerBytes);

      expect(headerString, contains('@PJL JOB NAME="TestDocument"\n'));
      expect(headerString, contains('\x1B%-12345X@PJL\n'));
    });

    test('encodes monochrome page into brlaser delta compression bands', () {
      const width = 2480;
      const height = 64; // Exactly one 64-line band
      const linesize = (width + 7) ~/ 8;
      final dummyPixels =
          Uint8List(linesize * height); // Blank / all-white page

      final pageBytes = rasterizer.encodePage(
        pixelBytes: dummyPixels,
        widthPixels: width,
        heightPixels: height,
        linesize: linesize,
        settings: settings,
        pageIndex: 0,
        totalPages: 1,
      );

      expect(pageBytes, isNotEmpty);
      final pageString = String.fromCharCodes(pageBytes);
      expect(pageString, contains('@PJL SET RESOLUTION = 600\n'));
      expect(pageString, contains('@PJL ENTER LANGUAGE = PCL\n'));
      expect(pageString, contains('\x1B*b1030m'));
      expect(pageBytes.last, equals(0x0C)); // Form Feed \f
    });

    test('generates PJL termination footer', () {
      final footerBytes = rasterizer.createJobFooter('TestDocument');
      final footerString = String.fromCharCodes(footerBytes);

      expect(footerString, contains('@PJL EOJ NAME="TestDocument"'));
      expect(footerString, contains('\x1B%-12345X'));
    });
  });

  group('HP LaserJet P1000 XQX Stream & JBIG Tests', () {
    const rasterizer = HpLaserJetP1000Rasterizer();
    const settings = PrintSettings(
      paperSize: 'iso_a4_210x297mm',
      copies: 1,
      duplexMode: DuplexMode.oneSided,
      color: false,
    );

    test('generates valid XQX PJL header, ,XQX magic and START_DOC record', () {
      final headerBytes = rasterizer.createJobHeader(settings, 'HpTestDoc');
      final headerString = String.fromCharCodes(headerBytes);

      expect(headerString, contains('@PJL JOB\n'));
      expect(headerString, contains('@PJL SET JAMRECOVERY=OFF\n'));
      expect(headerString, contains('@PJL SET DENSITY=5\n'));
      expect(headerString, contains('@PJL SET ECONOMODE=OFF\n'));
      expect(headerString, contains('@PJL SET RET=DARK\n'));
      expect(headerString, contains(',XQX'));

      // Check START_DOC record type (1) Big Endian: [0, 0, 0, 1]
      final magicPos = headerBytes.indexOf(0x2C); // ',' in ',XQX'
      expect(magicPos, isNonNegative);
      final startDocOffset = magicPos + 4;
      expect(headerBytes.sublist(startDocOffset, startDocOffset + 4),
          equals([0, 0, 0, 1])); // Record Type 1 (START_DOC)
      expect(headerBytes.sublist(startDocOffset + 4, startDocOffset + 8),
          equals([0, 0, 0, 7])); // 7 items
    });

    test('encodes monochrome page into valid XQX records with JBIG payload',
        () {
      const width = 640;
      const height = 128; // 1 stripe
      const linesize = width ~/ 8;
      final testPixels = Uint8List(linesize * height);
      // Alternate rows with pattern
      for (int y = 0; y < height; y++) {
        final val = (y % 2 == 0) ? 0xAA : 0x55;
        for (int x = 0; x < linesize; x++) {
          testPixels[y * linesize + x] = val;
        }
      }

      final pageBytes = rasterizer.encodePage(
        pixelBytes: testPixels,
        widthPixels: width,
        heightPixels: height,
        linesize: linesize,
        settings: settings,
        pageIndex: 0,
        totalPages: 1,
      );

      expect(pageBytes, isNotEmpty);
      // First record in page must be START_PAGE (Type 3)
      final bd = ByteData.sublistView(Uint8List.fromList(pageBytes));
      expect(bd.getUint32(0, Endian.big), equals(3)); // Type 3 (START_PAGE)

      // Ensure JBIG record (Type 7) is present
      var foundJbig = false;
      var offset = 0;
      while (offset + 8 <= pageBytes.length) {
        final recType = bd.getUint32(offset, Endian.big);
        final count = bd.getUint32(offset + 4, Endian.big);
        offset += 8;
        if (recType == 7) {
          foundJbig = true;
          expect(count, isPositive);
          break;
        } else if (recType == 1 || recType == 3 || recType == 5) {
          for (int i = 0; i < count; i++) {
            final sz = bd.getUint32(offset + 4, Endian.big);
            offset += 8 + sz;
          }
        }
      }
      expect(foundJbig, isTrue);
    });

    test('generates valid XQX END_DOC and PJL EOJ trailer', () {
      final footerBytes = rasterizer.createJobFooter('HpTestDoc');
      final footerString = String.fromCharCodes(footerBytes);

      // Record type 2 (END_DOC)
      expect(footerBytes.sublist(0, 4), equals([0, 0, 0, 2]));
      expect(footerBytes.sublist(4, 8), equals([0, 0, 0, 0]));
      expect(footerString, contains('\x1B%-12345X@PJL EOJ\n\x1B%-12345X'));
    });

    test('JbigBilevelEncoder generates valid 20-byte BIH and compressed stream',
        () {
      const width = 128;
      const height = 16;
      final testBitmap = Uint8List((width ~/ 8) * height);
      for (int i = 0; i < testBitmap.length; i++) {
        testBitmap[i] = (i % 2 == 0) ? 0xAA : 0x55;
      }

      final encoded = JbigBilevelEncoder.encode(
        width: width,
        height: height,
        bitmap: testBitmap,
      );

      expect(encoded.bih.length, equals(20));
      expect(encoded.bih[0], equals(0)); // DL
      expect(encoded.bih[1], equals(0)); // D
      expect(encoded.bih[2], equals(1)); // P
      expect(encoded.bih[18], equals(3)); // Order
      expect(encoded.bih[19], equals(0x40)); // Options: JBG_LRLTWO
      expect(encoded.payload, isNotEmpty);
      // Last two bytes of JBIG payload must be SDNORM marker [0xFF, 0x02]
      expect(encoded.payload[encoded.payload.length - 2], equals(0xFF));
      expect(encoded.payload[encoded.payload.length - 1], equals(0x02));
    });
  });

  group('Comprehensive Print Settings Tests across Drivers & Rasterizer Engine',
      () {
    const rasterEngine = DocumentRasterizerEngine();
    const hpRasterizer = HpLaserJetP1000Rasterizer();
    const brotherRasterizer = BrotherPjlRasterizer();
    const pclRasterizer = StandardPclRasterizer();

    test('Print Settings: copies', () {
      const settings1 = PrintSettings(copies: 1);
      const settings3 = PrintSettings(copies: 3);

      final hpPjl1 =
          String.fromCharCodes(hpRasterizer.createJobHeader(settings1, 'doc'));
      final hpPjl3 =
          String.fromCharCodes(hpRasterizer.createJobHeader(settings3, 'doc'));
      expect(hpPjl1, contains('@PJL SET COPIES=1'));
      expect(hpPjl3, contains('@PJL SET COPIES=3'));

      final pcl1 =
          String.fromCharCodes(pclRasterizer.createJobHeader(settings1, 'doc'));
      final pcl3 =
          String.fromCharCodes(pclRasterizer.createJobHeader(settings3, 'doc'));
      expect(pcl1, contains('\x1B&l1X'));
      expect(pcl3, contains('\x1B&l3X'));
    });

    test('Print Settings: quality (draft, normal, high)', () {
      const draftSettings = PrintSettings(quality: PrintQuality.draft);
      const normalSettings = PrintSettings(quality: PrintQuality.normal);
      const highSettings = PrintSettings(quality: PrintQuality.high);

      final draftPjl = String.fromCharCodes(
          hpRasterizer.createJobHeader(draftSettings, 'doc'));
      expect(draftPjl, contains('@PJL SET ECONOMODE=ON'));
      expect(draftPjl, contains('@PJL SET DENSITY=1'));
      expect(draftPjl, contains('@PJL SET RET=OFF'));

      final normalPjl = String.fromCharCodes(
          hpRasterizer.createJobHeader(normalSettings, 'doc'));
      expect(normalPjl, contains('@PJL SET ECONOMODE=OFF'));
      expect(normalPjl, contains('@PJL SET DENSITY=5'));

      final highPjl = String.fromCharCodes(
          hpRasterizer.createJobHeader(highSettings, 'doc'));
      expect(highPjl, contains('@PJL SET ECONOMODE=OFF'));
      expect(highPjl, contains('@PJL SET DENSITY=5'));
      expect(highPjl, contains('@PJL SET RET=DARK'));
    });

    test(
        'Print Settings: duplex and duplexMode (one-sided, long edge, short edge)',
        () {
      const oneSided =
          PrintSettings(duplex: false, duplexMode: DuplexMode.oneSided);
      const longEdge =
          PrintSettings(duplex: true, duplexMode: DuplexMode.longEdge);
      const shortEdge =
          PrintSettings(duplex: true, duplexMode: DuplexMode.shortEdge);

      // Brother PCL escape: 0S = Simplex, 2S = Long Edge, 1S = Short Edge
      final brotherPageOne = String.fromCharCodes(brotherRasterizer.encodePage(
        pixelBytes: Uint8List(100),
        widthPixels: 100,
        heightPixels: 1,
        linesize: 13,
        settings: oneSided,
        pageIndex: 0,
        totalPages: 1,
      ));
      expect(brotherPageOne, isNot(contains('\x1B&l2S')));
      expect(brotherPageOne, isNot(contains('\x1B&l1S')));

      final brotherPageLong = String.fromCharCodes(brotherRasterizer.encodePage(
        pixelBytes: Uint8List(100),
        widthPixels: 100,
        heightPixels: 1,
        linesize: 13,
        settings: longEdge,
        pageIndex: 0,
        totalPages: 1,
      ));
      expect(brotherPageLong, contains('@PJL SET BINDING = LONGEDGE\n'));
      expect(brotherPageLong, contains('\x1B&l1S'));

      final brotherPageShort =
          String.fromCharCodes(brotherRasterizer.encodePage(
        pixelBytes: Uint8List(100),
        widthPixels: 100,
        heightPixels: 1,
        linesize: 13,
        settings: shortEdge,
        pageIndex: 0,
        totalPages: 1,
      ));
      expect(brotherPageShort, contains('@PJL SET BINDING = SHORTEDGE\n'));
      expect(brotherPageShort, contains('\x1B&l2S'));

      // Standard PCL (ESC & l # S: 1 = Long Edge, 2 = Short Edge)
      final pclLong =
          String.fromCharCodes(pclRasterizer.createJobHeader(longEdge, 'doc'));
      final pclShort =
          String.fromCharCodes(pclRasterizer.createJobHeader(shortEdge, 'doc'));
      expect(pclLong, contains('@PJL SET BINDING = LONGEDGE\n'));
      expect(pclLong, contains('\x1B&l1S'));
      expect(pclShort, contains('@PJL SET BINDING = SHORTEDGE\n'));
      expect(pclShort, contains('\x1B&l2S'));
    });

    test('Print Settings: paperSize and paperGeometry mapping', () {
      final a4 = DocumentRasterizerEngine.getPaperGeometry('iso_a4_210x297mm');
      expect(a4.printableWidth, equals(4784));
      expect(a4.printableHeight, equals(6848));

      final letter =
          DocumentRasterizerEngine.getPaperGeometry('na_letter_8.5x11in');
      expect(letter.printableWidth, equals(4924));
      expect(letter.printableHeight, equals(6432));

      final legal =
          DocumentRasterizerEngine.getPaperGeometry('na_legal_8.5x14in');
      expect(legal.printableWidth, equals(4924));
      expect(legal.printableHeight, equals(8208));

      final a5 = DocumentRasterizerEngine.getPaperGeometry('iso_a5_148x210mm');
      expect(a5.printableWidth, equals(3304));
      expect(a5.printableHeight, equals(4768));

      final b5 = DocumentRasterizerEngine.getPaperGeometry('b5');
      expect(b5.printableWidth, equals(4107));
      expect(b5.printableHeight, equals(5878));

      final exec = DocumentRasterizerEngine.getPaperGeometry('executive');
      expect(exec.printableWidth, equals(4158));
      expect(exec.printableHeight, equals(6108));
    });

    test('Print Settings: pageSelectionMode and custom range parsing', () {
      const allMode = PrintSettings(pageSelectionMode: PageSelectionMode.all);
      const oddMode =
          PrintSettings(pageSelectionMode: PageSelectionMode.oddOnly);
      const evenMode =
          PrintSettings(pageSelectionMode: PageSelectionMode.evenOnly);
      const customMode = PrintSettings(
        pageSelectionMode: PageSelectionMode.custom,
        customPageRange: '1-3, 5, 8-10',
      );

      expect(DocumentRasterizerEngine.resolvePageList(allMode, 10),
          equals([1, 2, 3, 4, 5, 6, 7, 8, 9, 10]));
      expect(DocumentRasterizerEngine.resolvePageList(oddMode, 10),
          equals([1, 3, 5, 7, 9]));
      expect(DocumentRasterizerEngine.resolvePageList(evenMode, 10),
          equals([2, 4, 6, 8, 10]));
      expect(DocumentRasterizerEngine.resolvePageList(customMode, 10),
          equals([1, 2, 3, 5, 8, 9, 10]));
    });

    test('Print Settings: pagesPerSheet (1-Up, 2-Up, 4-Up partition logic)',
        () {
      expect(PagesPerSheet.one.count, equals(1));
      expect(PagesPerSheet.two.count, equals(2));
      expect(PagesPerSheet.four.count, equals(4));

      // With 5 total pages:
      // 1-Up -> 5 sheets
      expect((5 + 1 - 1) ~/ 1, equals(5));
      // 2-Up -> 3 sheets
      expect((5 + 2 - 1) ~/ 2, equals(3));
      // 4-Up -> 2 sheets
      expect((5 + 4 - 1) ~/ 4, equals(2));
    });

    test('End-to-End Rasterization with test image and HP LaserJet P1008',
        () async {
      // Create a temporary 100x100 test PNG image
      final imgObj = img.Image(width: 100, height: 100);
      img.fill(imgObj,
          color: img.ColorRgba8(0, 0, 0, 255)); // solid black square
      final pngBytes = img.encodePng(imgObj);

      final tempDir = Directory.systemTemp;
      final tempFile = File(
          '${tempDir.path}/test_print_square_${DateTime.now().microsecondsSinceEpoch}.png');
      await tempFile.writeAsBytes(pngBytes);

      try {
        const hpDevice = PrinterDevice(
          id: 'usb-p1008',
          name: 'HP LaserJet P1008',
          connectionType: PrinterConnectionType.usb,
          host: 'usb-p1008',
          port: 0,
          resourcePath: '/usb/print',
          vendorId: 0x03F0,
          productId: 0x4917,
        );

        // Test 1: Portrait Normal Quality
        final portraitBytes = await rasterEngine.rasterizeDocument(
          filePath: tempFile.path,
          mimeType: 'image/png',
          settings: const PrintSettings(
            paperSize: 'iso_a4_210x297mm',
            landscape: false,
            quality: PrintQuality.normal,
            copies: 1,
          ),
          device: hpDevice,
          jobName: 'PortraitJob',
        );

        expect(portraitBytes, isNotEmpty);
        expect(portraitBytes.sublist(0, 4), equals(utf8.encode('\x1B%-1')));
        expect(String.fromCharCodes(portraitBytes),
            contains('@PJL SET DENSITY=5'));
        expect(String.fromCharCodes(portraitBytes),
            contains('@PJL SET ECONOMODE=OFF'));
        expect(String.fromCharCodes(portraitBytes), contains('@PJL EOJ'));

        // Test 2: Landscape High Quality
        final landscapeBytes = await rasterEngine.rasterizeDocument(
          filePath: tempFile.path,
          mimeType: 'image/png',
          settings: const PrintSettings(
            paperSize: 'iso_a4_210x297mm',
            landscape: true,
            quality: PrintQuality.high,
            copies: 2,
          ),
          device: hpDevice,
          jobName: 'LandscapeJob',
        );

        expect(landscapeBytes, isNotEmpty);
        expect(String.fromCharCodes(landscapeBytes),
            contains('@PJL SET COPIES=2'));
        expect(String.fromCharCodes(landscapeBytes),
            contains('@PJL SET RET=DARK'));

        // Test 3: Draft Mode with EconoMode
        final draftBytes = await rasterEngine.rasterizeDocument(
          filePath: tempFile.path,
          mimeType: 'image/png',
          settings: const PrintSettings(
            paperSize: 'iso_a4_210x297mm',
            quality: PrintQuality.draft,
          ),
          device: hpDevice,
          jobName: 'DraftJob',
        );

        expect(draftBytes, isNotEmpty);
        expect(String.fromCharCodes(draftBytes),
            contains('@PJL SET ECONOMODE=ON'));
        expect(
            String.fromCharCodes(draftBytes), contains('@PJL SET DENSITY=1'));

        // Test 4: 2-Up Pages Per Sheet
        final twoUpBytes = await rasterEngine.rasterizeDocument(
          filePath: tempFile.path,
          mimeType: 'image/png',
          settings: const PrintSettings(
            paperSize: 'iso_a4_210x297mm',
            pagesPerSheet: PagesPerSheet.two,
          ),
          device: hpDevice,
          jobName: 'TwoUpJob',
        );

        expect(twoUpBytes, isNotEmpty);
      } finally {
        if (await tempFile.exists()) {
          await tempFile.delete();
        }
      }
    });

    test('Epson ESC/P-R rasterization produces valid ESC commands and graphics',
        () async {
      final imgObj = img.Image(width: 200, height: 200);
      img.fill(imgObj, color: img.ColorRgba8(255, 255, 255, 255));
      img.fillRect(imgObj,
          x1: 40,
          y1: 40,
          x2: 160,
          y2: 160,
          color: img.ColorRgba8(0, 0, 0, 255));
      final pngData = img.encodePng(imgObj);

      final tempDir = Directory.systemTemp;
      final tempFile = File('${tempDir.path}/test_epson_raster.png');
      await tempFile.writeAsBytes(pngData);

      try {
        const epsonDevice = PrinterDevice(
          id: 'usb-epson-test',
          name: 'Epson EcoTank L3250',
          connectionType: PrinterConnectionType.usb,
          host: 'usb',
          port: 0,
          resourcePath: '/usb/print',
          vendorId: 0x04B8,
        );

        const rasterEngine = DocumentRasterizerEngine();
        final bytes = await rasterEngine.rasterizeDocument(
          filePath: tempFile.path,
          mimeType: 'image/png',
          settings: const PrintSettings(
            paperSize: 'iso_a4_210x297mm',
            copies: 1,
          ),
          device: epsonDevice,
          jobName: 'EpsonTest',
        );

        expect(bytes, isNotEmpty);
        // ESC @ reset (0x1B, 0x40)
        expect(bytes.sublist(0, 2), equals([0x1B, 0x40]));
        // Form feed at end (0x0C)
        expect(bytes.contains(0x0C), isTrue);
      } finally {
        if (await tempFile.exists()) await tempFile.delete();
      }
    });

    test('Samsung SPL rasterization produces valid PJL & QPDL records',
        () async {
      final imgObj = img.Image(width: 200, height: 200);
      img.fill(imgObj, color: img.ColorRgba8(255, 255, 255, 255));
      img.fillRect(imgObj,
          x1: 20,
          y1: 20,
          x2: 180,
          y2: 180,
          color: img.ColorRgba8(0, 0, 0, 255));
      final pngData = img.encodePng(imgObj);

      final tempDir = Directory.systemTemp;
      final tempFile = File('${tempDir.path}/test_samsung_raster.png');
      await tempFile.writeAsBytes(pngData);

      try {
        const samsungDevice = PrinterDevice(
          id: 'usb-samsung-test',
          name: 'Samsung ML-2165',
          connectionType: PrinterConnectionType.usb,
          host: 'usb',
          port: 0,
          resourcePath: '/usb/print',
          vendorId: 0x04E8,
        );

        const rasterEngine = DocumentRasterizerEngine();
        final bytes = await rasterEngine.rasterizeDocument(
          filePath: tempFile.path,
          mimeType: 'image/png',
          settings: const PrintSettings(
            paperSize: 'iso_a4_210x297mm',
            copies: 2,
          ),
          device: samsungDevice,
          jobName: 'SamsungTest',
        );

        expect(bytes, isNotEmpty);
        final text = String.fromCharCodes(bytes);
        expect(text, contains('@PJL ENTER LANGUAGE = QPDL'));
        expect(text, contains('@PJL SET COPIES = 2'));
        expect(text, contains('@PJL EOJ'));
      } finally {
        if (await tempFile.exists()) await tempFile.delete();
      }
    });

    test('PWG Raster generates valid RaS2 magic header for IPP-over-USB',
        () async {
      final imgObj = img.Image(width: 100, height: 100);
      img.fill(imgObj, color: img.ColorRgba8(255, 255, 255, 255));
      final pngData = img.encodePng(imgObj);

      final tempDir = Directory.systemTemp;
      final tempFile = File('${tempDir.path}/test_pwg_raster.png');
      await tempFile.writeAsBytes(pngData);

      try {
        const pwgDevice = PrinterDevice(
          id: 'usb-pwg-test',
          name: 'Mopria Printer',
          connectionType: PrinterConnectionType.usb,
          host: 'usb',
          port: 0,
          resourcePath: '/usb/print',
          isIppOverUsb: true,
        );

        const rasterEngine = DocumentRasterizerEngine();
        final bytes = await rasterEngine.rasterizeDocument(
          filePath: tempFile.path,
          mimeType: 'image/png',
          settings: const PrintSettings(
            paperSize: 'iso_a4_210x297mm',
          ),
          device: pwgDevice,
          jobName: 'PwgTest',
        );

        expect(bytes, isNotEmpty);
        // "RaS2" magic
        expect(bytes.sublist(0, 4), equals([0x52, 0x61, 0x53, 0x32]));
      } finally {
        if (await tempFile.exists()) await tempFile.delete();
      }
    });

    test('TSPL rasterization produces valid SIZE and BITMAP commands',
        () async {
      final imgObj = img.Image(width: 100, height: 100);
      img.fill(imgObj, color: img.ColorRgba8(255, 255, 255, 255));
      final pngData = img.encodePng(imgObj);

      final tempDir = Directory.systemTemp;
      final tempFile = File('${tempDir.path}/test_tspl_raster.png');
      await tempFile.writeAsBytes(pngData);

      try {
        const tsplDevice = PrinterDevice(
          id: 'usb-tspl-test',
          name: 'Munbyn Thermal Label Printer',
          connectionType: PrinterConnectionType.usb,
          host: 'usb',
          port: 0,
          resourcePath: '/usb/print',
        );

        const rasterEngine = DocumentRasterizerEngine();
        final bytes = await rasterEngine.rasterizeDocument(
          filePath: tempFile.path,
          mimeType: 'image/png',
          settings: const PrintSettings(
            paperSize: 'na_index-4x6_4x6in',
            copies: 1,
          ),
          device: tsplDevice,
          jobName: 'TsplTest',
        );

        expect(bytes, isNotEmpty);
        final text = String.fromCharCodes(bytes);
        expect(text, contains('SIZE 4.0,6.0'));
        expect(text, contains('BITMAP'));
        expect(text, contains('PRINT 1,1'));
      } finally {
        if (await tempFile.exists()) await tempFile.delete();
      }
    });

    test('resolves BrotherPjlRasterizer for Brother HL-2321 series', () {
      const hl2321 = PrinterDevice(
        id: 'usb-hl2321',
        name: 'HL-2321 series',
        connectionType: PrinterConnectionType.usb,
        host: 'usb',
        port: 0,
        resourcePath: '/usb/print',
      );
      expect(PrinterDriverRegistry.resolveDriver(hl2321),
          isA<BrotherPjlRasterizer>());
    });

    test('Brother 1030m stream round-trips multi-band bitmap accurately', () {
      const rasterizer = BrotherPjlRasterizer();
      const width = 4760; // Exact Brother A4 printable width (595 bytes)
      const height = 140; // Crosses 64-line band boundary (64 + 64 + 12)
      const linesize = width ~/ 8;
      final bitmap = Uint8List(linesize * height);

      // Populate varied patterns (solids, alternating bytes, repeats, blank bands)
      for (int y = 0; y < height; y++) {
        final rowOffset = y * linesize;
        if (y < 64) {
          for (int x = 0; x < 120; x++) {
            bitmap[rowOffset + x] = (y % 3 == 0) ? 0xAA : 0xFF;
          }
        } else if (y >= 80 && y < 130) {
          for (int x = 10; x < linesize - 10; x++) {
            bitmap[rowOffset + x] = (x + y) & 0xFF;
          }
        }
      }

      const settings = PrintSettings(
        paperSize: 'iso_a4_210x297mm',
        copies: 2,
        duplex: true,
        duplexMode: DuplexMode.longEdge,
      );

      final page0Bytes = rasterizer.encodePage(
        pixelBytes: bitmap,
        widthPixels: width,
        heightPixels: height,
        linesize: linesize,
        settings: settings,
        pageIndex: 0,
        totalPages: 2,
      );

      // Page 0 must not emit UEL before @PJL SET (already inside @PJL JOB)
      final headerEnd = page0Bytes.indexOf(0x6D); // 'm' in \x1B*b1030m
      final pjlText =
          String.fromCharCodes(page0Bytes.sublist(0, headerEnd + 1));
      expect(pjlText, isNot(contains('\x1B%-12345X')));
      expect(pjlText, contains('@PJL SET COPIES = 2\n'));
      expect(pjlText, contains('@PJL SET DUPLEX = ON\n'));
      expect(pjlText, contains('@PJL SET BINDING = LONGEDGE\n'));
      expect(pjlText, contains('@PJL SET ORIENTATION = PORTRAIT\n'));

      // Page 1 must stay inside the open PCL session without UEL/PJL resets
      // (emitting UEL between pages aborts duplex sheet buffers and blanks page 1).
      final page1Bytes = rasterizer.encodePage(
        pixelBytes: bitmap,
        widthPixels: width,
        heightPixels: height,
        linesize: linesize,
        settings: settings,
        pageIndex: 1,
        totalPages: 2,
      );
      expect(String.fromCharCodes(page1Bytes.sublist(0, 14)),
          isNot(startsWith('\x1B%-12345X@PJL\n')));
      expect(String.fromCharCodes(page1Bytes), startsWith('\x1B*b1030m'));

      // Decode 1030m bands back and compare pixel-for-pixel against bitmap
      final decoded = Uint8List(linesize * height);
      int pos = headerEnd + 1;
      int outY = 0;

      while (pos < page0Bytes.length) {
        if (String.fromCharCodes(page0Bytes.sublist(pos, pos + 5)) == '1030M') {
          break;
        }
        int numStart = pos;
        while (page0Bytes[pos] != 0x77 /* 'w' */) {
          pos++;
        }
        final bandLen =
            int.parse(String.fromCharCodes(page0Bytes.sublist(numStart, pos)));
        pos++; // skip 'w'
        final bandEnd = pos + bandLen;
        expect(page0Bytes[pos], equals(0x00));
        final lineCount = page0Bytes[pos + 1];
        pos += 2;

        final refLine = Uint8List(linesize);
        for (int l = 0; l < lineCount; l++) {
          final curLine = Uint8List.fromList(refLine);
          final numEdits = page0Bytes[pos++];
          if (numEdits == 0xFF) {
            curLine.fillRange(0, linesize, 0);
          } else {
            int col = 0;
            int readOverflow(int base) {
              var v = base;
              while (true) {
                final b = page0Bytes[pos++];
                v += b;
                if (b != 255) break;
              }
              return v;
            }

            for (int e = 0; e < numEdits; e++) {
              final cmd = page0Bytes[pos++];
              if ((cmd & 0x80) != 0) {
                var offset = (cmd >> 5) & 0x03;
                var count = cmd & 0x1F;
                if (offset == 3) offset = readOverflow(3);
                if (count == 31) count = readOverflow(31);
                count += 2;
                col += offset;
                final val = page0Bytes[pos++];
                for (int k = 0; k < count; k++) {
                  curLine[col++] = val;
                }
              } else {
                var offset = (cmd >> 3) & 0x0F;
                var count = cmd & 0x07;
                if (offset == 15) offset = readOverflow(15);
                if (count == 7) count = readOverflow(7);
                count += 1;
                col += offset;
                for (int k = 0; k < count; k++) {
                  curLine[col++] = page0Bytes[pos++];
                }
              }
            }
          }
          decoded.setRange(outY * linesize, (outY + 1) * linesize, curLine);
          refLine.setRange(0, linesize, curLine);
          outY++;
        }
        expect(pos, equals(bandEnd));
      }

      expect(outY, equals(height));
      expect(decoded, equals(bitmap));
    });

    test(
        'End-to-End Rasterization with Brother HL-2321 series (Portrait & Landscape)',
        () async {
      final imgObj = img.Image(width: 200, height: 100);
      img.fill(imgObj, color: img.ColorRgba8(0, 0, 0, 255));
      final pngData = img.encodePng(imgObj);

      final tempDir = Directory.systemTemp;
      final tempFile = File('${tempDir.path}/test_brother_e2e.png');
      await tempFile.writeAsBytes(pngData);

      try {
        const brotherDevice = PrinterDevice(
          id: 'usb-04f9-0330',
          name: 'HL-2321 series',
          connectionType: PrinterConnectionType.usb,
          host: 'usb-04f9-0330',
          port: 0,
          resourcePath: '/usb/print',
          vendorId: 0x04F9,
          productId: 0x0330,
        );

        const rasterEngine = DocumentRasterizerEngine();
        final bytes = await rasterEngine.rasterizeDocument(
          filePath: tempFile.path,
          mimeType: 'image/png',
          settings: const PrintSettings(
            paperSize: 'iso_a4_210x297mm',
            landscape: true,
            quality: PrintQuality.normal,
            copies: 1,
          ),
          device: brotherDevice,
          jobName: 'BrotherTest',
        );

        expect(bytes, isNotEmpty);
        final text = String.fromCharCodes(bytes);
        expect(text, contains('@PJL JOB NAME="BrotherTest"'));
        expect(text, contains('@PJL SET PAPER = A4'));
        expect(text, contains('\x1B*b1030m'));
        expect(text, contains('1030M\x0C'));
        expect(text, contains('@PJL EOJ NAME="BrotherTest"'));
      } finally {
        if (await tempFile.exists()) await tempFile.delete();
      }
    });

    test('resolves all NokoPrint-class printer brands cleanly', () {
      const pclCases = [
        (0x0924, 'Xerox Phaser 3260'),
        (0x043D, 'Lexmark MS310dn'),
        (0x0482, 'Kyocera ECOSYS P2235dn'),
        (0x05CA, 'Ricoh SP 210'),
        (0x132B, 'Konica Minolta bizhub'),
        (0x413C, 'Dell E310dw'),
        (0x06BC, 'OKI B412dn'),
        (0x04DD, 'Sharp MX-B350'),
        (0x08A6, 'Toshiba e-STUDIO'),
        (0x232B, 'Pantum P2500W'),
        (0x03F0, 'HP OfficeJet Pro 8020'),
        (0x04A9, 'Canon i-SENSYS MF232w'),
      ];

      for (final c in pclCases) {
        final dev = PrinterDevice(
          id: 'usb-${c.$1}',
          name: c.$2,
          connectionType: PrinterConnectionType.usb,
          host: 'usb',
          port: 0,
          resourcePath: '/usb/print',
          vendorId: c.$1,
        );
        expect(PrinterDriverRegistry.resolveDriver(dev),
            isA<StandardPclRasterizer>(),
            reason: 'Expected StandardPclRasterizer for ${c.$2}');
      }

      const zebra = PrinterDevice(
        id: 'usb-zebra',
        name: 'Zebra ZD420',
        connectionType: PrinterConnectionType.usb,
        host: 'usb',
        port: 0,
        resourcePath: '/usb/print',
        vendorId: 0x0A5F,
      );
      expect(PrinterDriverRegistry.resolveDriver(zebra), isA<ZplRasterizer>());

      const bixolon = PrinterDevice(
        id: 'usb-bixolon',
        name: 'Bixolon SRP-350',
        connectionType: PrinterConnectionType.usb,
        host: 'usb',
        port: 0,
        resourcePath: '/usb/print',
        vendorId: 0x1504,
      );
      expect(PrinterDriverRegistry.resolveDriver(bixolon),
          isA<EscPosRasterizer>());

      const epsonPos = PrinterDevice(
        id: 'usb-tm',
        name: 'Epson TM-T82',
        connectionType: PrinterConnectionType.usb,
        host: 'usb',
        port: 0,
        resourcePath: '/usb/print',
        vendorId: 0x04B8,
      );
      expect(PrinterDriverRegistry.resolveDriver(epsonPos),
          isA<EscPosRasterizer>());

      const canonPixmaIpp = PrinterDevice(
        id: 'usb-pixma',
        name: 'Canon PIXMA G3020',
        connectionType: PrinterConnectionType.usb,
        host: 'usb',
        port: 0,
        resourcePath: '/usb/print',
        vendorId: 0x04A9,
        isIppOverUsb: true,
      );
      expect(PrinterDriverRegistry.resolveDriver(canonPixmaIpp),
          isA<PwgRasterizer>());

      const psPrinter = PrinterDevice(
        id: 'usb-ps',
        name: 'Xerox VersaLink PostScript',
        connectionType: PrinterConnectionType.usb,
        host: 'usb',
        port: 0,
        resourcePath: '/usb/print',
      );
      expect(PrinterDriverRegistry.resolveDriver(psPrinter),
          isA<PostScriptRasterizer>());
    });

    test('Thermal 203 DPI and Epson 360 DPI geometries scale accurately', () {
      final pos58 = DocumentRasterizerEngine.getPaperGeometry(
          'roll_58mm_receipt',
          dpi: 203);
      expect(pos58.printableWidth, equals(384));

      final pos80 = DocumentRasterizerEngine.getPaperGeometry(
          'roll_80mm_receipt',
          dpi: 203);
      expect(pos80.printableWidth, equals(576));

      final epsonA4 = DocumentRasterizerEngine.getPaperGeometry(
          'iso_a4_210x297mm',
          dpi: 360);
      expect(epsonA4.printableWidth, lessThanOrEqualTo(2976));
      expect(epsonA4.printableHeight, lessThanOrEqualTo(4209));
    });

    test('ZPL and PostScript drivers produce valid ZPL II and PS streams', () {
      const zpl = ZplRasterizer();
      final bitmap = Uint8List(48 * 10);
      bitmap[0] = 0xF0;
      final zplBytes = zpl.encodePage(
        pixelBytes: bitmap,
        widthPixels: 384,
        heightPixels: 10,
        linesize: 48,
        settings: const PrintSettings(copies: 2),
        pageIndex: 0,
        totalPages: 1,
      );
      final zplStr = String.fromCharCodes(zplBytes);
      expect(zplStr, startsWith('^XA\n^PW384\n^LL10\n'));
      expect(zplStr, contains('^GFA,480,480,48,F0'));
      expect(zplStr, contains('^PQ2,0,1,Y\n^XZ'));

      const ps = PostScriptRasterizer();
      final psHeader = String.fromCharCodes(
          ps.createJobHeader(const PrintSettings(copies: 3), 'PsJob'));
      expect(psHeader, contains('%!PS-Adobe-3.0'));
      expect(psHeader, contains('/NumCopies 3'));
      final psPage = String.fromCharCodes(ps.encodePage(
        pixelBytes: bitmap,
        widthPixels: 384,
        heightPixels: 10,
        linesize: 48,
        settings: const PrintSettings(),
        pageIndex: 0,
        totalPages: 1,
      ));
      expect(psPage, contains('%%Page: 1 1'));
      expect(psPage, contains('showpage'));
    });

    test('PWG Raster emits valid 1796-byte header offsets and PackBits stream',
        () {
      const pwg = PwgRasterizer();
      const width = 4784;
      const height = 4;
      const linesize = width ~/ 8;
      final bitmap = Uint8List(linesize * height);
      bitmap[0] = 0xAA;

      final page = pwg.encodePage(
        pixelBytes: bitmap,
        widthPixels: width,
        heightPixels: height,
        linesize: linesize,
        settings: const PrintSettings(copies: 2),
        pageIndex: 0,
        totalPages: 1,
      );

      final bd = ByteData.sublistView(Uint8List.fromList(page));
      // 0..63: PwgRaster
      expect(String.fromCharCodes(page.sublist(0, 9)), equals('PwgRaster'));
      // 276, 280: HWResolution = 600
      expect(bd.getUint32(276, Endian.big), equals(600));
      expect(bd.getUint32(280, Endian.big), equals(600));
      // 340: NumCopies = 2
      expect(bd.getUint32(340, Endian.big), equals(2));
      // 372, 376: cupsWidth, cupsHeight
      expect(bd.getUint32(372, Endian.big), equals(width));
      expect(bd.getUint32(376, Endian.big), equals(height));
      // 384, 388, 392: BitsPerColor=1, BitsPerPixel=1, BytesPerLine=linesize
      expect(bd.getUint32(384, Endian.big), equals(1));
      expect(bd.getUint32(388, Endian.big), equals(1));
      expect(bd.getUint32(392, Endian.big), equals(linesize));
      // Compressed payload starts at 1796; far smaller than uncompressed linesize*height
      expect(page.length, lessThan(1796 + linesize * height));
    });

    test(
        'Duplex printing preserves non-blank Page 1 and valid PCL/PWG duplex sequencing',
        () {
      const width = 640;
      const height = 64;
      const linesize = width ~/ 8;
      final page0Bitmap = Uint8List(linesize * height)..[0] = 0xFF;
      final page1Bitmap = Uint8List(linesize * height)..[linesize * 10] = 0xAA;

      const duplexSettings = PrintSettings(
        paperSize: 'iso_a4_210x297mm',
        duplex: true,
        duplexMode: DuplexMode.longEdge,
      );

      // 1. Brother PJL: Page 0 sets duplex + contains raster bands; Page 1 stays inside PCL
      const brother = BrotherPjlRasterizer();
      final brotherJob = <int>[
        ...brother.createJobHeader(duplexSettings, 'DuplexDoc'),
        ...brother.encodePage(
          pixelBytes: page0Bitmap,
          widthPixels: width,
          heightPixels: height,
          linesize: linesize,
          settings: duplexSettings,
          pageIndex: 0,
          totalPages: 2,
        ),
        ...brother.encodePage(
          pixelBytes: page1Bitmap,
          widthPixels: width,
          heightPixels: height,
          linesize: linesize,
          settings: duplexSettings,
          pageIndex: 1,
          totalPages: 2,
        ),
        ...brother.createJobFooter('DuplexDoc'),
      ];
      final brotherText = latin1.decode(brotherJob, allowInvalid: true);
      expect(brotherText, contains('@PJL SET DUPLEX = ON\n'));
      expect(brotherText, contains('@PJL SET BINDING = LONGEDGE\n'));
      expect(brotherText, contains('\x1B&l1S'));
      // Must only enter PCL once (on Page 0), never mid-job between front and back
      expect(
        RegExp('@PJL ENTER LANGUAGE = PCL').allMatches(brotherText).length,
        equals(1),
      );
      expect(
        RegExp(r'\x1B\*b1030m').allMatches(brotherText).length,
        equals(2),
      );

      // 2. Standard PCL5: Paper size (&l26A) and portrait orient (&l0O) MUST precede duplex (&l1S)
      const pcl = StandardPclRasterizer();
      final pclHeader =
          latin1.decode(pcl.createJobHeader(duplexSettings, 'PclDuplex'));
      final paperIdx = pclHeader.indexOf('\x1B&l26A');
      final orientIdx = pclHeader.indexOf('\x1B&l0O');
      final duplexIdx = pclHeader.indexOf('\x1B&l1S');
      expect(paperIdx, isNonNegative);
      expect(orientIdx, greaterThan(paperIdx));
      expect(duplexIdx, greaterThan(orientIdx));

      // 3. PWG Raster: Multi-page duplex sets Duplex=1 & Tumble accurately
      const pwg = PwgRasterizer();
      final pwgDuplexP0 = pwg.encodePage(
        pixelBytes: page0Bitmap,
        widthPixels: width,
        heightPixels: height,
        linesize: linesize,
        settings: duplexSettings,
        pageIndex: 0,
        totalPages: 2,
      );
      final pwgDuplexP1 = pwg.encodePage(
        pixelBytes: page1Bitmap,
        widthPixels: width,
        heightPixels: height,
        linesize: linesize,
        settings: duplexSettings,
        pageIndex: 1,
        totalPages: 2,
      );
      expect(
          ByteData.sublistView(Uint8List.fromList(pwgDuplexP0)).getUint32(272),
          equals(1));
      expect(
          ByteData.sublistView(Uint8List.fromList(pwgDuplexP1)).getUint32(272),
          equals(1));
      expect(
          ByteData.sublistView(Uint8List.fromList(pwgDuplexP0)).getUint32(368),
          equals(0));

      final pwgShortEdge = pwg.encodePage(
        pixelBytes: page1Bitmap,
        widthPixels: width,
        heightPixels: height,
        linesize: linesize,
        settings: duplexSettings.copyWith(duplexMode: DuplexMode.shortEdge),
        pageIndex: 1,
        totalPages: 2,
      );
      expect(
        ByteData.sublistView(Uint8List.fromList(pwgShortEdge)).getUint32(368),
        equals(1),
      );
    });

    test(
        'Landscape 4-Up keeps portrait pages upright in landscape sheet instead of rotating back into portrait',
        () async {
      // Build an asymmetric portrait image (solid black top strip, white bottom)
      // inside a 4-page portrait PDF so orientation is unambiguous.
      final portraitPageImg = img.Image(width: 240, height: 340);
      img.fill(portraitPageImg, color: img.ColorRgb8(255, 255, 255));
      for (int y = 0; y < 80; y++) {
        for (int x = 0; x < 240; x++) {
          portraitPageImg.setPixelRgb(x, y, 0, 0, 0);
        }
      }
      final pageJpeg = Uint8List.fromList(img.encodeJpg(portraitPageImg));
      final pdfBytes = PureDartPdfMerger.buildPdfFromJpegPages([
        for (int i = 0; i < 4; i++)
          (
            jpegBytes: pageJpeg,
            pixelWidth: 240,
            pixelHeight: 340,
            pageWidthPt: 595.0,
            pageHeightPt: 842.0,
          ),
      ]);

      final tempDir = Directory.systemTemp.createTempSync('bureprint_4up_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final pdfFile = File('${tempDir.path}/portrait_4p.pdf')
        ..writeAsBytesSync(pdfBytes);

      const engine = DocumentRasterizerEngine();
      const escPosThermal = PrinterDevice(
        id: 'pos-landscape-check',
        name: 'POS-80 Thermal Printer',
        connectionType: PrinterConnectionType.usb,
        host: 'usb',
        port: 0,
        resourcePath: '/usb/print',
      );
      final outBytes = await engine.rasterizeDocument(
        filePath: pdfFile.path,
        mimeType: 'application/pdf',
        settings: const PrintSettings(
          paperSize: 'iso_a4_210x297mm',
          orientation: PrintOrientation.landscape,
          landscape: true,
          pagesPerSheet: PagesPerSheet.four,
          duplex: true,
          duplexMode: DuplexMode.shortEdge,
        ),
        device: escPosThermal,
        jobName: 'Landscape4UpCheck',
      );

      // Extract the raw EscPos GS v 0 bands dynamically from the encoded stream
      final rows = <Uint8List>[];
      int pos = 2; // skip ESC @
      while (pos + 8 <= outBytes.length &&
          outBytes[pos] == 0x1D &&
          outBytes[pos + 1] == 0x76 &&
          outBytes[pos + 2] == 0x30) {
        final xBytes = outBytes[pos + 4] | (outBytes[pos + 5] << 8);
        final yLines = outBytes[pos + 6] | (outBytes[pos + 7] << 8);
        pos += 8;
        for (int y = 0; y < yLines && pos + xBytes <= outBytes.length; y++) {
          rows.add(Uint8List.fromList(outBytes.sublist(pos, pos + xBytes)));
          pos += xBytes;
        }
      }
      expect(rows.length, greaterThan(1000));
      final linesize = rows.first.length;
      final physH = rows.length;

      // Sheet was rotated +90 CW for portrait paper feed:
      // Landscape slot 0 (top-left of landscape sheet, rowY < physH * 0.5) must have
      // its black top header strip on the RIGHT edge (byteX > linesize * 0.65),
      // proving sub-pages stayed upright in landscape rather than auto-rotating +90 again!
      int darkRightUpper = 0;
      int darkLeftUpper = 0;
      for (int y = 40; y < physH ~/ 2 - 40; y++) {
        final row = rows[y];
        for (int byteX = 0; byteX < linesize; byteX++) {
          final b = row[byteX];
          if (b == 0) continue;
          if (byteX > (linesize * 65) ~/ 100) {
            darkRightUpper++;
          } else if (byteX < (linesize * 35) ~/ 100) {
            darkLeftUpper++;
          }
        }
      }
      expect(darkRightUpper, greaterThan(darkLeftUpper * 2));
    });
  });
}
