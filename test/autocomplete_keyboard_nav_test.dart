import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:micro/database_helper.dart';
import 'package:micro/widgets/receipt_form.dart';
import 'package:micro/widgets/scrollable_autocomplete_options.dart';

void main() {
  group('Autocomplete keyboard navigation (ArrowDown, ArrowUp, Enter, Esc)', () {
    testWidgets(
      'Arrow keys highlight items, Enter selects, and Esc closes dropdown before closing parent Dialog',
      (tester) async {
        final items = ['Iron Pipe 2"', 'Steel Sheet 16G', 'Angle Bar 25mm'];
        String? selected;

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () {
                      showDialog<void>(
                        context: context,
                        builder: (dialogCtx) => Dialog(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: AutocompleteKeyboardScope(
                              builder: (_, isOpen) => Autocomplete<String>(
                                optionsBuilder: (v) => v.text.isEmpty
                                    ? const Iterable.empty()
                                    : items.where(
                                        (o) => o.toLowerCase().contains(
                                              v.text.toLowerCase(),
                                            ),
                                      ),
                                onSelected: (val) => selected = val,
                                optionsViewBuilder: (_, onSelected, options) =>
                                    ScrollableAutocompleteOptions<String>(
                                  options: options,
                                  onSelected: onSelected,
                                  isOpenNotifier: isOpen,
                                  itemBuilder: (_, option) => Padding(
                                    padding: const EdgeInsets.all(10),
                                    child: Text(option),
                                  ),
                                ),
                                fieldViewBuilder: (ctx, ctrl, focus, submit) {
                                  return AutocompleteKeyboardTarget(
                                    focusNode: focus,
                                    onFieldSubmitted: submit,
                                    isOptionsOpen: isOpen,
                                    child: TextFormField(
                                      controller: ctrl,
                                      focusNode: focus,
                                      minLines: 1,
                                      maxLines: 2,
                                      textInputAction: TextInputAction.next,
                                      onFieldSubmitted: (_) => submit(),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                    child: const Text('Open Form'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Form'));
        await tester.pumpAndSettle();

        final fieldFinder = find.byType(TextFormField);
        expect(fieldFinder, findsOneWidget);

        // Type 'e' -> matches all 3 options
        await tester.enterText(fieldFinder, 'e');
        await tester.pumpAndSettle();

        expect(find.text('Iron Pipe 2"'), findsOneWidget);
        expect(find.text('Steel Sheet 16G'), findsOneWidget);
        expect(find.text('Angle Bar 25mm'), findsOneWidget);

        // First Esc closes ONLY the dropdown popup, keeping Dialog open
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        expect(find.text('Steel Sheet 16G'), findsNothing);
        expect(fieldFinder, findsOneWidget);

        // ArrowDown re-opens & advances (0 -> 1 -> 2), ArrowUp moves back (2 -> 1: "Steel Sheet 16G")
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();

        // Enter selects highlighted option ("Steel Sheet 16G")
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(selected, 'Steel Sheet 16G');
        expect(find.text('Steel Sheet 16G'), findsOneWidget); // now in field text

        // Esc when dropdown is closed closes the Dialog itself
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(fieldFinder, findsNothing);
      },
    );

    testWidgets(
      'ReceiptForm New Job Order closes on Esc immediately and after dismissing Material dropdown',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.runAsync(() async {
          final db = await DatabaseHelper.instance.openInMemoryForTest();
          await db.insert('jobs', {
            'bill_no': '1',
            'client_name': 'Seed Client',
            'items': jsonEncode({
              'in': [
                {'id': 'm1', 'name': 'Iron Pipe 2"', 'qty': 5},
              ],
              'out': [
                {'id': 'p1', 'name': 'Gate Grill', 'qty': 1, 'rate': 100.0},
              ],
            }),
            'created_at': '2026-11-30T10:00:00',
            'status': 'Nothing',
          });
        });
        addTearDown(() async {
          await tester.runAsync(() => DatabaseHelper.instance.close());
        });

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(0.55),
                ),
                child: child!,
              ),
              home: Builder(
                builder: (context) => Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      onPressed: () => ReceiptForm.show(context),
                      child: const Text('New Order'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        Future<void> pumpDbWork() async {
          for (int i = 0; i < 8; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump();
          }
          await tester.pumpAndSettle();
        }

        // 1. Open ReceiptForm -> immediate Esc closes it cleanly
        await tester.tap(find.text('New Order'));
        await tester.pumpAndSettle();
        await pumpDbWork();
        expect(find.text('New Job Order'), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text('New Job Order'), findsNothing);

        // 2. Re-open -> open Material Name dropdown -> 1st Esc hides dropdown only -> 2nd Esc closes dialog
        await tester.tap(find.text('New Order'));
        await tester.pumpAndSettle();
        await pumpDbWork();
        expect(find.text('New Job Order'), findsOneWidget);

        final matField = find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.hintText == 'e.g. Iron Pipe 2"',
        );
        await tester.tap(matField);
        await tester.pump();
        await tester.enterText(matField, 'Iron');
        await tester.pumpAndSettle();

        expect(find.text('Iron Pipe 2"'), findsOneWidget);

        // First Esc hides dropdown, keeps New Job Order open
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text('Iron Pipe 2"'), findsNothing);
        expect(find.text('New Job Order'), findsOneWidget);

        // Second Esc closes New Job Order
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text('New Job Order'), findsNothing);
      },
    );
  });
}
