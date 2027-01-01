import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xterm_plus/src/ui/custom_text_edit.dart';
import 'package:xterm_plus/xterm_plus.dart';

// The iOS edit menu. A paste from a menu Flutter draws reads the clipboard
// from Dart, which iOS answers with a permission prompt every time; the
// system menu's paste does not ask.

void main() {
  late List<MethodCall> calls;
  late String? copied;
  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);

  setUp(() {
    calls = [];
    copied = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          calls.add(call);
          switch (call.method) {
            case 'Clipboard.hasStrings':
              return <String, bool>{'value': true};
            case 'Clipboard.setData':
              copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  List<Map<Object?, Object?>> shownItems() {
    final call = calls.lastWhere(
      (call) => call.method == 'ContextMenu.showSystemContextMenu',
    );
    return [
      for (final item in (call.arguments as Map)['items'] as List)
        item as Map<Object?, Object?>,
    ];
  }

  testWidgets('the system menu pastes as a paste, without a clipboard read', (
    tester,
  ) async {
    final harness = await _pump(tester);
    harness.terminal.write('\x1b[?2004h');

    await harness.longPressAt(30, 2);

    expect(find.byType(TextSelectionToolbar), findsNothing);
    expect(shownItems().first['type'], 'paste');

    // What the platform view does with the menu's paste: inserts the
    // clipboard as typed text.
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'ls\nrm',
        selection: TextSelection.collapsed(offset: 5),
      ),
    );
    await tester.pump();

    expect(harness.output.join(), '\x1b[200~ls\nrm\x1b[201~');
    expect(calls.where((call) => call.method == 'Clipboard.getData'), isEmpty);

    // Typing after it is typing again.
    harness.output.clear();
    await _systemHide(tester);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'x',
        selection: TextSelection.collapsed(offset: 1),
      ),
    );
    await tester.pump();
    expect(harness.output.join(), 'x');
  }, variant: ios);

  testWidgets('a menu put away without a paste leaves typing alone', (
    tester,
  ) async {
    final harness = await _pump(tester);
    harness.terminal.write('\x1b[?2004h');

    await harness.longPressAt(30, 2);
    await _systemHide(tester);

    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'x',
        selection: TextSelection.collapsed(offset: 1),
      ),
    );
    await tester.pump();
    expect(harness.output.join(), 'x');
  }, variant: ios);

  testWidgets('copy is the terminal selection, not the input text', (
    tester,
  ) async {
    final harness = await _pump(tester);

    await harness.doubleTapAt(7);

    final items = shownItems();
    final copy = items.firstWhere(
      (item) =>
          item['title'] == const DefaultMaterialLocalizations().copyButtonLabel,
    );
    expect(copy['type'], 'custom');
    expect(items.map((item) => item['type']), contains('paste'));

    await _systemAction(tester, copy['id']! as String);
    await tester.pump();

    expect(copied, 'beta');

    // Typed after an action other than paste: typing.
    harness.terminal.write('\x1b[?2004h');
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'x',
        selection: TextSelection.collapsed(offset: 1),
      ),
    );
    await tester.pump();
    expect(harness.output.join(), 'x');
  }, variant: ios);

  testWidgets('select all puts the menu back, to copy from', (tester) async {
    final harness = await _pump(tester);

    await harness.longPressAt(30, 2);
    final selectAll = shownItems().firstWhere(
      (item) =>
          item['title'] ==
          const DefaultMaterialLocalizations().selectAllButtonLabel,
    );
    calls.clear();
    await _systemAction(tester, selectAll['id']! as String);
    await _systemHide(tester);
    await tester.pump();

    expect(harness.controller.selection, isNotNull);
    expect(
      shownItems().map((item) => item['title']),
      contains(const DefaultMaterialLocalizations().copyButtonLabel),
    );
  }, variant: ios);

  testWidgets('putting the keyboard away puts the menu away', (tester) async {
    final harness = await _pump(tester);
    harness.terminal.write('\x1b[?2004h');

    await harness.longPressAt(30, 2);
    calls.clear();
    harness.key.currentState!.closeKeyboard();
    expect(
      calls.map((call) => call.method),
      contains('ContextMenu.hideSystemContextMenu'),
    );

    harness.key.currentState!.requestKeyboard();
    await tester.pump();
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'x',
        selection: TextSelection.collapsed(offset: 1),
      ),
    );
    await tester.pump();
    expect(harness.output.join(), 'x');
  }, variant: ios);

  testWidgets('a paste the host put in the menu stays the host\'s', (
    tester,
  ) async {
    var hostPasted = 0;
    final harness = await _pump(
      tester,
      toolbarBuilder: (context, state, items) => [
        for (final item in items)
          item.type == ContextMenuButtonType.paste
              ? item.copyWith(onPressed: () => hostPasted++)
              : item,
      ],
    );

    await harness.longPressAt(30, 2);

    final paste = shownItems().first;
    expect(paste['type'], 'custom');
    await _systemAction(tester, paste['id']! as String);
    expect(hostPasted, 1);
  }, variant: ios);

  testWidgets('a host paste routes the system paste through it', (
    tester,
  ) async {
    final pasted = <String>[];
    final harness = await _pump(tester, onPasteText: pasted.add);

    await harness.longPressAt(30, 2);
    expect(shownItems().first['type'], 'paste');
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'ls',
        selection: TextSelection.collapsed(offset: 2),
      ),
    );
    await tester.pump();

    expect(pasted, ['ls']);
    expect(harness.output, isEmpty);
  }, variant: ios);
  group('a paste the platform signals', () {
    tearDown(() => CustomTextEditState.pasteSignalled = false);

    void insert(WidgetTester tester, String text, {TextRange? composing}) {
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
          composing: composing ?? TextRange.empty,
        ),
      );
    }

    Future<_Harness> bracketed(WidgetTester tester) async {
      final harness = await _pump(tester);
      harness.terminal.write('\x1b[?2004h');
      return harness;
    }

    testWidgets('is the insert that ends with it, bracketed', (tester) async {
      final harness = await bracketed(tester);

      CustomTextEditState.expectPaste('ls\nrm');
      insert(tester, 'ls\nrm');
      await tester.pump();
      expect(harness.output.join(), '\x1b[200~ls\nrm\x1b[201~');

      harness.output.clear();
      insert(tester, 'x');
      await tester.pump();
      expect(harness.output.join(), 'x');
    });

    testWidgets('a composition it commits goes first, as typing', (
      tester,
    ) async {
      final harness = await bracketed(tester);

      insert(tester, 'ni', composing: const TextRange(start: 0, end: 2));
      await tester.pump();
      CustomTextEditState.expectPaste('pasted');
      insert(tester, 'nipasted');
      await tester.pump();

      expect(harness.output.join(), 'ni\x1b[200~pasted\x1b[201~');
    });

    testWidgets('an update before it does not take it', (tester) async {
      // The composition committed on its own, then the insert.
      final harness = await bracketed(tester);

      insert(tester, 'ni', composing: const TextRange(start: 0, end: 2));
      await tester.pump();
      CustomTextEditState.expectPaste('ls\nrm');
      insert(tester, 'ni');
      await tester.pump();
      // After what the buffer keeps of the commit.
      insert(tester, 'nils\nrm');
      await tester.pump();

      expect(harness.output.join(), 'ni\x1b[200~ls\nrm\x1b[201~');
    });

    testWidgets('lapses when it never arrives', (tester) async {
      final harness = await bracketed(tester);

      CustomTextEditState.expectPaste('x');
      await tester.pump(const Duration(seconds: 2));
      insert(tester, 'x');
      await tester.pump();
      expect(harness.output.join(), 'x');
    });

    testWidgets('once heard, the menu is no longer guessed from', (
      tester,
    ) async {
      final harness = await bracketed(tester);
      CustomTextEditState.expectPaste('unused');
      await tester.pump(const Duration(seconds: 2));

      await harness.longPressAt(30, 2);
      insert(tester, 'x');
      await tester.pump();
      expect(harness.output.join(), 'x');
    }, variant: ios);
  });

  testWidgets('select all puts the menu over the new selection', (
    tester,
  ) async {
    final harness = await _pump(tester);

    await harness.longPressAt(30, 2);
    final first = calls.lastWhere(
      (call) => call.method == 'ContextMenu.showSystemContextMenu',
    );
    final selectAll = shownItems().firstWhere(
      (item) =>
          item['title'] ==
          const DefaultMaterialLocalizations().selectAllButtonLabel,
    );
    calls.clear();
    await _systemAction(tester, selectAll['id']! as String);
    await _systemHide(tester);
    await tester.pump();

    final again = calls.lastWhere(
      (call) => call.method == 'ContextMenu.showSystemContextMenu',
    );
    expect(
      (again.arguments as Map)['targetRect'],
      isNot((first.arguments as Map)['targetRect']),
    );
  }, variant: ios);

  testWidgets(
    'long-pressing a word shows the iOS system menu once so custom actions fire',
    (tester) async {
      var nativeMenuVisible = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            calls.add(call);
            switch (call.method) {
              case 'Clipboard.hasStrings':
                return <String, bool>{'value': true};
              case 'ContextMenu.showSystemContextMenu':
                // Mirror iOS UIEditMenuInteraction: presenting over an already
                // presented menu fires willDismissMenuForConfiguration for the
                // replaced config.
                if (nativeMenuVisible) {
                  Future<void>.microtask(() => _systemHide(tester));
                }
                nativeMenuVisible = true;
              case 'ContextMenu.hideSystemContextMenu':
                nativeMenuVisible = false;
            }
            return null;
          });

      String? askedText;
      late _Harness harness;
      harness = await _pump(
        tester,
        toolbarBuilder: (context, state, items) {
          final selection =
              harness.key.currentState?.renderTerminal.selectedText?.trim() ??
              '';
          if (selection.isEmpty) return items;
          return [
            ...items,
            ContextMenuButtonItem(
              label: 'Ask AI',
              onPressed: () {
                state.hideToolbar();
                askedText = selection;
              },
            ),
          ];
        },
      );

      await harness.longPressAt(7, 0);

      final showCalls = calls
          .where((call) => call.method == 'ContextMenu.showSystemContextMenu')
          .toList();
      expect(showCalls, hasLength(1));

      final askAi = shownItems().firstWhere(
        (item) => item['title'] == 'Ask AI',
      );
      expect(askAi['type'], 'custom');

      await _systemAction(tester, askAi['id']! as String);
      await tester.pump();

      expect(askedText, 'beta');
    },
    variant: ios,
  );

  testWidgets(
    'long-press drag across words shows the iOS system menu once on release',
    (tester) async {
      String? askedText;
      late _Harness harness;
      harness = await _pump(
        tester,
        toolbarBuilder: (context, state, items) {
          final selection =
              harness.key.currentState?.renderTerminal.selectedText?.trim() ??
              '';
          if (selection.isEmpty) return items;
          return [
            ...items,
            ContextMenuButtonItem(
              label: 'Ask AI',
              onPressed: () {
                state.hideToolbar();
                askedText = selection;
              },
            ),
          ];
        },
      );

      final gesture = await tester.startGesture(harness.offsetOf(7, 0));
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 1));
      expect(
        calls.where((c) => c.method == 'ContextMenu.showSystemContextMenu'),
        isEmpty,
        reason: 'menu should wait until the long-press finger lifts',
      );

      await gesture.moveTo(harness.offsetOf(14, 0));
      await tester.pump();
      expect(
        calls.where((c) => c.method == 'ContextMenu.showSystemContextMenu'),
        isEmpty,
      );

      await gesture.up();
      await tester.pump();
      await tester.pump(kDoubleTapTimeout);

      final showCalls = calls
          .where((call) => call.method == 'ContextMenu.showSystemContextMenu')
          .toList();
      expect(showCalls, hasLength(1));

      final askAi = shownItems().firstWhere(
        (item) => item['title'] == 'Ask AI',
      );
      await _systemAction(tester, askAi['id']! as String);
      await tester.pump();

      expect(askedText, 'beta gamma');
    },
    variant: ios,
  );

  testWidgets(
    'repeated showSelectionToolbar for the same rect updates custom action in place',
    (tester) async {
      var version = 0;
      int? invokedVersion;
      final harness = await _pump(
        tester,
        toolbarBuilder: (context, state, items) {
          final current = ++version;
          return [
            ...items,
            ContextMenuButtonItem(
              label: 'Ask AI',
              onPressed: () => invokedVersion = current,
            ),
          ];
        },
      );

      await harness.doubleTapAt(7);
      final initialShows = calls
          .where((call) => call.method == 'ContextMenu.showSystemContextMenu')
          .length;
      expect(initialShows, 1);

      final lastShow = calls.lastWhere(
        (call) => call.method == 'ContextMenu.showSystemContextMenu',
      );
      final targetRect = (lastShow.arguments as Map)['targetRect'] as Map;
      final rect = Rect.fromLTWH(
        (targetRect['x'] as num).toDouble(),
        (targetRect['y'] as num).toDouble(),
        (targetRect['width'] as num).toDouble(),
        (targetRect['height'] as num).toDouble(),
      );
      harness.key.currentState!.showSelectionToolbar(rect);
      await tester.pump();

      final afterShows = calls
          .where((call) => call.method == 'ContextMenu.showSystemContextMenu')
          .length;
      expect(afterShows, 1);

      final askAi = shownItems().firstWhere(
        (item) => item['title'] == 'Ask AI',
      );
      await _systemAction(tester, askAi['id']! as String);
      await tester.pump();

      expect(invokedVersion, version);
    },
    variant: ios,
  );

  testWidgets(
    'repositioning a shown iOS system menu hides first before re-presenting',
    (tester) async {
      String? askedText;
      late _Harness harness;
      harness = await _pump(
        tester,
        toolbarBuilder: (context, state, items) {
          final selection =
              harness.key.currentState?.renderTerminal.selectedText?.trim() ??
              '';
          if (selection.isEmpty) return items;
          return [
            ...items,
            ContextMenuButtonItem(
              label: 'Ask AI',
              onPressed: () => askedText = selection,
            ),
          ];
        },
      );

      await harness.doubleTapAt(7);
      calls.clear();

      // Expand selection programmatically while the menu is already shown.
      harness.controller.setSelection(
        harness.terminal.buffer.createAnchorFromOffset(const CellOffset(0, 0)),
        harness.terminal.buffer.createAnchorFromOffset(const CellOffset(16, 0)),
      );
      await tester.pump();
      await tester.pump();

      final menuMethods = [
        for (final call in calls)
          if (call.method == 'ContextMenu.hideSystemContextMenu' ||
              call.method == 'ContextMenu.showSystemContextMenu')
            call.method,
      ];
      expect(menuMethods, [
        'ContextMenu.hideSystemContextMenu',
        'ContextMenu.showSystemContextMenu',
      ]);

      final askAi = shownItems().firstWhere(
        (item) => item['title'] == 'Ask AI',
      );
      await _systemAction(tester, askAi['id']! as String);
      await tester.pump();

      expect(askedText, 'alpha beta gamma');
    },
    variant: ios,
  );

  testWidgets(
    'hiding the toolbar cancels a pending iOS system menu reposition',
    (tester) async {
      final harness = await _pump(tester);
      await harness.doubleTapAt(7);
      calls.clear();

      harness.controller.setSelection(
        harness.terminal.buffer.createAnchorFromOffset(const CellOffset(0, 0)),
        harness.terminal.buffer.createAnchorFromOffset(const CellOffset(16, 0)),
      );
      harness.key.currentState!.hideSelectionToolbar();
      await tester.pump();
      await tester.pump();

      expect(
        calls.where((c) => c.method == 'ContextMenu.showSystemContextMenu'),
        isEmpty,
      );
    },
    variant: ios,
  );

  testWidgets(
    'clearing selection during a pending iOS reposition does not resurrect the menu',
    (tester) async {
      final harness = await _pump(tester);
      await harness.doubleTapAt(7);
      calls.clear();

      harness.controller.setSelection(
        harness.terminal.buffer.createAnchorFromOffset(const CellOffset(0, 0)),
        harness.terminal.buffer.createAnchorFromOffset(const CellOffset(16, 0)),
      );
      // Do not call hideSelectionToolbar manually; clearing selection alone
      // must observe the pending toolbar and cancel its re-show.
      harness.controller.clearSelection();
      await tester.pump();
      await tester.pump();

      expect(
        calls.where((c) => c.method == 'ContextMenu.showSystemContextMenu'),
        isEmpty,
      );
    },
    variant: ios,
  );

  testWidgets(
    'back-to-back repositions while hide is in flight coalesce into one show',
    (tester) async {
      String? askedText;
      late _Harness harness;
      harness = await _pump(
        tester,
        toolbarBuilder: (context, state, items) {
          final selection =
              harness.key.currentState?.renderTerminal.selectedText?.trim() ??
              '';
          if (selection.isEmpty) return items;
          return [
            ...items,
            ContextMenuButtonItem(
              label: 'Ask AI',
              onPressed: () => askedText = selection,
            ),
          ];
        },
      );

      await harness.doubleTapAt(7);
      calls.clear();

      harness.controller.setSelection(
        harness.terminal.buffer.createAnchorFromOffset(const CellOffset(0, 0)),
        harness.terminal.buffer.createAnchorFromOffset(const CellOffset(10, 0)),
      );
      harness.controller.setSelection(
        harness.terminal.buffer.createAnchorFromOffset(const CellOffset(0, 0)),
        harness.terminal.buffer.createAnchorFromOffset(const CellOffset(16, 0)),
      );
      await tester.pump();
      await tester.pump();

      final menuMethods = [
        for (final call in calls)
          if (call.method == 'ContextMenu.hideSystemContextMenu' ||
              call.method == 'ContextMenu.showSystemContextMenu')
            call.method,
      ];
      expect(menuMethods, [
        'ContextMenu.hideSystemContextMenu',
        'ContextMenu.showSystemContextMenu',
      ]);

      final askAi = shownItems().firstWhere(
        (item) => item['title'] == 'Ask AI',
      );
      await _systemAction(tester, askAi['id']! as String);
      await tester.pump();

      expect(askedText, 'alpha beta gamma');
    },
    variant: ios,
  );

  testWidgets(
    'changing toolbar button titles at the same rect hides then re-presents',
    (tester) async {
      var label = 'Ask AI';
      var tapped = 0;
      final harness = await _pump(
        tester,
        toolbarBuilder: (context, state, items) => [
          ...items,
          ContextMenuButtonItem(label: label, onPressed: () => tapped++),
        ],
      );

      await harness.doubleTapAt(7);
      final lastShow = calls.lastWhere(
        (call) => call.method == 'ContextMenu.showSystemContextMenu',
      );
      final targetRect = (lastShow.arguments as Map)['targetRect'] as Map;
      final rect = Rect.fromLTWH(
        (targetRect['x'] as num).toDouble(),
        (targetRect['y'] as num).toDouble(),
        (targetRect['width'] as num).toDouble(),
        (targetRect['height'] as num).toDouble(),
      );
      calls.clear();

      label = 'Explain';
      harness.key.currentState!.showSelectionToolbar(rect);
      await tester.pump();
      await tester.pump();

      final menuMethods = [
        for (final call in calls)
          if (call.method == 'ContextMenu.hideSystemContextMenu' ||
              call.method == 'ContextMenu.showSystemContextMenu')
            call.method,
      ];
      expect(menuMethods, [
        'ContextMenu.hideSystemContextMenu',
        'ContextMenu.showSystemContextMenu',
      ]);

      final explain = shownItems().firstWhere(
        (item) => item['title'] == 'Explain',
      );
      await _systemAction(tester, explain['id']! as String);
      await tester.pump();

      expect(tapped, 1);
    },
    variant: ios,
  );

  testWidgets(
    'custom action calling showToolbar waits for iOS dismissal before presenting',
    (tester) async {
      var secondActionRan = false;
      var step = 0;
      late _Harness harness;
      harness = await _pump(
        tester,
        toolbarBuilder: (context, state, items) => [
          ...items,
          ContextMenuButtonItem(
            label: step == 0 ? 'Next' : 'Done',
            onPressed: () {
              if (step == 0) {
                step = 1;
                state.showToolbar(
                  globalSelectionRect: const Rect.fromLTWH(10, 10, 60, 20),
                );
              } else {
                secondActionRan = true;
              }
            },
          ),
        ],
      );

      await harness.doubleTapAt(7);
      final next = shownItems().firstWhere((item) => item['title'] == 'Next');
      calls.clear();

      await _systemAction(tester, next['id']! as String);
      await tester.pump();
      expect(
        calls.where((c) => c.method == 'ContextMenu.showSystemContextMenu'),
        isEmpty,
        reason: 'must wait until iOS dismisses the previous menu',
      );

      await _systemHide(tester);
      await tester.pump();

      final done = shownItems().firstWhere((item) => item['title'] == 'Done');
      await _systemAction(tester, done['id']! as String);
      await tester.pump();

      expect(secondActionRan, isTrue);
    },
    variant: ios,
  );

  testWidgets(
    'disposing while an iOS system menu reposition is pending does not throw',
    (tester) async {
      final harness = await _pump(tester);
      await harness.doubleTapAt(7);

      harness.controller.setSelection(
        harness.terminal.buffer.createAnchorFromOffset(const CellOffset(0, 0)),
        harness.terminal.buffer.createAnchorFromOffset(const CellOffset(16, 0)),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      expect(tester.takeException(), isNull);
    },
    variant: ios,
  );

  testWidgets(
    'select all with scrollback clips the re-shown iOS system menu rect to the viewport',
    (tester) async {
      final harness = await _pump(tester);
      for (var i = 0; i < 60; i++) {
        harness.terminal.write('\r\nline $i alpha beta');
      }
      await tester.pump();

      await harness.longPressAt(30, 2);
      final selectAll = shownItems().firstWhere(
        (item) =>
            item['title'] ==
            const DefaultMaterialLocalizations().selectAllButtonLabel,
      );
      calls.clear();

      await _systemAction(tester, selectAll['id']! as String);
      await _systemHide(tester);
      await tester.pump();

      final show = calls.lastWhere(
        (call) => call.method == 'ContextMenu.showSystemContextMenu',
      );
      final targetRect = (show.arguments as Map)['targetRect'] as Map;
      expect((targetRect['y'] as num).toDouble(), greaterThanOrEqualTo(0));
    },
    variant: ios,
  );

  testWidgets(
    'a stale hideSystemContextMenu completion after reconnect does not prematurely re-show a newer hide',
    (tester) async {
      final hideCompleters = <Completer<void>>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            calls.add(call);
            if (call.method == 'Clipboard.hasStrings') {
              return <String, bool>{'value': true};
            }
            if (call.method == 'ContextMenu.hideSystemContextMenu') {
              final completer = Completer<void>();
              hideCompleters.add(completer);
              await completer.future;
              return null;
            }
            return null;
          });

      final harness = await _pump(tester);
      await harness.doubleTapAt(7);

      // Start Hide #1 (stays in flight).
      harness.controller.setSelection(
        harness.terminal.buffer.createAnchorFromOffset(const CellOffset(0, 0)),
        harness.terminal.buffer.createAnchorFromOffset(const CellOffset(16, 0)),
      );
      expect(hideCompleters, hasLength(1));

      // Reopen the input connection, show a fresh menu, and start Hide #2.
      harness.key.currentState!.closeKeyboard();
      harness.key.currentState!.requestKeyboard();
      await tester.pump();
      await harness.doubleTapAt(7);
      calls.clear();
      harness.controller.setSelection(
        harness.terminal.buffer.createAnchorFromOffset(const CellOffset(0, 0)),
        harness.terminal.buffer.createAnchorFromOffset(const CellOffset(10, 0)),
      );
      expect(hideCompleters, hasLength(2));

      // Stale Hide #1 completes first: must not schedule show while Hide #2 is still in flight.
      hideCompleters[0].complete();
      await tester.pump();
      await tester.pump();
      expect(
        calls.where((c) => c.method == 'ContextMenu.showSystemContextMenu'),
        isEmpty,
      );

      // Once Hide #2 completes, the new menu presents cleanly.
      hideCompleters[1].complete();
      await tester.pump();
      await tester.pump();
      expect(
        calls.where((c) => c.method == 'ContextMenu.showSystemContextMenu'),
        hasLength(1),
      );
    },
    variant: ios,
  );

  testWidgets('a refused copy is reported', (tester) async {
    Object? failed;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            throw PlatformException(code: 'busy');
          }
          if (call.method == 'Clipboard.hasStrings') {
            return <String, bool>{'value': true};
          }
          return null;
        });
    final harness = await _pump(tester, onCopyFailed: (e, _) => failed = e);

    await harness.doubleTapAt(7);
    harness.key.currentState!.copySelection();
    await tester.pump();

    expect(failed, isA<PlatformException>());
  });
}

Future<void> _platformMessage(WidgetTester tester, MethodCall call) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    SystemChannels.platform.name,
    SystemChannels.platform.codec.encodeMethodCall(call),
    (_) {},
  );
}

Future<void> _systemHide(WidgetTester tester) => _platformMessage(
  tester,
  const MethodCall('ContextMenu.onDismissSystemContextMenu', [1]),
);

Future<void> _systemAction(WidgetTester tester, String id) => _platformMessage(
  tester,
  MethodCall('ContextMenu.onPerformCustomAction', [1, id]),
);

Future<_Harness> _pump(
  WidgetTester tester, {
  CustomTextEditToolbarBuilder? toolbarBuilder,
  void Function(String text)? onPasteText,
  void Function(Object error, StackTrace stack)? onCopyFailed,
}) async {
  final terminal = Terminal(maxLines: 32);
  final output = <String>[];
  terminal.onOutput = output.add;
  final controller = TerminalController();
  final key = GlobalKey<TerminalViewState>();

  await tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(supportsShowingSystemContextMenu: true),
        child: Scaffold(
          body: TerminalView(
            terminal,
            controller: controller,
            key: key,
            autofocus: true,
            toolbarBuilder: toolbarBuilder,
            onPaste: onPasteText == null ? null : () {},
            onPasteText: onPasteText,
            onCopyFailed: onCopyFailed,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();

  terminal.write('alpha beta gamma');
  await tester.pump();

  return _Harness(tester, terminal, controller, output, key);
}

class _Harness {
  _Harness(this.tester, this.terminal, this.controller, this.output, this.key);

  final WidgetTester tester;
  final Terminal terminal;
  final TerminalController controller;
  final List<String> output;
  final GlobalKey<TerminalViewState> key;

  Offset offsetOf(int column, [int row = 0]) {
    final topLeft = tester.getTopLeft(find.byType(TerminalView));
    final render = tester.renderObject(find.byType(TerminalView));
    final cellWidth = render.paintBounds.width / terminal.viewWidth;
    final cellHeight = render.paintBounds.height / terminal.viewHeight;
    return topLeft +
        Offset((column + 0.5) * cellWidth, (row + 0.5) * cellHeight);
  }

  Future<void> longPressAt(int column, int row) async {
    final gesture = await tester.startGesture(offsetOf(column, row));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 1));
    await gesture.up();
    await tester.pump();
    await tester.pump(kDoubleTapTimeout);
  }

  Future<void> doubleTapAt(int column) async {
    for (var i = 0; i < 2; i++) {
      final gesture = await tester.startGesture(
        offsetOf(column),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.up();
      await tester.pump(
        i == 1
            ? kDoubleTapTimeout + const Duration(milliseconds: 1)
            : kDoubleTapMinTime,
      );
    }
  }
}
