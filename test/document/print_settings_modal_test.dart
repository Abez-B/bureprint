import 'dart:io';

import 'package:bureprint/core/app.dart';
import 'package:bureprint/domain/models/imported_document.dart';
import 'package:bureprint/domain/models/printer_device.dart';
import 'package:bureprint/features/documents/document_provider.dart';
import 'package:bureprint/features/documents/documents_screen.dart';
import 'package:bureprint/features/documents/enlarge_preview_dialog.dart';
import 'package:bureprint/features/documents/print_settings_modal.dart';
import 'package:bureprint/features/printers/printers_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

class _TestDocumentManagerNotifier extends DocumentManagerNotifier {
  @override
  DocumentState build() => const DocumentState();
}

class _TestPrinterRegistryNotifier extends PrinterRegistryNotifier {
  _TestPrinterRegistryNotifier([
    this.initialState = const PrinterRegistryState(),
  ]);

  final PrinterRegistryState initialState;

  @override
  PrinterRegistryState build() => initialState;
}

void main() {
  final testDocument = ImportedDocument(
    id: 'test-doc-modal-1',
    name: 'Invoice_2026.pdf',
    filePath: '/tmp/nonexistent_invoice.pdf',
    fileSizeBytes: 2048,
    importedAt: DateTime(2026, 1, 1),
    mimeType: 'application/pdf',
    pageCount: 4,
  );

  Widget buildHarness({
    PrinterRegistryState initialPrinterState = const PrinterRegistryState(),
  }) {
    return ProviderScope(
      overrides: [
        documentManagerProvider
            .overrideWith(() => _TestDocumentManagerNotifier()),
        printerRegistryProvider.overrideWith(
          () => _TestPrinterRegistryNotifier(initialPrinterState),
        ),
      ],
      child: MaterialApp(
        home: PrintSettingsModal(document: testDocument),
      ),
    );
  }

  group('PrintSettingsModal Simplified Print Preview UI', () {
    testWidgets(
      'renders pinned printer bar, 3-line summary, and Pages preview without overflow',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(buildHarness());
        await tester.pumpAndSettle();

        expect(find.text('Print Preview'), findsOneWidget);
        expect(find.text('Not selected'), findsOneWidget);
        expect(find.text('PRINT'), findsOneWidget);
        expect(find.text('Pages'), findsOneWidget);

        // Concise 3-line live summary matching default PrintSettings
        expect(find.text('A4 | Normal | Portrait | Color'), findsOneWidget);
        expect(
          find.text('Scale to fit | Singly | One side only'),
          findsOneWidget,
        );
        expect(find.text('Copies: 1 | All'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'opens 6-item Print Settings menu and updates live summary immediately',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(buildHarness());
        await tester.pumpAndSettle();

        // Open Print Settings via top-right gear icon
        await tester.tap(find.byTooltip('Print Settings'));
        await tester.pumpAndSettle();

        expect(find.text('Print Settings'), findsOneWidget);
        expect(find.text('Copies'), findsOneWidget);
        expect(find.text('Pages'), findsNWidgets(2));
        expect(find.text('Multi-Page Printing'), findsOneWidget);
        expect(find.text('Double-Sided Printing'), findsOneWidget);
        expect(find.text('Size and Layout Options'), findsOneWidget);
        expect(find.text('Paper and Printing Options'), findsOneWidget);

        // 1) Update Copies -> 2 via redesigned Copies dialog
        await tester.tap(find.text('Copies'));
        await tester.pumpAndSettle();
        expect(find.text('QUICK SELECT'), findsOneWidget);
        expect(find.text('Collate Copies'), findsOneWidget);
        await tester.tap(find.byIcon(Icons.add));
        await tester.pumpAndSettle();
        expect(find.text('Reset'), findsOneWidget);
        await tester.tap(find.text('Done').last);
        await tester.pumpAndSettle();
        expect(find.text('2 · Collated'), findsOneWidget);

        // 2) Update Multi-Page Printing -> 2-Up
        await tester.tap(find.text('Multi-Page Printing'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('2 pages per sheet (2-Up)'));
        await tester.pumpAndSettle();

        // 3) Update Size and Layout -> Landscape
        await tester.tap(find.text('Size and Layout Options'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Landscape'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Done').last);
        await tester.pumpAndSettle();

        // 4) Update Paper and Printing -> Color + US Letter
        await tester.tap(find.text('Paper and Printing Options'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Color'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('US Letter (8.5 × 11 in)'),
          200,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.tap(find.text('US Letter (8.5 × 11 in)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Done').last);
        await tester.pumpAndSettle();

        // Close Print Settings menu and verify Print Preview summary updated live
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();

        expect(
          find.text('Letter | Normal | Landscape | Color'),
          findsOneWidget,
        );
        expect(
          find.text(
            'Scale to fit | 2 pages per sheet (2-Up) | One side only',
          ),
          findsOneWidget,
        );
        expect(find.text('Copies: 2 (Collated) | All'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'selects USB printer from printer picker bottom sheet cleanly',
      (tester) async {
        const usbPrinter = PrinterDevice(
          id: 'usb-1001',
          name: 'HP LaserJet M1005',
          connectionType: PrinterConnectionType.usb,
          host: 'usb',
          port: 0,
          usbDeviceId: 1001,
          vendorId: 0x03F0,
          productId: 0x3B17,
        );

        await tester.pumpWidget(
          buildHarness(
            initialPrinterState: const PrinterRegistryState(
              savedPrinters: [usbPrinter],
              selectedPrinter: null,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Not selected'), findsOneWidget);
        await tester.tap(find.text('Not selected'));
        await tester.pumpAndSettle();

        expect(find.text('Select Printer'), findsOneWidget);
        expect(find.text('Save as PDF'), findsOneWidget);
        expect(find.text('HP LaserJet M1005'), findsOneWidget);

        await tester.tap(find.text('HP LaserJet M1005'));
        await tester.pumpAndSettle();

        expect(find.text('HP LaserJet M1005'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('supports selecting Custom Margins in Size and Layout Options',
        (tester) async {
      await tester.pumpWidget(buildHarness());
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Print Settings'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Size and Layout Options'));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Custom Margins'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.text('Custom Margins'));
      await tester.pumpAndSettle();

      expect(find.text('Top (mm)'), findsOneWidget);
      await tester.tap(find.text('Done').last);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      expect(
        find.text('Scale to fit | Singly | One side only | Custom Margins'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('DocumentsScreen no longer renders built-in test page UI',
        (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            documentManagerProvider
                .overrideWith(() => _TestDocumentManagerNotifier()),
          ],
          child: const MaterialApp(home: DocumentsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Print Test Page (Diagnostic Sheet)'), findsNothing);
      expect(find.text('Printer Test Page'), findsNothing);
      expect(find.text('Select Photos / Images'), findsOneWidget);
      expect(find.text('Open PDF Document'), findsOneWidget);
    });

    testWidgets(
        'preserves Auto (Mixed) label on mixed portrait/landscape PDF without flipping whole doc to landscape',
        (tester) async {
      final absPath = File('test_documents/BurePrint_Standalone_2Page_Test.pdf')
          .absolute
          .path;
      final mixedDoc = ImportedDocument(
        id: 'mixed-doc-1',
        name: 'BurePrint_Standalone_2Page_Test.pdf',
        filePath: absPath,
        fileSizeBytes: 127637,
        importedAt: DateTime(2026, 1, 1),
        mimeType: 'application/pdf',
        pageCount: 2,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            documentManagerProvider
                .overrideWith(() => _TestDocumentManagerNotifier()),
            printerRegistryProvider.overrideWith(
              () => _TestPrinterRegistryNotifier(),
            ),
          ],
          child: MaterialApp(
            home: PrintSettingsModal(document: mixedDoc),
          ),
        ),
      );
      for (var i = 0;
          i < 10 &&
              find
                  .text('A4 | Normal | Auto (Mixed) | Color')
                  .evaluate()
                  .isEmpty;
          i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
        );
        await tester.pump();
      }

      expect(
        find.text('A4 | Normal | Auto (Mixed) | Color'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      // Drain async renderer timers & animations cleanly before widget disposal.
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump(const Duration(milliseconds: 250));
      }
    });

    testWidgets(
        'renders PrintSettingsModal & AppShell without overflow across phone landscape, small phone, and tablets',
        (tester) async {
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final viewports = <Size>[
        const Size(780, 360), // Phone Landscape (previously overflowed 27px)
        const Size(320, 568), // Compact iPhone SE / Android portrait
        const Size(1024, 768), // iPad / Tablet Landscape
        const Size(768, 1024), // iPad / Tablet Portrait
      ];

      for (final viewport in viewports) {
        tester.view.physicalSize = viewport;
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              documentManagerProvider
                  .overrideWith(() => _TestDocumentManagerNotifier()),
              printerRegistryProvider.overrideWith(
                () => _TestPrinterRegistryNotifier(),
              ),
            ],
            child: MaterialApp(
              home: AppShell(
                location: '/documents',
                child: PrintSettingsModal(document: testDocument),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.text('Print Preview'), findsOneWidget);
        expect(find.text('PRINT'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets(
        'Orientation controls show full Auto, Portrait, and Landscape labels without truncation on mobile & tablet',
        (tester) async {
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final viewports = <Size>[
        const Size(360, 740), // Phone portrait
        const Size(740, 360), // Phone landscape
        const Size(768, 1024), // Tablet portrait
      ];

      for (final viewport in viewports) {
        tester.view.physicalSize = viewport;
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              documentManagerProvider
                  .overrideWith(() => _TestDocumentManagerNotifier()),
              printerRegistryProvider.overrideWith(
                () => _TestPrinterRegistryNotifier(),
              ),
            ],
            child: MaterialApp(
              home: PrintSettingsModal(document: testDocument),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));

        await tester.tap(find.byTooltip('Print Settings'));
        await tester.pumpAndSettle();

        final sizeLayoutFinder = find.text('Size and Layout Options');
        await tester.ensureVisible(sizeLayoutFinder);
        await tester.pumpAndSettle();
        await tester.tap(sizeLayoutFinder);
        await tester.pumpAndSettle();

        final autoFinder = find.text('Auto');
        final portraitFinder = find.text('Portrait');
        final landscapeFinder = find.text('Landscape');

        expect(autoFinder, findsOneWidget);
        expect(portraitFinder, findsOneWidget);
        expect(landscapeFinder, findsOneWidget);

        // Verify none of the labels are ellipsized or zero-width
        expect(tester.getSize(portraitFinder).width, greaterThan(30));
        expect(tester.getSize(landscapeFinder).width, greaterThan(40));

        await tester.ensureVisible(landscapeFinder);
        await tester.tap(landscapeFinder);
        await tester.pumpAndSettle();
        await tester.tap(portraitFinder);
        await tester.pumpAndSettle();
        await tester.tap(autoFinder);
        await tester.pumpAndSettle();

        final doneInnerFinder = find.text('Done').last;
        await tester.ensureVisible(doneInnerFinder);
        await tester.tap(doneInnerFinder);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
      }
    });

    testWidgets(
        'AppShell survives portrait/landscape orientation switch crossing 600dp threshold without _dependents error',
        (tester) async {
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final shellKey = GlobalKey<NavigatorState>();
      final router = GoRouter(
        initialLocation: '/documents',
        routes: [
          ShellRoute(
            navigatorKey: shellKey,
            builder: (context, state, child) => AppShell(
              location: state.uri.path,
              child: child,
            ),
            routes: [
              GoRoute(
                path: '/documents',
                builder: (_, __) => const DocumentsScreen(),
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);

      tester.view.physicalSize = const Size(380, 800);
      tester.view.devicePixelRatio = 1.0;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            documentManagerProvider
                .overrideWith(() => _TestDocumentManagerNotifier()),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Rotate across the 600dp width breakpoint repeatedly
      tester.view.physicalSize = const Size(800, 380);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      tester.view.physicalSize = const Size(380, 800);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'EnlargePreviewDialog renders corrupt DOCX error clearly without overflow on compact screens',
        (tester) async {
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final tempDir = Directory.systemTemp.createTempSync('bureprint_dlg_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final badDocx = File('${tempDir.path}/corrupt.docx');
      badDocx.writeAsStringSync('not-a-valid-zip');

      tester.view.physicalSize = const Size(360, 480);
      tester.view.devicePixelRatio = 1.0;

      final doc = ImportedDocument(
        id: 'corrupt-docx-1',
        name: 'corrupt.docx',
        filePath: badDocx.path,
        fileSizeBytes: badDocx.lengthSync(),
        importedAt: DateTime(2026, 1, 1),
        mimeType:
            'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: EnlargePreviewDialog(document: doc),
        ),
      );
      for (var i = 0;
          i < 10 && find.textContaining('corrupted').evaluate().isEmpty;
          i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }

      expect(find.textContaining('corrupted'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'changing custom page numbers with keyboard inset never throws _dependents.isEmpty or assertion errors',
        (tester) async {
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetViewInsets();
      });

      final multiPath =
          File('test_documents/BurePrint_Standalone_2Page_Test.pdf')
              .absolute
              .path;
      final multiDoc = ImportedDocument(
        id: 'multi-custom-range-doc',
        name: 'BurePrint_Standalone_2Page_Test.pdf',
        filePath: multiPath,
        fileSizeBytes: 127637,
        importedAt: DateTime(2026, 1, 1),
        mimeType: 'application/pdf',
        pageCount: 2,
      );

      tester.view.physicalSize = const Size(380, 720);
      tester.view.devicePixelRatio = 1.0;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            documentManagerProvider
                .overrideWith(() => _TestDocumentManagerNotifier()),
            printerRegistryProvider.overrideWith(
              () => _TestPrinterRegistryNotifier(),
            ),
          ],
          child: MaterialApp(
            home: PrintSettingsModal(document: multiDoc),
          ),
        ),
      );
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }

      await tester.tap(find.byTooltip('Print Settings'));
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.text('Pages').last);
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.text('Custom Range'));
      await tester.pump(const Duration(milliseconds: 300));

      // Simulate Android soft keyboard opening while typing custom page numbers
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pump(const Duration(milliseconds: 300));

      for (final value in ['1', '1-', '1-2', '2', '']) {
        await tester.enterText(find.byType(TextField), value);
        await tester.pump();
        expect(tester.takeException(), isNull);
      }

      await tester.enterText(find.byType(TextField), '1-2');
      await tester.pump();
      await tester.tap(find.text('Done').last);
      await tester.pump(const Duration(milliseconds: 300));

      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.text('Done'));
      await tester.pump(const Duration(milliseconds: 300));

      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
        );
        await tester.pump(const Duration(milliseconds: 250));
      }

      expect(tester.takeException(), isNull);
    });
  });
}
