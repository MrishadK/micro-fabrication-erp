import 'package:flutter_test/flutter_test.dart';
import 'package:micro/database_helper.dart';
import 'package:micro/services/pdf_service.dart';

void main() {
  group('PdfService.resolveReceiptDate', () {
    test('Detailed Bill uses completed_at instead of created_at', () {
      final resolved = PdfService.resolveReceiptDate({
        'created_at': '2026-10-15T10:00:00.000',
        'completed_at': '2026-11-30T14:30:00.000',
      }, isDetailed: true);
      expect(resolved, DateTime.parse('2026-11-30T14:30:00.000'));
    });

    test(
      'Detailed Bill falls back to latest delivery date when completed_at is null',
      () {
        final resolved = PdfService.resolveReceiptDate(
          {
            'created_at': '2026-10-15T10:00:00.000',
            'completed_at': null,
          },
          isDetailed: true,
          latestDeliveryDate: '2026-11-28T09:00:00.000',
        );
        expect(resolved, DateTime.parse('2026-11-28T09:00:00.000'));
      },
    );

    test(
      'Detailed Bill falls back to created_at when no delivery/completion date exists',
      () {
        final resolved = PdfService.resolveReceiptDate({
          'created_at': '2026-10-15T10:00:00.000',
          'completed_at': null,
        }, isDetailed: true);
        expect(resolved, DateTime.parse('2026-10-15T10:00:00.000'));
      },
    );

    test('Simple Job Card always keeps job created_at date', () {
      final resolved = PdfService.resolveReceiptDate(
        {
          'created_at': '2026-10-15T10:00:00.000',
          'completed_at': '2026-11-30T14:30:00.000',
        },
        isDetailed: false,
        latestDeliveryDate: '2026-11-29T09:00:00.000',
      );
      expect(resolved, DateTime.parse('2026-10-15T10:00:00.000'));
    });

    test(
      'updateStatus Ready saves Work Ready date for Final Bill and Done preserves it',
      () async {
        final db = await DatabaseHelper.instance.openInMemoryForTest();
        addTearDown(() async => DatabaseHelper.instance.close());

        final jobId = await db.insert('jobs', {
          'bill_no': '501',
          'client_name': 'Faisal',
          'created_at': '2026-11-10T09:00:00.000',
          'status': 'Ongoing',
        });

        // Mark Work Ready with custom date 2026-11-25
        await DatabaseHelper.instance.updateStatus(
          jobId,
          'Ready',
          completedAt: '2026-11-25T00:00:00.000',
        );

        var rows = await db.query('jobs', where: 'id = ?', whereArgs: [jobId]);
        expect(rows.first['status'], 'Ready');
        expect(
          PdfService.resolveReceiptDate(rows.first, isDetailed: true),
          DateTime.parse('2026-11-25T00:00:00.000'),
        );
        expect(
          PdfService.resolveReceiptDate(rows.first, isDetailed: false),
          DateTime.parse('2026-11-10T09:00:00.000'),
        );

        // Moving from Ready -> Done preserves the Work Ready date instead of overwriting it
        await DatabaseHelper.instance.updateStatus(jobId, 'Done');
        rows = await db.query('jobs', where: 'id = ?', whereArgs: [jobId]);
        expect(
          PdfService.resolveReceiptDate(rows.first, isDetailed: true),
          DateTime.parse('2026-11-25T00:00:00.000'),
        );
      },
    );
  });
}
