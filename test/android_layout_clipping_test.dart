import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:micro/database_helper.dart';
import 'package:micro/screens/wages_view.dart';
import 'package:micro/widgets/edit_job_dialog.dart';
import 'package:micro/widgets/receipt_form.dart';

void main() {
  group('Android narrow viewport (360x800) layout checks', () {
    setUp(() async {
      await DatabaseHelper.instance.openInMemoryForTest();
    });

    tearDown(() async {
      await DatabaseHelper.instance.close();
    });

    testWidgets(
      'EditJobDialog places Rate below Product Name and extends Place box cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final job = <String, dynamic>{
          'id': 3,
          'bill_no': '3',
          'client_name': 'Faisal',
          'client_phone': '+919447106475',
          'client_place': 'Kizhakkambalam Ernakulam',
          'total_cost': 10000.0,
          'work_details': 'Gate work',
          'status': 'Nothing',
          'advance_paid': 0.0,
          'scrap_value': 0.0,
          'items': jsonEncode({
            'in': [
              {'id': 'mat_1', 'name': 'Iron Pipe 2 inch', 'qty': 20},
            ],
            'out': [
              {
                'id': 'prod_1',
                'name': 'Heavy Window Grill',
                'qty': 40,
                'rate': 250.0,
                'linked_materials': [],
              },
            ],
          }),
        };

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: EditJobDialog(job: job),
                ),
              ),
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);

        final placeField = find.widgetWithText(
          TextFormField,
          'Kizhakkambalam Ernakulam',
        );
        final phoneField = find.widgetWithText(TextFormField, '+919447106475');
        expect(placeField, findsOneWidget);
        expect(phoneField, findsOneWidget);

        final placeRect = tester.getRect(placeField);
        final phoneRect = tester.getRect(phoneField);
        expect(placeRect.top, greaterThan(phoneRect.bottom));
        expect(placeRect.width, greaterThanOrEqualTo(240.0));

        final productNameField = find.widgetWithText(
          TextFormField,
          'Heavy Window Grill',
        );
        final rateField = find.widgetWithText(TextFormField, '250.0');
        await tester.ensureVisible(productNameField);
        await tester.pumpAndSettle();
        await tester.ensureVisible(rateField);
        await tester.pumpAndSettle();

        final prodRect = tester.getRect(productNameField);
        final rateRect = tester.getRect(rateField);

        expect(prodRect.width, greaterThanOrEqualTo(220.0));
        expect(rateRect.top, greaterThanOrEqualTo(prodRect.bottom));
        expect(rateRect.width, greaterThanOrEqualTo(110.0));
      },
    );

    testWidgets(
      'ReceiptForm extends Place box to full card width on narrow Android viewport',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: ReceiptForm(isDialog: false),
              ),
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);

        final placeFinder = find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.hintText == 'Place',
        );
        final phoneFinder = find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.hintText == 'Phone',
        );
        expect(placeFinder, findsOneWidget);
        expect(phoneFinder, findsOneWidget);

        final placeRect = tester.getRect(placeFinder);
        final phoneRect = tester.getRect(phoneFinder);
        expect(placeRect.top, greaterThan(phoneRect.bottom));
        expect(placeRect.width, greaterThanOrEqualTo(280.0));
      },
    );

    testWidgets(
      'WorkerDetailScreen shows full worker name without overlapping badges or clipping Payslip',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final worker = <String, dynamic>{
          'id': 7,
          'name': 'Muhammad Shafeeq',
          'status': 'Active',
          'wage_type': 'daily',
          'rate': 1000.0,
          'employee_phone': '+919447106475',
          'employee_number': 1,
          'attendance_data': <String, dynamic>{},
        };

        await tester.pumpWidget(
          MaterialApp(
            home: WorkerDetailScreen(
              workerData: worker,
              isDialog: false,
              onSave: (_) {},
              onEditProfile: () async => null,
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);

        // Full worker name appears in both AppBar and expanded identity header bar
        final nameFinder = find.text('Muhammad Shafeeq');
        expect(nameFinder, findsNWidgets(2));
        for (final elem in nameFinder.evaluate()) {
          final box = elem.renderObject as RenderBox;
          expect(box.size.width, greaterThan(100.0));
          expect(box.size.height, greaterThan(12.0));
        }

        // ACTIVE badge and Rate badge do not overlap
        final activeRect = tester.getRect(find.text('ACTIVE'));
        final rateRect = tester.getRect(find.text('Rate: ₹1000 / day'));
        expect(activeRect.overlaps(rateRect), isFalse);
        expect(rateRect.top, greaterThanOrEqualTo(activeRect.bottom));

        // Payslip button fits cleanly within the 360px screen width
        final payslipRect = tester.getRect(find.text('Payslip'));
        expect(payslipRect.right, lessThanOrEqualTo(360.0));
      },
    );

    testWidgets(
      'WagesView shows full worker name across top row of narrow Android worker card',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.runAsync(() async {
          final db = await DatabaseHelper.instance.database;
          await db.insert('workers', {
            'name': 'Muhammad Shafeeq',
            'rate': 1000.0,
            'wage_type': 'daily',
            'employee_phone': '+919447106475',
            'status': 'Active',
            'employee_number': 1,
          });
        });

        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(
              home: WagesView(),
            ),
          ),
        );
        for (int i = 0; i < 6; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pump();
        }

        expect(tester.takeException(), isNull);

        final workerNameFinder = find.text('Muhammad Shafeeq');
        expect(workerNameFinder, findsOneWidget);
        final nameRect = tester.getRect(workerNameFinder);
        expect(nameRect.width, greaterThanOrEqualTo(150.0));
      },
    );
  });
}
