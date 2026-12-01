import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:micro/widgets/job_card_mobile.dart';
import 'package:micro/widgets/responsive_two_column_list.dart';

void main() {
  testWidgets('ResponsiveTwoColumnList lays out 2 columns per row when twoColumns is true', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ResponsiveTwoColumnList(
            itemCount: 3,
            twoColumns: true,
            itemBuilder: (context, index) => Text('Item $index'),
          ),
        ),
      ),
    );

    expect(find.text('Item 0'), findsOneWidget);
    expect(find.text('Item 1'), findsOneWidget);
    expect(find.text('Item 2'), findsOneWidget);

    final pos0 = tester.getTopLeft(find.text('Item 0'));
    final pos1 = tester.getTopLeft(find.text('Item 1'));
    final pos2 = tester.getTopLeft(find.text('Item 2'));

    // Item 0 and Item 1 share the first row; Item 1 is to the right of Item 0.
    expect(pos0.dy, equals(pos1.dy));
    expect(pos1.dx, greaterThan(pos0.dx));

    // Item 2 wraps onto the second row below Item 0 cleanly.
    expect(pos2.dy, greaterThan(pos0.dy));
    expect(pos2.dx, equals(pos0.dx));
  });

  testWidgets('ResponsiveTwoColumnList stacks 1 item per row when twoColumns is false', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ResponsiveTwoColumnList(
            itemCount: 2,
            twoColumns: false,
            itemBuilder: (context, index) => Text('Item $index'),
          ),
        ),
      ),
    );

    final pos0 = tester.getTopLeft(find.text('Item 0'));
    final pos1 = tester.getTopLeft(find.text('Item 1'));

    expect(pos1.dy, greaterThan(pos0.dy));
    expect(pos1.dx, equals(pos0.dx));
  });

  testWidgets('ResponsiveTwoColumnList keeps sibling card unstretched when one card expands', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final jobs = [
      <String, dynamic>{
        'id': 1,
        'bill_no': '3',
        'client_name': 'Client Three',
        'status': 'Nothing',
        'total_cost': 10000.0,
        'target_qty': 40,
        'delivered_sum': 0,
        'piece_done_sum': 0.0,
        'piece_done_by_task': const [],
        'created_at': '2026-11-30T10:00:00.000',
      },
      <String, dynamic>{
        'id': 2,
        'bill_no': '2',
        'client_name': 'Client Two',
        'status': 'Nothing',
        'total_cost': 2000.0,
        'target_qty': 10,
        'delivered_sum': 0,
        'piece_done_sum': 20.0,
        'piece_done_by_task': const [
          {'name': 'gas welding', 'qty': 15.0},
          {'name': 'gas', 'qty': 5.0},
        ],
        'created_at': '2026-11-30T10:00:00.000',
      },
      <String, dynamic>{
        'id': 3,
        'bill_no': '1',
        'client_name': 'Client One',
        'status': 'Nothing',
        'total_cost': 3600.0,
        'target_qty': 15,
        'delivered_sum': 0,
        'piece_done_sum': 0.0,
        'piece_done_by_task': const [],
        'created_at': '2026-11-30T10:00:00.000',
      },
    ];

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ResponsiveTwoColumnList(
              itemCount: jobs.length,
              twoColumns: true,
              independentColumns: true,
              itemBuilder: (ctx, i) => JobCardMobile(
                job: jobs[i],
                ref: _FakeWidgetRef(),
                margin: EdgeInsets.zero,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final cards = find.byType(JobCardMobile);
    final initialHeight0 = tester.getRect(cards.at(0)).height;
    final initialTop2 = tester.getTopLeft(cards.at(2)).dy;

    // Expanding the right-column card must not stretch or push left-column cards
    await tester.tap(find.byIcon(Icons.expand_more).at(1));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final rect0After = tester.getRect(cards.at(0));
    final rect1After = tester.getRect(cards.at(1));
    final top2After = tester.getTopLeft(cards.at(2)).dy;
    expect(rect0After.height, equals(initialHeight0));
    expect(top2After, equals(initialTop2));
    expect(rect1After.height, greaterThan(rect0After.height));
  });
}

class _FakeWidgetRef implements WidgetRef {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
