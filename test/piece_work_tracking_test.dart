import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:micro/database_helper.dart';

void main() {
  group('Piece-work job tracking helpers', () {
    test('extractJobTargetQty uses target_qty when positive', () {
      expect(DatabaseHelper.extractJobTargetQty({'target_qty': 50}), 50);
    });

    test('extractJobTargetQty sums items out quantities as fallback', () {
      final job = {
        'target_qty': 0,
        'items': jsonEncode({
          'in': [
            {'name': 'Raw', 'qty': 10},
          ],
          'out': [
            {'name': 'Part A', 'qty': 30},
            {'name': 'Part B', 'qty': 20},
          ],
        }),
      };
      expect(DatabaseHelper.extractJobTargetQty(job), 50);
    });

    test('resolveJobBillKey prefers trimmed bill_no, falls back to id', () {
      expect(
        DatabaseHelper.resolveJobBillKey({'id': 4, 'bill_no': ' 301 '}),
        '301',
      );
      expect(DatabaseHelper.resolveJobBillKey({'id': 4, 'bill_no': ''}), '4');
      expect(DatabaseHelper.resolveJobBillKey({'id': 4, 'bill_no': null}), '4');
    });

    test(
      'sumTasksPiecesForBill & sumAttendanceMapPiecesForBill aggregate matching tasks without double-counting excluded day',
      () {
        final attendanceMap = {
          '2026-11-28': {
            'tasks': [
              {'page_no': '101', 'name': 'Welding', 'qty': 15.0},
              {'page_no': '102', 'name': 'Cutting', 'qty': 9.0},
            ],
          },
          '2026-11-29': {
            'tasks': [
              {'page_no': '101', 'name': 'Welding', 'qty': 10.0},
            ],
          },
        };

        // Yesterday alone when excluding today's active sheet
        final yesterdayDone = DatabaseHelper.sumAttendanceMapPiecesForBill(
          attendanceMap,
          ' 101 ',
          excludeDateKey: '2026-11-29',
        );
        expect(yesterdayDone, 15.0);

        // Yesterday + today's sheet tasks = 25 out of 50 -> 25 remaining
        final todayDone = DatabaseHelper.sumTasksPiecesForBill(
          attendanceMap['2026-11-29']!['tasks']!,
          '101',
        );
        final totalDone = yesterdayDone + todayDone;
        expect(totalDone, 25.0);
        expect(50 - totalDone, 25.0);
      },
    );

    test('formatPieceQty formats integers cleanly and preserves decimals', () {
      expect(DatabaseHelper.formatPieceQty(25.0), '25');
      expect(DatabaseHelper.formatPieceQty(12.5), '12.5');
    });
  });
}
