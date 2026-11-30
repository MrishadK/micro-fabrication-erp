import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:micro/database_helper.dart';
import 'package:micro/widgets/link_piece_work_dialog.dart';

void main() {
  group('Piece-work task rate catalog helpers', () {
    test('formatPieceRate trims whole decimals and keeps fractions intact', () {
      expect(DatabaseHelper.formatPieceRate(25.0), '25');
      expect(DatabaseHelper.formatPieceRate(12.5), '12.5');
      expect(DatabaseHelper.formatPieceRate(12.75), '12.75');
    });

    test('buildPieceTaskCatalog respects source priority and deduplicates case-insensitively', () {
      final catalog = DatabaseHelper.buildPieceTaskCatalog(
        predefinedItems: [
          {'name': 'Cutting', 'rate': 8.0},
        ],
        currentDayTasks: [
          {'name': 'Welding', 'rate': 18.0},
          {'name': 'welding', 'rate': 22.0},
        ],
        attendanceMap: {
          '2026-11-28': {
            'tasks': [
              {'name': 'Gas', 'rate': 14.0},
              {'name': 'cutting', 'rate': 99.0}, // overridden by preset
            ],
          },
          '2026-11-29': {
            'tasks': [
              {'name': 'gas', 'rate': 16.0}, // newer date wins
            ],
          },
        },
        savedOtherWorkerTasks: [
          {'name': 'Leveling', 'rate': 25.0},
          {'name': 'Gas', 'rate': 9.0}, // overridden by current worker
        ],
        otherWorkerPredefinedItems: [
          {'name': 'Polishing', 'rate': 12.5},
        ],
      );

      final byLowerName = {
        for (final entry in catalog)
          entry['name'].toString().toLowerCase(): entry['rate'],
      };
      expect(byLowerName, {
        'cutting': 8.0,
        'welding': 22.0,
        'gas': 16.0,
        'leveling': 25.0,
        'polishing': 12.5,
      });
    });

    test('filterPieceTaskCatalog orders prefix matches before substrings', () {
      final catalog = [
        {'name': 'Heavy Welding', 'rate': 30.0},
        {'name': 'Welding', 'rate': 25.0},
        {'name': 'Cutting', 'rate': 5.0},
      ];
      expect(
        DatabaseHelper.filterPieceTaskCatalog(catalog, 'weld')
            .map((e) => e['name'])
            .toList(),
        ['Welding', 'Heavy Welding'],
      );
      expect(DatabaseHelper.filterPieceTaskCatalog(catalog, '   '), isEmpty);
    });

    test('matchPieceTaskByName performs exact trimmed case-insensitive match', () {
      final catalog = [
        {'name': 'Welding', 'rate': 25.0},
      ];
      expect(
        DatabaseHelper.matchPieceTaskByName(catalog, ' welding ')?['rate'],
        25.0,
      );
      expect(DatabaseHelper.matchPieceTaskByName(catalog, 'weld'), isNull);
    });
  });

  group('Piece-work task DB lookup & LinkPieceWorkDialog autofill', () {
    setUp(() async {
      final db = await DatabaseHelper.instance.openInMemoryForTest();
      await db.insert('workers', {
        'id': 1,
        'name': 'Risha',
        'wage_type': 'piece',
        'rate': 10.0,
        'piece_items': jsonEncode([
          {'name': 'Cutting', 'rate': 8.0},
        ]),
      });
      await db.insert('workers', {
        'id': 2,
        'name': 'Abc',
        'wage_type': 'piece',
        'rate': 10.0,
        'piece_items': jsonEncode([
          {'name': 'Drilling', 'rate': 12.0},
        ]),
      });
      await db.insert('worker_attendance', {
        'worker_id': 1,
        'date': '2026-11-28',
        'tasks': jsonEncode([
          {'name': 'Welding', 'qty': 5.0, 'rate': 20.0, 'total': 100.0},
        ]),
      });
      await db.insert('worker_attendance', {
        'worker_id': 1,
        'date': '2026-11-29',
        'tasks': jsonEncode([
          {'name': 'Welding', 'qty': 4.0, 'rate': 25.0, 'total': 100.0},
        ]),
      });
      await db.insert('worker_attendance', {
        'worker_id': 2,
        'date': '2026-11-29',
        'tasks': jsonEncode([
          {'name': 'Welding', 'qty': 3.0, 'rate': 2.0, 'total': 6.0},
          {'name': 'Gas', 'qty': 6.0, 'rate': 15.0, 'total': 90.0},
        ]),
      });
    });

    tearDown(() async {
      await DatabaseHelper.instance.close();
    });

    test('getPieceTaskCatalog merges worker history, other workers, and presets', () async {
      final catalog = await DatabaseHelper.instance.getPieceTaskCatalog(
        workerId: 1,
        predefinedItems: [
          {'name': 'Cutting', 'rate': 8.0},
        ],
        currentDayTasks: [
          {'name': 'Bending', 'rate': 18.0},
        ],
      );
      final ratesByName = {
        for (final e in catalog) e['name'].toString().toLowerCase(): e['rate'],
      };
      expect(ratesByName, {
        'cutting': 8.0,
        'bending': 18.0,
        'welding': 25.0, // newest rate for worker 1 overrides older 20 and worker 2's 2
        'gas': 15.0, // from worker 2 history
        'drilling': 12.0, // from worker 2 presets
      });
    });

    Finder fieldByLabel(String label) => find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.labelText == label,
        );

    testWidgets(
      'autocomplete dropdown shows price and fills Task Name and Rate on tap',
      (tester) async {
        Map<String, dynamic>? addedTask;
        final catalog = await tester.runAsync(
          () => DatabaseHelper.instance.getPieceTaskCatalog(
            workerId: 1,
            predefinedItems: const [
              {'name': 'Cutting', 'rate': 8.0},
            ],
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: LinkPieceWorkDialog(
                predefinedItems: const [
                  {'name': 'Cutting', 'rate': 8.0},
                ],
                taskCatalog: catalog!,
                workerId: 1,
                dayKey: '2026-11-30',
                currentDayTasks: const [],
                attendanceMap: const {},
                onAdd: (t) => addedTask = t,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(fieldByLabel('Task Name'));
        await tester.pump();
        await tester.enterText(fieldByLabel('Task Name'), 'ga');
        await tester.pumpAndSettle();

        expect(find.text('Gas'), findsOneWidget);
        expect(find.text('₹15 / pc'), findsOneWidget);

        await tester.tap(find.text('Gas'));
        await tester.pumpAndSettle();

        expect(
          tester.widget<TextField>(fieldByLabel('Task Name')).controller?.text,
          'Gas',
        );
        expect(
          tester.widget<TextField>(fieldByLabel('Rate per Piece (₹)')).controller?.text,
          '15',
        );

        await tester.enterText(fieldByLabel('Total Pieces'), '4');
        await tester.pumpAndSettle();
        expect(find.text('₹60'), findsOneWidget);

        await tester.tap(find.text('Add Task'));
        await tester.pumpAndSettle();
        expect(addedTask?['name'], 'Gas');
        expect(addedTask?['rate'], 15.0);
        expect(addedTask?['total'], 60.0);
      },
    );

    testWidgets(
      'exact typing auto-fills rate, clears stale rate on unknown name, and respects manual override',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: LinkPieceWorkDialog(
                predefinedItems: [
                  {'name': 'Cutting', 'rate': 8.0},
                ],
                taskCatalog: [
                  {'name': 'Cutting', 'rate': 8.0},
                  {'name': 'Welding', 'rate': 25.0},
                ],
                workerId: 1,
                dayKey: '2026-11-30',
                currentDayTasks: [],
                attendanceMap: {},
                onAdd: _noop,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Typing full exact match without tapping dropdown fills rate automatically.
        await tester.tap(fieldByLabel('Task Name'));
        await tester.pump();
        await tester.enterText(fieldByLabel('Task Name'), 'welding');
        await tester.pumpAndSettle();

        expect(
          tester.widget<TextField>(fieldByLabel('Rate per Piece (₹)')).controller?.text,
          '25',
        );

        // Switching to an unknown task clears auto-filled rate.
        await tester.enterText(fieldByLabel('Task Name'), 'New Custom Work');
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(fieldByLabel('Rate per Piece (₹)')).controller?.text,
          '',
        );

        // Quick Select chip populates name & rate cleanly and closes overlay.
        await tester.tap(find.text('Cutting (₹8)'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(fieldByLabel('Task Name')).controller?.text,
          'Cutting',
        );
        expect(
          tester.widget<TextField>(fieldByLabel('Rate per Piece (₹)')).controller?.text,
          '8',
        );

        // Manual edit to rate is preserved when Task Name changes afterward.
        await tester.enterText(fieldByLabel('Rate per Piece (₹)'), '30');
        await tester.pumpAndSettle();
        await tester.tap(fieldByLabel('Task Name'));
        await tester.pump();
        await tester.enterText(fieldByLabel('Task Name'), 'welding');
        await tester.pumpAndSettle();

        expect(
          tester.widget<TextField>(fieldByLabel('Rate per Piece (₹)')).controller?.text,
          '30',
        );
      },
    );
  });
}

void _noop(Map<String, dynamic> _) {}
