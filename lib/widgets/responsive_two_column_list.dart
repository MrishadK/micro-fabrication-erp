import 'package:flutter/material.dart';

/// Displays [itemCount] items as a vertical list on narrow screens or as a
/// paired 2-column grid of rows when [twoColumns] is true.
class ResponsiveTwoColumnList extends StatelessWidget {
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final bool twoColumns;
  final EdgeInsetsGeometry padding;
  final double columnSpacing;
  final double rowSpacing;
  final ScrollPhysics? physics;
  final ScrollViewKeyboardDismissBehavior keyboardDismissBehavior;
  final bool stretchRowHeight;

  const ResponsiveTwoColumnList({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    required this.twoColumns,
    this.padding = const EdgeInsets.all(14),
    this.columnSpacing = 12,
    this.rowSpacing = 12,
    this.physics,
    this.keyboardDismissBehavior = ScrollViewKeyboardDismissBehavior.manual,
    this.stretchRowHeight = false,
  });

  @override
  Widget build(BuildContext context) {
    if (!twoColumns) {
      return ListView.builder(
        padding: padding,
        physics: physics,
        keyboardDismissBehavior: keyboardDismissBehavior,
        itemCount: itemCount,
        itemBuilder: itemBuilder,
      );
    }

    final int rowCount = (itemCount / 2).ceil();
    return ListView.builder(
      padding: padding,
      physics: physics,
      keyboardDismissBehavior: keyboardDismissBehavior,
      itemCount: rowCount,
      itemBuilder: (context, rowIndex) {
        final int firstIndex = rowIndex * 2;
        final int secondIndex = firstIndex + 1;
        final bool hasSecond = secondIndex < itemCount;

        final row = Row(
          crossAxisAlignment: stretchRowHeight
              ? CrossAxisAlignment.stretch
              : CrossAxisAlignment.start,
          children: [
            Expanded(child: itemBuilder(context, firstIndex)),
            SizedBox(width: columnSpacing),
            Expanded(
              child: hasSecond
                  ? itemBuilder(context, secondIndex)
                  : const SizedBox.shrink(),
            ),
          ],
        );

        return Padding(
          padding: EdgeInsets.only(
            bottom: rowIndex == rowCount - 1 ? 0 : rowSpacing,
          ),
          child: stretchRowHeight ? IntrinsicHeight(child: row) : row,
        );
      },
    );
  }
}
