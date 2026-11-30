import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:micro/screens/welcome_restore_screen.dart';

void main() {
  testWidgets(
    'WelcomeRestoreScreen renders cleanly on narrow Android phone viewport without layout errors',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: WelcomeRestoreScreen(onComplete: () {}),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Get Started'), findsOneWidget);
      expect(find.text('Restore from Google Drive'), findsOneWidget);
      expect(find.text('Import Local Backup File (.db)'), findsOneWidget);
      expect(find.text('Start Fresh — Set up new database'), findsOneWidget);
    },
  );

  testWidgets(
    'WelcomeRestoreScreen renders dual-column layout cleanly on desktop viewport',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: WelcomeRestoreScreen(onComplete: () {}),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('MICRO'), findsOneWidget);
      expect(find.text('Get Started'), findsOneWidget);
      expect(find.text('Restore from Google Drive'), findsOneWidget);
    },
  );
}
