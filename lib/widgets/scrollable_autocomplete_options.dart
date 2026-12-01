import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Holds and disposes a [ValueNotifier<bool>] tracking whether an [Autocomplete]
/// options overlay is currently open, enabling clean `Up`/`Down`/`Enter`/`Esc`
/// keyboard navigation without leaks across rebuilds.
class AutocompleteKeyboardScope extends StatefulWidget {
  final Widget Function(BuildContext context, ValueNotifier<bool> isOpen)
      builder;

  const AutocompleteKeyboardScope({super.key, required this.builder});

  @override
  State<AutocompleteKeyboardScope> createState() =>
      _AutocompleteKeyboardScopeState();
}

class _AutocompleteKeyboardScopeState extends State<AutocompleteKeyboardScope> {
  final ValueNotifier<bool> _isOpen = ValueNotifier<bool>(false);

  @override
  void dispose() {
    _isOpen.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _isOpen);
}

/// Wraps the [TextField] / [TextFormField] returned from `fieldViewBuilder` so its
/// [BuildContext] sits strictly *below* [RawAutocomplete]'s internal [Actions].
/// That ensures `ArrowUp`, `ArrowDown`, `Enter`, and `Esc` target the autocomplete
/// overlay rather than multi-line cursor movement or a parent [Dialog].
class AutocompleteKeyboardTarget extends StatelessWidget {
  final FocusNode focusNode;
  final VoidCallback onFieldSubmitted;
  final ValueNotifier<bool> isOptionsOpen;
  final Widget child;

  const AutocompleteKeyboardTarget({
    super.key,
    required this.focusNode,
    required this.onFieldSubmitted,
    required this.isOptionsOpen,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    attachAutocompleteKeyboardHandler(
      autocompleteContext: context,
      focusNode: focusNode,
      onFieldSubmitted: onFieldSubmitted,
      isOptionsOpen: isOptionsOpen,
    );
    return child;
  }
}

/// Attaches Up/Down/Enter/Esc keyboard navigation to an [Autocomplete] text field's
/// [FocusNode]. [autocompleteContext] must be a descendant of [RawAutocomplete]'s
/// `Actions` widget (e.g. via [AutocompleteKeyboardTarget]).
void attachAutocompleteKeyboardHandler({
  required BuildContext autocompleteContext,
  required FocusNode focusNode,
  required VoidCallback onFieldSubmitted,
  ValueNotifier<bool>? isOptionsOpen,
}) {
  focusNode.onKeyEvent = (node, event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;

    if (key == LogicalKeyboardKey.arrowDown) {
      final action = Actions.maybeFind<AutocompleteNextOptionIntent>(
        autocompleteContext,
      );
      if (action != null &&
          action.isEnabled(const AutocompleteNextOptionIntent())) {
        Actions.invoke(
          autocompleteContext,
          const AutocompleteNextOptionIntent(),
        );
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (key == LogicalKeyboardKey.arrowUp) {
      final action = Actions.maybeFind<AutocompletePreviousOptionIntent>(
        autocompleteContext,
      );
      if (action != null &&
          action.isEnabled(const AutocompletePreviousOptionIntent())) {
        Actions.invoke(
          autocompleteContext,
          const AutocompletePreviousOptionIntent(),
        );
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (key == LogicalKeyboardKey.escape) {
      if (isOptionsOpen == null || isOptionsOpen.value) {
        final action = Actions.maybeFind<DismissIntent>(autocompleteContext);
        if (action != null && action.isEnabled(const DismissIntent())) {
          Actions.invoke(autocompleteContext, const DismissIntent());
          isOptionsOpen?.value = false;
          return KeyEventResult.handled;
        }
      }
      return KeyEventResult.ignored;
    }

    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (isOptionsOpen != null && isOptionsOpen.value) {
        onFieldSubmitted();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    return KeyEventResult.ignored;
  };
}

/// Touch-friendly, keyboard-navigable, scrollable Autocomplete options overlay
/// designed for both Android mobile and Windows desktop.
class ScrollableAutocompleteOptions<T extends Object> extends StatefulWidget {
  final Iterable<T> options;
  final AutocompleteOnSelected<T> onSelected;
  final Widget Function(BuildContext context, T option) itemBuilder;
  final double maxHeight;
  final double? preferredWidth;
  final ValueNotifier<bool>? isOpenNotifier;

  const ScrollableAutocompleteOptions({
    super.key,
    required this.options,
    required this.onSelected,
    required this.itemBuilder,
    this.maxHeight = 200,
    this.preferredWidth,
    this.isOpenNotifier,
  });

  @override
  State<ScrollableAutocompleteOptions<T>> createState() =>
      _ScrollableAutocompleteOptionsState<T>();
}

class _ScrollableAutocompleteOptionsState<T extends Object>
    extends State<ScrollableAutocompleteOptions<T>> {
  final ScrollController _scrollController = ScrollController();
  final Map<int, GlobalKey> _itemKeys = {};
  int _lastHighlightedIndex = -1;

  @override
  void initState() {
    super.initState();
    widget.isOpenNotifier?.value = true;
  }

  @override
  void dispose() {
    widget.isOpenNotifier?.value = false;
    _scrollController.dispose();
    super.dispose();
  }

  void _ensureHighlightedVisible(int highlightedIndex) {
    if (highlightedIndex == _lastHighlightedIndex) return;
    _lastHighlightedIndex = highlightedIndex;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final key = _itemKeys[highlightedIndex];
      final itemCtx = key?.currentContext;
      if (itemCtx != null) {
        Scrollable.ensureVisible(
          itemCtx,
          alignment: 0.5,
          duration: const Duration(milliseconds: 110),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final highlightedIndex = AutocompleteHighlightedOption.of(context);
    final optionCount = widget.options.length;
    if (optionCount > 0 &&
        highlightedIndex >= 0 &&
        highlightedIndex < optionCount) {
      _ensureHighlightedVisible(highlightedIndex);
    }

    final media = MediaQuery.of(context);
    final visibleHeight =
        math.max(200.0, media.size.height - media.viewInsets.bottom);
    final effectiveMaxHeight = math.max(
      110.0,
      math.min(widget.maxHeight, visibleHeight * 0.34),
    );

    return Material(
      elevation: (!kIsWeb && Platform.isWindows) ? 0 : 6,
      color: Colors.white,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xFFCBD5E1)),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: widget.preferredWidth ?? double.infinity,
          maxHeight: effectiveMaxHeight,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Scrollbar(
                controller: _scrollController,
                thumbVisibility: true,
                interactive: true,
                child: ListView.separated(
                  controller: _scrollController,
                  primary: false,
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  physics: const AlwaysScrollableScrollPhysics(
                    parent: ClampingScrollPhysics(),
                  ),
                  itemCount: optionCount,
                  separatorBuilder: (_, __) =>
                      const Divider(height: 1, color: Color(0xFFF1F5F9)),
                  itemBuilder: (BuildContext context, int index) {
                    final option = widget.options.elementAt(index);
                    final isHighlighted = index == highlightedIndex;
                    final itemKey = _itemKeys.putIfAbsent(index, GlobalKey.new);
                    return Container(
                      key: itemKey,
                      decoration: BoxDecoration(
                        color: isHighlighted
                            ? const Color(0xFFE0E7FF)
                            : Colors.transparent,
                        border: Border(
                          left: BorderSide(
                            color: isHighlighted
                                ? const Color(0xFF1A237E)
                                : Colors.transparent,
                            width: 3,
                          ),
                        ),
                      ),
                      child: InkWell(
                        onTap: () => widget.onSelected(option),
                        child: widget.itemBuilder(context, option),
                      ),
                    );
                  },
                ),
              ),
            ),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: const BoxDecoration(
                color: Color(0xFFF8FAFC),
                border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
              ),
              child: const Text(
                '↑↓ Navigate  •  Enter Select  •  Esc Close',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10,
                  color: Color(0xFF64748B),
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
