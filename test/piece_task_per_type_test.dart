import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:micro/database_helper.dart';
import 'package:micro/widgets/job_card_mobile.dart';
import 'package:micro/widgets/link_piece_work_dialog.dart';

void main() {
  group('Per-task-type piece work tracking (Bill 56+56 != Over +56)', () {
    setUp(() async {
      final db = await DatabaseHelper.instance.openInMemoryForTest();
      await db.insert('workers', {
        'id': 1,
        'name': 'Arjun',
        'wage_type': 'piece',
        'rate': 10.0,
      });
      await db.insert('workers', {
        'id': 2,
        'name': 'Vinu',
        'wage_type': 'piece',
        'rate': 10.0,
      });

      // Job #30396 with In=56 and Out=56
      await db.insert('jobs', {
        'id': 30,
        'bill_no': '30396',
        'client_name': 'SHAHID THANGETATHIL',
        'qty_given': 56,
        'target_qty': 56,
        'created_at': '2026-11-28T09:00:00.000',
        'status': 'Ongoing',
      });

      // Legacy-style task records (no job_id/client_name) from two different operations:
      // 56 Cutting + 56 Welding (total raw pieces = 112, but each task is 56/56!)
      await db.insert('worker_attendance', {
        'worker_id': 1,
        'date': '2026-11-29',
        'tasks': jsonEncode([
          {
            'id': 't1',
            'page_no': '30396',
            'name': 'Cutting',
            'qty': 56.0,
            'rate': 10.0,
            'total': 560.0,
          },
        ]),
      });

      await db.insert('worker_attendance', {
        'worker_id': 2,
        'date': '2026-11-30',
        'tasks': jsonEncode([
          {
            'id': 't2',
            'page_no': '30396',
            'name': 'Welding',
            'qty': 56.0,
            'rate': 15.0,
            'total': 840.0,
          },
        ]),
      });
    });

    tearDown(() async {
      await DatabaseHelper.instance.close();
    });

    test(
      'getPieceDoneBreakdownForJob and getActiveJobs aggregate per task type cleanly',
      () async {
        final job = await DatabaseHelper.instance.getJobByBillNo('30396');
        expect(job, isNotNull);

        final breakdown =
            await DatabaseHelper.instance.getPieceDoneBreakdownForJob(
              '30396',
              job: job,
            );
        expect(breakdown.length, 2);
        expect(breakdown[0]['name'], 'Cutting');
        expect(breakdown[0]['qty'], 56.0);
        expect(breakdown[1]['name'], 'Welding');
        expect(breakdown[1]['qty'], 56.0);

        final activeJobs = await DatabaseHelper.instance.getActiveJobs();
        expect(activeJobs.length, 1);
        final byTask = activeJobs.first['piece_done_by_task'] as List;
        expect(byTask.length, 2);
        expect(byTask[0]['qty'], 56.0);
        expect(byTask[1]['qty'], 56.0);
      },
    );

    Finder fieldByLabel(String label) => find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == label,
    );

    testWidgets(
      'LinkPieceWorkDialog separates task types so two 56pc operations do not trigger Over +56',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: LinkPieceWorkDialog(
                predefinedItems: const [],
                taskCatalog: const [
                  {'name': 'Cutting', 'rate': 10.0},
                  {'name': 'Welding', 'rate': 15.0},
                  {'name': 'Fitting', 'rate': 20.0},
                ],
                workerId: 2,
                dayKey: '2026-12-01',
                currentDayTasks: const [],
                attendanceMap: const {
                  '2026-11-30': {
                    'tasks': [
                      {
                        'id': 't2',
                        'page_no': '30396',
                        'name': 'Welding',
                        'qty': 56.0,
                        'rate': 15.0,
                        'total': 840.0,
                      },
                    ],
                  },
                },
                onAdd: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(fieldByLabel('Bill No / Job ID (Optional)'));
        await tester.pump();
        await tester.enterText(
          fieldByLabel('Bill No / Job ID (Optional)'),
          '30396',
        );
        for (int i = 0; i < 8; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();

        expect(find.text('SHAHID THANGETATHIL'), findsOneWidget);
        expect(find.text('Job Qty: 56 / task'), findsOneWidget);
        expect(find.text('Cutting: 56/56 ✓'), findsOneWidget);
        expect(find.text('Welding: 56/56 ✓'), findsOneWidget);
        expect(find.text('Over +56'), findsNothing);

        // Selecting a brand new 3rd task type ('Fitting') tracks against 56/56 cleanly
        await tester.enterText(fieldByLabel('Task Name'), 'Fitting');
        await tester.enterText(fieldByLabel('Total Pieces'), '56');
        await tester.pumpAndSettle();

        expect(find.text('Fitting: 0 / 56 (+56)'), findsOneWidget);
        expect(find.text('0 Rem (Complete)'), findsOneWidget);
        expect(find.textContaining('Over +'), findsNothing);

        // Selecting an already completed task ('Cutting') warns Over ONLY when exceeding 56
        await tester.enterText(fieldByLabel('Task Name'), 'Cutting');
        await tester.enterText(fieldByLabel('Total Pieces'), '10');
        await tester.pumpAndSettle();

        expect(find.text('Cutting: 56 / 56 (+10)'), findsOneWidget);
        expect(find.text('Over +10'), findsOneWidget);
      },
    );

    testWidgets(
      'JobCardMobile shows separate Complete progress rows per task instead of +56 Extra',
      (tester) async {
        final jobs = await tester.runAsync(
          () => DatabaseHelper.instance.getActiveJobs(),
        );
        final job = jobs!.first;

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: JobCardMobile(
                    job: job,
                    ref: _DummyWidgetRef(),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Piece • Cutting'), findsOneWidget);
        expect(find.text('Piece • Welding'), findsOneWidget);
        expect(find.text('56 / 56 • Complete'), findsNWidgets(2));
        expect(find.textContaining('Extra'), findsNothing);
      },
    );
  });
}

class _DummyWidgetRef implements WidgetRef {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
