import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:micro/database_helper.dart';
import 'package:micro/widgets/receipt_form.dart';

void main() {
  group('Client autocomplete database lookup', () {
    setUp(() async {
      final db = await DatabaseHelper.instance.openInMemoryForTest();
      await db.insert('jobs', {
        'bill_no': '101',
        'client_name': 'Rishad',
        'client_place': 'Mahe',
        'client_phone': '9876543210.0',
        'created_at': '2026-11-01',
        'status': 'Pending',
      });
      await db.insert('jobs', {
        'bill_no': '102',
        'client_name': 'Faisal',
        'client_place': 'Kozhikode',
        'client_phone': '7012345678',
        'created_at': '2026-11-02',
        'status': 'Pending',
      });
      await db.insert('jobs', {
        'bill_no': '103',
        'client_name': 'Anwar',
        'client_place': 'Malappuram',
        'client_phone': '9847000111',
        'created_at': '2026-11-03',
        'status': 'Pending',
      });
      // Duplicate client row and a row with blank phone/place
      await db.insert('jobs', {
        'bill_no': '104',
        'client_name': 'Rishad',
        'client_place': 'Mahe',
        'client_phone': '9876543210.0',
        'created_at': '2026-11-04',
        'status': 'Pending',
      });
      await db.insert('jobs', {
        'bill_no': '105',
        'client_name': 'Walk In',
        'client_place': '   ',
        'client_phone': '',
        'created_at': '2026-11-05',
        'status': 'Pending',
      });
    });

    tearDown(() async {
      await DatabaseHelper.instance.close();
    });

    test('cleanClientPhone trims whitespace and trailing .0', () {
      expect(DatabaseHelper.cleanClientPhone(null), '');
      expect(DatabaseHelper.cleanClientPhone(' 9876543210.0 '), '9876543210');
      expect(DatabaseHelper.cleanClientPhone('7012345678'), '7012345678');
    });

    test('searchClientsByPhone matches prefix first and deduplicates', () async {
      final results = await DatabaseHelper.instance.searchClientsByPhone('7');
      final phones = results
          .map((row) => DatabaseHelper.cleanClientPhone(row['client_phone']))
          .toList();
      expect(phones, ['7012345678', '9876543210', '9847000111']);
    });

    test('searchClientsByPlace matches prefix and substring', () async {
      final prefixMatches =
          await DatabaseHelper.instance.searchClientsByPlace('ma');
      expect(
        prefixMatches.map((r) => r['client_place']).toList(),
        ['Mahe', 'Malappuram'],
      );

      final substringMatches =
          await DatabaseHelper.instance.searchClientsByPlace('oz');
      expect(
        substringMatches.map((r) => r['client_place']).toList(),
        ['Kozhikode'],
      );
    });

    test('searchClients keeps client_name prefix matching', () async {
      final matches = await DatabaseHelper.instance.searchClients('Ri');
      expect(matches.map((r) => r['client_name']).toList(), ['Rishad']);
      expect(await DatabaseHelper.instance.searchClients('ish'), isEmpty);
    });

    Future<void> verifyReceiptFormAutocomplete(
      WidgetTester tester,
      Size size,
      String phoneHint,
      String placeHint,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            builder: (context, child) {
              // Compensate for 1.0em square Ahem test glyphs vs proportional UI font.
              return MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(0.55),
                ),
                child: child!,
              );
            },
            home: const Scaffold(
              body: ReceiptForm(isDialog: false),
            ),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pumpAndSettle();

      Finder fieldByHint(String hint) => find.byWidgetPredicate(
            (w) => w is TextField && w.decoration?.hintText == hint,
          );

      // 0) Type in Client Name -> select Anwar -> populates Name, Phone, Place
      await tester.tap(fieldByHint('Client Name *'));
      await tester.pump();
      await tester.enterText(fieldByHint('Client Name *'), 'Anw');
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Anwar'), findsOneWidget);
      await tester.tap(find.text('Anwar'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pumpAndSettle();

      expect(
        tester.widget<TextField>(fieldByHint('Client Name *')).controller?.text,
        'Anwar',
      );
      expect(
        tester.widget<TextField>(fieldByHint(phoneHint)).controller?.text,
        '9847000111',
      );
      expect(
        tester.widget<TextField>(fieldByHint(placeHint)).controller?.text,
        'Malappuram',
      );

      // 1) Type in Phone -> select Faisal -> verify Name, Phone, Place filled
      await tester.tap(fieldByHint(phoneHint));
      await tester.pump();
      await tester.enterText(fieldByHint(phoneHint), '7');
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pumpAndSettle();

      expect(find.text('7012345678'), findsOneWidget);
      expect(find.text('Faisal • Kozhikode'), findsOneWidget);

      await tester.tap(find.text('7012345678'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pumpAndSettle();

      expect(
        tester.widget<TextField>(fieldByHint('Client Name *')).controller?.text,
        'Faisal',
      );
      expect(
        tester.widget<TextField>(fieldByHint(phoneHint)).controller?.text,
        '7012345678',
      );
      expect(
        tester.widget<TextField>(fieldByHint(placeHint)).controller?.text,
        'Kozhikode',
      );

      // 2) Type in Place -> select Mahe -> cleans .0 phone and updates Name & Place
      await tester.tap(fieldByHint(placeHint));
      await tester.pump();
      await tester.enterText(fieldByHint(placeHint), 'ma');
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Mahe'), findsOneWidget);
      await tester.tap(find.text('Mahe'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pumpAndSettle();

      expect(
        tester.widget<TextField>(fieldByHint('Client Name *')).controller?.text,
        'Rishad',
      );
      expect(
        tester.widget<TextField>(fieldByHint(phoneHint)).controller?.text,
        '9876543210',
      );
      expect(
        tester.widget<TextField>(fieldByHint(placeHint)).controller?.text,
        'Mahe',
      );
    }

    testWidgets(
      'ReceiptForm mobile phone and place autocomplete populate all fields',
      (tester) async {
        await verifyReceiptFormAutocomplete(
          tester,
          const Size(390, 844),
          'Phone',
          'Place',
        );
      },
    );

    testWidgets(
      'ReceiptForm desktop phone and place autocomplete populate all fields',
      (tester) async {
        await verifyReceiptFormAutocomplete(
          tester,
          const Size(1280, 800),
          'Phone Number',
          'Place / City',
        );
      },
    );
  });
}
