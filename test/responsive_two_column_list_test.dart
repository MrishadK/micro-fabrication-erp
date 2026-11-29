import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
}
