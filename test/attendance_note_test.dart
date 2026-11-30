import 'package:flutter_test/flutter_test.dart';
import 'package:micro/database_helper.dart';

void main() {
  group('attendance note round-trip', () {
    late dynamic db; // raw sqflite Database

    setUp(() async {
      db = await DatabaseHelper.instance.openInMemoryForTest();
    });

    tearDown(() async {
      await DatabaseHelper.instance.close();
    });

    test('note is saved and loaded back correctly', () async {
      await db.insert('workers', {
        'id': 1,
        'name': 'Note Tester',
        'rate': 500.0,
        'wage_type': 'daily',
        'ot_type': 'none',
        'ot_val': 0.0,
        'piece_items': '[]',
        'employee_phone': '',
        'status': 'Active',
        'employee_number': 99,
      });

      await DatabaseHelper.instance.updateWorkerAttendance(1, [
        {
          'date': '2026-11-30',
          'fraction': 1.0,
          'ot': 0.0,
          'pieces': 0.0,
          'tasks': [],
          'locked_daily_wage': 500.0,
          'note': 'Outside client job – Ajmal tailors',
        },
      ]);

      final workers = await DatabaseHelper.instance.getWorkersWithAttendance();
      final worker = workers.firstWhere((w) => w['id'] == 1);
      final attData = worker['attendance_data'] as Map<String, dynamic>;
      expect(attData.containsKey('2026-11-30'), isTrue);
      expect(
        attData['2026-11-30']['note'],
        'Outside client job – Ajmal tailors',
      );
    });

    test('note defaults to empty string when not provided', () async {
      await db.insert('workers', {
        'id': 2,
        'name': 'Note Default',
        'rate': 400.0,
        'wage_type': 'piece',
        'ot_type': 'none',
        'ot_val': 0.0,
        'piece_items': '[]',
        'employee_phone': '',
        'status': 'Active',
        'employee_number': 100,
      });

      await DatabaseHelper.instance.updateWorkerAttendance(2, [
        {
          'date': '2026-11-28',
          'fraction': 0.0,
          'ot': 0.0,
          'pieces': 15.0,
          'tasks': [],
          'locked_daily_wage': 400.0,
          // note intentionally omitted
        },
      ]);

      final workers = await DatabaseHelper.instance.getWorkersWithAttendance();
      final worker = workers.firstWhere((w) => w['id'] == 2);
      final attData = worker['attendance_data'] as Map<String, dynamic>;
      expect(attData['2026-11-28']['note'], '');
    });

    test('note can be overwritten on re-save', () async {
      await db.insert('workers', {
        'id': 3,
        'name': 'Note Update',
        'rate': 600.0,
        'wage_type': 'daily',
        'ot_type': 'none',
        'ot_val': 0.0,
        'piece_items': '[]',
        'employee_phone': '',
        'status': 'Active',
        'employee_number': 101,
      });

      await DatabaseHelper.instance.updateWorkerAttendance(3, [
        {
          'date': '2026-11-27',
          'fraction': 1.0,
          'ot': 2.0,
          'pieces': 0.0,
          'tasks': [],
          'locked_daily_wage': 600.0,
          'note': 'First note',
        },
      ]);

      // Overwrite with new note
      await DatabaseHelper.instance.updateWorkerAttendance(3, [
        {
          'date': '2026-11-27',
          'fraction': 1.0,
          'ot': 2.0,
          'pieces': 0.0,
          'tasks': [],
          'locked_daily_wage': 600.0,
          'note': 'Updated note – extra overtime approved',
        },
      ]);

      final workers = await DatabaseHelper.instance.getWorkersWithAttendance();
      final worker = workers.firstWhere((w) => w['id'] == 3);
      final attData = worker['attendance_data'] as Map<String, dynamic>;
      expect(
        attData['2026-11-27']['note'],
        'Updated note – extra overtime approved',
      );
    });
  });
}
