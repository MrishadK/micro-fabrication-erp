import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:micro/database_helper.dart';

void main() {
  group('Piece-work job collision prevention tests', () {
    late dynamic db;

    setUp(() async {
      db = await DatabaseHelper.instance.openInMemoryForTest();
    });

    tearDown(() async {
      await DatabaseHelper.instance.close();
    });

    test('taskMatchesJob matches direct job_id regardless of bill_no', () {
      final task = {'job_id': 10, 'page_no': '999', 'qty': 5.0};
      final job = {'id': 10, 'bill_no': '2'};
      expect(DatabaseHelper.taskMatchesJob(task, job), isTrue);

      final otherJob = {'id': 11, 'bill_no': '999'};
      expect(DatabaseHelper.taskMatchesJob(task, otherJob), isFalse);
    });

    test('taskMatchesJob rejects tasks predating job creation date', () {
      // Historical task logged on 2026-02-23 with bill '2'
      final legacyTask = {'page_no': '2', 'qty': 10.0};
      // Brand new job created on 2026-11-30 with bill '2'
      final newJob = {
        'id': 20,
        'bill_no': '2',
        'created_at': '2026-11-30T10:00:00.000',
        'client_name': 'New Client',
      };

      // Must be rejected because 2026-02-23 < 2026-11-30
      expect(
        DatabaseHelper.taskMatchesJob(
          legacyTask,
          newJob,
          taskDate: '2026-02-23',
        ),
        isFalse,
      );

      // Same task with date on or after job creation is accepted
      expect(
        DatabaseHelper.taskMatchesJob(
          legacyTask,
          newJob,
          taskDate: '2026-11-30',
        ),
        isTrue,
      );
    });

    test('taskMatchesJob rejects tasks with mismatched client names', () {
      final taskWithClient = {
        'page_no': '2',
        'client_name': 'Rishad Tailors',
        'qty': 10.0,
      };
      final newJob = {
        'id': 20,
        'bill_no': '2',
        'created_at': '2026-11-30T10:00:00.000',
        'client_name': 'Kashmir Fabrics',
      };

      // Rejects because client names conflict
      expect(
        DatabaseHelper.taskMatchesJob(
          taskWithClient,
          newJob,
          taskDate: '2026-11-30',
        ),
        isFalse,
      );

      // Accepts if client matches
      final matchingJob = {
        'id': 20,
        'bill_no': '2',
        'created_at': '2026-11-30T10:00:00.000',
        'client_name': 'Rishad Tailors',
      };
      expect(
        DatabaseHelper.taskMatchesJob(
          taskWithClient,
          matchingJob,
          taskDate: '2026-11-30',
        ),
        isTrue,
      );
    });

    test(
      'Brand new job with reused bill number has 0 piece_done_sum despite old ghost tasks',
      () async {
        // Setup worker and old attendance record from 9 months ago on bill '2'
        await db.insert('workers', {
          'id': 1,
          'name': 'Worker 1',
          'rate': 500.0,
          'wage_type': 'piece',
          'employee_number': 1,
        });

        await db.insert('worker_attendance', {
          'worker_id': 1,
          'date': '2026-02-23',
          'tasks': jsonEncode([
            {
              'id': '101',
              'page_no': '2',
              'name': 'Leveling',
              'qty': 20.0,
              'rate': 10.0,
              'total': 200.0,
              'client_name': 'Old Client',
            },
          ]),
        });

        // Insert a brand new job order created today with bill_no '2'
        await db.insert('jobs', {
          'id': 5,
          'bill_no': '2',
          'client_name': 'Brand New Client',
          'created_at': '2026-11-30T12:00:00.000',
          'target_qty': 40,
          'status': 'Pending',
        });

        // Retrieve active jobs
        final activeJobs = await DatabaseHelper.instance.getActiveJobs();
        expect(activeJobs.length, 1);
        final job = activeJobs.first;

        // piece_done_sum MUST be 0.0, NOT 20.0!
        expect(job['piece_done_sum'], 0.0);
      },
    );

    test('deleteJob unlinks piece-work tasks in attendance without losing worker pay', () async {
      await db.insert('workers', {
        'id': 2,
        'name': 'Worker 2',
        'rate': 400.0,
        'wage_type': 'piece',
        'employee_number': 2,
      });

      await db.insert('jobs', {
        'id': 9,
        'bill_no': '77',
        'client_name': 'To Delete',
        'created_at': '2026-11-30T10:00:00.000',
        'target_qty': 50,
        'status': 'Pending',
      });

      await db.insert('worker_attendance', {
        'worker_id': 2,
        'date': '2026-11-30',
        'tasks': jsonEncode([
          {
            'id': '201',
            'job_id': 9,
            'page_no': '77',
            'name': 'Welding',
            'qty': 15.0,
            'rate': 20.0,
            'total': 300.0,
          },
        ]),
      });

      // Delete the job
      await DatabaseHelper.instance.deleteJob(9);

      // Verify attendance still exists and earnings are kept
      final attRows = await db.query(
        'worker_attendance',
        where: 'worker_id = ?',
        whereArgs: [2],
      );
      expect(attRows.isNotEmpty, isTrue);
      final tasks = jsonDecode(attRows.first['tasks'] as String) as List;
      expect(tasks.length, 1);
      final task = tasks.first as Map<String, dynamic>;

      // Earnings preserved
      expect(task['name'], 'Welding');
      expect(task['qty'], 15.0);
      expect(task['total'], 300.0);

      // Job linkage uncoupled
      expect(task['job_id'], isNull);
      expect(task['page_no'], '');
    });
  });
}
