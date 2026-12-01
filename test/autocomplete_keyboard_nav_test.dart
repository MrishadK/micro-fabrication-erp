import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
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
  });
}
