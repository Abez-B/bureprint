import 'package:bureprint/features/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'SettingsScreen shows GitHub link and Supported & Unsupported Printers dialog',
    (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: SettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Supported & Unsupported Printers'),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('Supported & Unsupported Printers'));
      await tester.pumpAndSettle();
      expect(find.text('GitHub Repository'), findsOneWidget);
      expect(find.text('Supported & Unsupported Printers'), findsOneWidget);

      await tester.tap(find.text('Supported & Unsupported Printers'));
      await tester.pumpAndSettle();

      expect(find.text('Printer Compatibility'), findsOneWidget);
      expect(find.textContaining('Wi-Fi IPP / IPPS'), findsOneWidget);
      expect(find.textContaining('Canon CAPT / CARPS'), findsOneWidget);
      expect(find.textContaining('HP LaserJet 1018 / 1020'), findsOneWidget);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Printer Compatibility'), findsNothing);

      await tester.scrollUntilVisible(
        find.text('HP USB Firmware (.dl)'),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('HP USB Firmware (.dl)'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('HP USB Firmware (.dl)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('sihpP1005.dl'), findsOneWidget);
      expect(find.text('sihpP1006.dl'), findsOneWidget);
      expect(find.text('sihpP1505.dl'), findsOneWidget);
      expect(find.text('Download .dl (GitHub Releases)'), findsOneWidget);
      expect(find.text('Import .dl File'), findsOneWidget);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
    },
  );
}
