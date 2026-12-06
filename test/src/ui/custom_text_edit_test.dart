import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm_plus/src/ui/custom_text_edit.dart';

void main() {
  _richContentAndClipboard();
  _pasteFailures();
  _imeReplacesPlaceholder();
  _imeEdits();
  _imeDeltas();
  _toolbarBuilderContract();

  testWidgets('IME delete command emits a single backspace', (tester) async {
    final focusNode = FocusNode();
    var deleteCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: CustomTextEdit(
            focusNode: focusNode,
            onInsert: (_) {},
            onDelete: () => deleteCount++,
            onComposing: (_) {},
            onAction: (_) {},
            onKeyEvent: (_, _) => KeyEventResult.ignored,
            child: const SizedBox.shrink(),
          ),
        ),
      ),
    );

    focusNode.requestFocus();
    await tester.pump();

    final state = tester.state<CustomTextEditState>(
      find.byType(CustomTextEdit),
    );

    state.performPrivateCommand('deleteSurroundingText', {'beforeLength': 128});
    await tester.pump();

    expect(deleteCount, 1);

    focusNode.dispose();
  });

  testWidgets('deleteDetection placeholder ignores follow-up IME updates', (
    tester,
  ) async {
    final focusNode = FocusNode();
    var deleteCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: CustomTextEdit(
            focusNode: focusNode,
            deleteDetection: true,
            onInsert: (_) {},
            onDelete: () => deleteCount++,
            onComposing: (_) {},
            onAction: (_) {},
            onKeyEvent: (_, _) => KeyEventResult.ignored,
            child: const SizedBox.shrink(),
          ),
        ),
      ),
    );

    focusNode.requestFocus();
    await tester.pump();

    final state = tester.state<CustomTextEditState>(
      find.byType(CustomTextEdit),
    );

    state.performPrivateCommand('deleteSurroundingText', {'beforeLength': 64});
    await tester.pump();

    // Simulate the IME reporting that one of the placeholder characters was removed.
    state.updateEditingValue(
      const TextEditingValue(
        text: ' ',
        selection: TextSelection.collapsed(offset: 1),
      ),
    );

    expect(deleteCount, 1);

    focusNode.dispose();
  });

  testWidgets('IME commit inserts text when composition length changes', (
    tester,
  ) async {
    final focusNode = FocusNode();
    final insertedText = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: CustomTextEdit(
            focusNode: focusNode,
            onInsert: insertedText.add,
            onDelete: () {},
            onComposing: (_) {},
            onAction: (_) {},
            onKeyEvent: (_, _) => KeyEventResult.ignored,
            child: const SizedBox.shrink(),
          ),
        ),
      ),
    );

    focusNode.requestFocus();
    await tester.pump();

    final state = tester.state<CustomTextEditState>(
      find.byType(CustomTextEdit),
    );

    state.updateEditingValue(
      const TextEditingValue(
        text: 'nihongo',
        selection: TextSelection.collapsed(offset: 7),
        composing: TextRange(start: 0, end: 7),
      ),
    );
    state.updateEditingValue(
      const TextEditingValue(
        text: '日本語',
        selection: TextSelection.collapsed(offset: 3),
      ),
    );

    state.updateEditingValue(
      const TextEditingValue(
        text: 'ka',
        selection: TextSelection.collapsed(offset: 2),
        composing: TextRange(start: 0, end: 2),
      ),
    );
    state.updateEditingValue(
      const TextEditingValue(
        text: 'かきく',
        selection: TextSelection.collapsed(offset: 3),
      ),
    );

    expect(insertedText, ['日本語', 'かきく']);

    focusNode.dispose();
  });
}

Future<CustomTextEditState> _pumpEdit(
  WidgetTester tester, {
  required void Function(String) onInsert,
  void Function()? onCopied,
  String Function()? getSelectedText,
  bool Function()? hasSelection,
  void Function()? onPaste,
}) async {
  final focusNode = FocusNode();
  addTearDown(focusNode.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Material(
        child: CustomTextEdit(
          focusNode: focusNode,
          onInsert: onInsert,
          onDelete: () {},
          onComposing: (_) {},
          onAction: (_) {},
          onKeyEvent: (_, _) => KeyEventResult.ignored,
          onCopied: onCopied,
          getSelectedText: getSelectedText,
          hasSelection: hasSelection,
          onPaste: onPaste,
          child: const SizedBox.shrink(),
        ),
      ),
    ),
  );
  focusNode.requestFocus();
  await tester.pump();
  return tester.state<CustomTextEditState>(find.byType(CustomTextEdit));
}

void _richContentAndClipboard() {
  testWidgets('inserted content that is not text is ignored', (tester) async {
    // A sticker or GIF from the keyboard is image bytes (SERVERBOX-146).
    final inserted = <String>[];
    final state = await _pumpEdit(tester, onInsert: inserted.add);

    state.insertContent(
      KeyboardInsertedContent(
        mimeType: 'image/png',
        uri: 'content://sticker',
        data: Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 0xff]),
      ),
    );
    state.insertContent(
      KeyboardInsertedContent(
        mimeType: 'text/plain',
        uri: 'content://text',
        data: Uint8List.fromList(utf8.encode('ls -la')),
      ),
    );

    expect(inserted, ['ls -la']);
  });

  testWidgets('a paste goes to onPaste and leaves the composing text', (
    tester,
  ) async {
    var pastes = 0;
    final state = await _pumpEdit(
      tester,
      onInsert: (_) {},
      onPaste: () => pastes++,
    );
    state.textEditingValue = const TextEditingValue(
      text: 'ab',
      selection: TextSelection.collapsed(offset: -1),
    );

    await state.pasteText(SelectionChangedCause.keyboard);

    expect(pastes, 1);
    expect(state.textEditingValue.text, 'ab');
  });

  testWidgets('a clipboard that refuses a copy is not reported', (
    tester,
  ) async {
    // SERVERBOX-1N7: Windows answers "Unable to open clipboard".
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.setData'
          ? throw PlatformException(code: 'Clipboard error')
          : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    var copied = false;
    final state = await _pumpEdit(
      tester,
      onInsert: (_) {},
      onCopied: () => copied = true,
      getSelectedText: () => 'secret',
      hasSelection: () => true,
    );

    final errors = <Object>[];
    await runZonedGuarded(() async {
      state.copySelection(SelectionChangedCause.keyboard);
      await tester.pump();
    }, (e, _) => errors.add(e));

    expect(errors, isEmpty);
    expect(copied, isFalse);
  });
}

void _pasteFailures() {
  testWidgets('a clipboard that refuses a read is not an error', (
    tester,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.getData'
          ? throw PlatformException(code: 'Clipboard error')
          : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final state = await _pumpEdit(tester, onInsert: (_) {});

    final errors = <Object>[];
    await runZonedGuarded(
      () => state.pasteText(SelectionChangedCause.keyboard),
      (e, _) => errors.add(e),
    );

    expect(errors, isEmpty);
  });

  testWidgets('a clipboard answer after the edit is gone sets nothing', (
    tester,
  ) async {
    final answer = Completer<Object?>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) =>
          call.method == 'Clipboard.getData' ? answer.future : Future.value(),
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final state = await _pumpEdit(tester, onInsert: (_) {});

    final paste = state.pasteText(SelectionChangedCause.keyboard);
    await tester.pumpWidget(const SizedBox.shrink());
    answer.complete(<String, dynamic>{'text': 'late'});
    await paste;

    expect(tester.takeException(), isNull);
    // Without the guard this waits on a setState that never comes back.
  }, timeout: const Timeout(Duration(seconds: 10)));
}

void _imeReplacesPlaceholder() {
  testWidgets('an IME replacing the placeholder inserts all it wrote', (
    tester,
  ) async {
    // With delete detection the buffer is two placeholder spaces, reset after
    // every commit. An IME that writes over them rather than after them must
    // not lose what stood where they were.
    final inserted = <String>[];
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: CustomTextEdit(
            focusNode: focusNode,
            deleteDetection: true,
            onInsert: inserted.add,
            onDelete: () {},
            onComposing: (_) {},
            onAction: (_) {},
            onKeyEvent: (_, _) => KeyEventResult.ignored,
            child: const SizedBox.shrink(),
          ),
        ),
      ),
    );
    focusNode.requestFocus();
    await tester.pump();
    final state = tester.state<CustomTextEditState>(
      find.byType(CustomTextEdit),
    );

    state.updateEditingValue(
      const TextEditingValue(
        text: 'hello',
        selection: TextSelection.collapsed(offset: 5),
      ),
    );
    state.updateEditingValue(
      const TextEditingValue(
        text: '  ls',
        selection: TextSelection.collapsed(offset: 4),
      ),
    );

    expect(inserted, ['hello', 'ls']);
  });
}

Future<CustomTextEditState> _pumpDetecting(
  WidgetTester tester, {
  required List<String> inserted,
  required void Function() onDelete,
  bool deleteDetection = true,
}) async {
  final focusNode = FocusNode();
  addTearDown(focusNode.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Material(
        child: CustomTextEdit(
          focusNode: focusNode,
          deleteDetection: deleteDetection,
          onInsert: inserted.add,
          onDelete: onDelete,
          onComposing: (_) {},
          onAction: (_) {},
          onKeyEvent: (_, _) => KeyEventResult.ignored,
          child: const SizedBox.shrink(),
        ),
      ),
    ),
  );
  focusNode.requestFocus();
  await tester.pump();
  return tester.state<CustomTextEditState>(find.byType(CustomTextEdit));
}

void _imeEdits() {
  testWidgets('a shorter commit over the placeholder is still input', (
    tester,
  ) async {
    final inserted = <String>[];
    var deletes = 0;
    final state = await _pumpDetecting(
      tester,
      inserted: inserted,
      onDelete: () => deletes++,
    );

    state.updateEditingValue(
      const TextEditingValue(
        text: 'a',
        selection: TextSelection.collapsed(offset: 1),
      ),
    );
    expect(inserted, ['a']);
    expect(deletes, 0);

    // One placeholder space gone and nothing written: a backspace.
    state.updateEditingValue(
      const TextEditingValue(
        text: ' ',
        selection: TextSelection.collapsed(offset: 1),
      ),
    );
    expect(deletes, 1);
    expect(inserted, ['a']);
  });

  testWidgets('a composition committed as different text inserts the commit', (
    tester,
  ) async {
    // Pinyin composed, then committed as the characters it spelled: nothing
    // of the composition reached the terminal, so the commit is all of it.
    final inserted = <String>[];
    final state = await _pumpDetecting(
      tester,
      inserted: inserted,
      onDelete: () {},
      deleteDetection: false,
    );

    state.updateEditingValue(
      const TextEditingValue(
        text: 'nihao',
        selection: TextSelection.collapsed(offset: 5),
        composing: TextRange(start: 0, end: 5),
      ),
    );
    state.updateEditingValue(
      const TextEditingValue(
        text: '你好',
        selection: TextSelection.collapsed(offset: 2),
      ),
    );

    expect(inserted, ['你好']);
  });

  testWidgets('a copy that lands after the edit is gone is not reported', (
    tester,
  ) async {
    final written = Completer<Object?>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) =>
          call.method == 'Clipboard.setData' ? written.future : Future.value(),
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    var copied = false;
    final state = await _pumpEdit(
      tester,
      onInsert: (_) {},
      onCopied: () => copied = true,
      getSelectedText: () => 'secret',
      hasSelection: () => true,
    );

    state.copySelection(SelectionChangedCause.keyboard);
    await tester.pumpWidget(const SizedBox.shrink());
    written.complete(null);
    await tester.pump();

    expect(copied, isFalse);
  });

  testWidgets('a private-command selection outside the text is ignored', (
    tester,
  ) async {
    final inserted = <String>[];
    final state = await _pumpDetecting(
      tester,
      inserted: inserted,
      onDelete: () {},
    );
    final before = state.textEditingValue.selection;

    state.performPrivateCommand('setSelection', {
      'selectionBase': 999,
      'selectionExtent': 1000,
    });

    expect(state.textEditingValue.selection, before);
    expect(inserted, isEmpty);
  });
}

void _toolbarBuilderContract() {
  Future<CustomTextEditState> pump(
    WidgetTester tester,
    CustomTextEditToolbarBuilder builder,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.hasStrings'
          ? <String, bool>{'value': true}
          : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: CustomTextEdit(
            focusNode: focusNode,
            onInsert: (_) {},
            onDelete: () {},
            onComposing: (_) {},
            onAction: (_) {},
            onKeyEvent: (_, _) => KeyEventResult.ignored,
            hasSelection: () => true,
            getSelectedText: () => 'x',
            toolbarBuilder: builder,
            child: const SizedBox.shrink(),
          ),
        ),
      ),
    );
    final state = tester.state<CustomTextEditState>(
      find.byType(CustomTextEdit),
    );
    // Once to learn the clipboard state, then for real.
    state.showToolbar(
      globalSelectionRect: const Rect.fromLTWH(100, 200, 10, 10),
    );
    await tester.pumpAndSettle();
    state.hideToolbar();
    state.showToolbar(
      globalSelectionRect: const Rect.fromLTWH(100, 200, 10, 10),
    );
    await tester.pump();
    return state;
  }

  testWidgets('a toolbar builder returning nothing shows no toolbar', (
    tester,
  ) async {
    // Its result is the complete list: empty is not "the defaults, please".
    final state = await pump(tester, (_, _, _) => const []);
    expect(state.isToolbarShown, isFalse);
    state.hideToolbar();
  });

  testWidgets('a toolbar builder returning the defaults shows them', (
    tester,
  ) async {
    final state = await pump(tester, (_, _, defaults) => defaults);
    expect(state.isToolbarShown, isTrue);
    state.hideToolbar();
    await tester.pump();
  });
}

/// An edit fed deltas the way a platform with the delta model sends them.
class _Deltas {
  final inserted = <String>[];
  final composing = <String?>[];
  var deletes = 0;
  late CustomTextEditState state;

  void send(TextEditingDelta delta) =>
      state.updateEditingValueWithDeltas([delta]);

  /// The line ends, which empties the buffer back to the placeholder.
  void enter() => state.performAction(TextInputAction.newline);
}

Future<_Deltas> _pumpDeltas(
  WidgetTester tester, {
  required bool deleteDetection,
  KeyEventResult keyResult = KeyEventResult.ignored,
}) async {
  final edit = _Deltas();
  final focusNode = FocusNode();
  addTearDown(focusNode.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Material(
        child: CustomTextEdit(
          focusNode: focusNode,
          deleteDetection: deleteDetection,
          onInsert: edit.inserted.add,
          onDelete: () => edit.deletes++,
          onComposing: edit.composing.add,
          onAction: (_) {},
          onKeyEvent: (_, _) => keyResult,
          child: const SizedBox.shrink(),
        ),
      ),
    ),
  );
  focusNode.requestFocus();
  await tester.pump();
  edit.state = tester.state<CustomTextEditState>(find.byType(CustomTextEdit));
  return edit;
}

TextEditingDelta _typed(String oldText, String key) =>
    TextEditingDeltaInsertion(
      oldText: oldText,
      textInserted: key,
      insertionOffset: oldText.length,
      selection: TextSelection.collapsed(offset: oldText.length + key.length),
      composing: TextRange.empty,
    );

TextEditingDelta _rewritten(String oldText, int from, String text) =>
    TextEditingDeltaReplacement(
      oldText: oldText,
      replacementText: text,
      replacedRange: TextRange(start: from, end: oldText.length),
      selection: TextSelection.collapsed(offset: from + text.length),
      composing: TextRange.empty,
    );

/// What the platform was last told to have.
List<Object?> _setStates(WidgetTester tester, int from) => [
  for (final call in tester.testTextInput.log.skip(from))
    if (call.method == 'TextInput.setEditingState')
      (call.arguments as Map)['text'],
];

void _imeDeltas() {
  // The platform reports keys typed before it applied a reset, on the text it
  // still had.
  testWidgets('a key typed before a reset is applied is sent once', (
    tester,
  ) async {
    final edit = await _pumpDeltas(tester, deleteDetection: true);

    edit.send(_typed('  ', 'h'));
    edit.send(_typed('  h', 'o'));
    edit.enter();
    edit.send(_typed('  ho', 'x'));
    // The reset applied.
    edit.send(_typed('  ', 'y'));

    expect(edit.inserted, ['h', 'o', 'x', 'y']);
    expect(edit.deletes, 0);
  });

  testWidgets('a backspace on the text before a reset deletes once', (
    tester,
  ) async {
    final edit = await _pumpDeltas(tester, deleteDetection: true);

    edit.send(_typed('  ', 'h'));
    edit.send(_typed('  h', 'i'));
    edit.enter();
    edit.send(
      const TextEditingDeltaDeletion(
        oldText: '  hi',
        deletedRange: TextRange(start: 3, end: 4),
        selection: TextSelection.collapsed(offset: 3),
        composing: TextRange.empty,
      ),
    );
    edit.send(_typed('  h', 'o'));

    expect(edit.inserted, ['h', 'i', 'o']);
    expect(edit.deletes, 1);
  });

  testWidgets('a composition started before a reset commits once', (
    tester,
  ) async {
    final edit = await _pumpDeltas(tester, deleteDetection: false);

    edit.send(_typed('', 'a'));
    edit.enter();
    edit.send(
      const TextEditingDeltaInsertion(
        oldText: 'a',
        textInserted: 'k',
        insertionOffset: 1,
        selection: TextSelection.collapsed(offset: 2),
        composing: TextRange(start: 1, end: 2),
      ),
    );
    expect(edit.composing.last, 'k');
    edit.send(
      const TextEditingDeltaReplacement(
        oldText: 'ak',
        replacementText: 'か',
        replacedRange: TextRange(start: 1, end: 2),
        selection: TextSelection.collapsed(offset: 2),
        composing: TextRange.empty,
      ),
    );

    expect(edit.inserted, ['a', 'か']);
    expect(edit.composing.last, isNull);
  });

  // A reset in the middle of a composition dropped it unsent; committed on
  // the platform's old text, none of that text had reached the terminal.
  testWidgets('a composition the reset dropped is not taken as sent', (
    tester,
  ) async {
    final edit = await _pumpDeltas(tester, deleteDetection: false);

    edit.send(
      const TextEditingDeltaInsertion(
        oldText: '',
        textInserted: 'n',
        insertionOffset: 0,
        selection: TextSelection.collapsed(offset: 1),
        composing: TextRange(start: 0, end: 1),
      ),
    );
    edit.enter();
    edit.send(
      const TextEditingDeltaReplacement(
        oldText: 'n',
        replacementText: '日',
        replacedRange: TextRange(start: 0, end: 1),
        selection: TextSelection.collapsed(offset: 1),
        composing: TextRange.empty,
      ),
    );

    expect(edit.inserted, ['日']);
    expect(edit.deletes, 0);
  });

  testWidgets('an IME delete command in a composition deletes nothing sent', (
    tester,
  ) async {
    final edit = await _pumpDeltas(tester, deleteDetection: true);

    edit.send(_typed('  ', 'foo '));
    edit.send(
      const TextEditingDeltaInsertion(
        oldText: '  foo ',
        textInserted: 'baz',
        insertionOffset: 6,
        selection: TextSelection.collapsed(offset: 9),
        composing: TextRange(start: 6, end: 9),
      ),
    );
    edit.state.performPrivateCommand('deleteSurroundingText', {
      'beforeLength': 1,
    });

    expect(edit.deletes, 0);
    expect(edit.composing.last, 'baz');
  });

  testWidgets('a delete on the text before a reset resets it again', (
    tester,
  ) async {
    final edit = await _pumpDeltas(tester, deleteDetection: true);

    edit.send(_typed('  ', 'h'));
    edit.send(_typed('  h', 'i'));
    edit.enter();
    final before = tester.testTextInput.log.length;
    edit.send(
      const TextEditingDeltaDeletion(
        oldText: '  hi',
        deletedRange: TextRange(start: 3, end: 4),
        selection: TextSelection.collapsed(offset: 3),
        composing: TextRange.empty,
      ),
    );

    expect(edit.deletes, 1);
    expect(_setStates(tester, before), ['  ']);
  });

  testWidgets(
    'an emoji deleted from the text before a reset is one backspace',
    (tester) async {
      final edit = await _pumpDeltas(tester, deleteDetection: true);

      edit.send(_typed('  ', '😀'));
      edit.enter();
      edit.send(
        const TextEditingDeltaDeletion(
          oldText: '  😀',
          deletedRange: TextRange(start: 2, end: 4),
          selection: TextSelection.collapsed(offset: 2),
          composing: TextRange.empty,
        ),
      );

      expect(edit.inserted, ['😀']);
      expect(edit.deletes, 1);
    },
  );

  testWidgets('an IME writing over the placeholder before a reset deletes '
      'only what was sent', (tester) async {
    final edit = await _pumpDeltas(tester, deleteDetection: true);

    edit.send(_typed('  ', 'a'));
    edit.enter();
    edit.send(
      const TextEditingDeltaReplacement(
        oldText: '  a',
        replacementText: 'b',
        replacedRange: TextRange(start: 0, end: 3),
        selection: TextSelection.collapsed(offset: 1),
        composing: TextRange.empty,
      ),
    );

    expect(edit.inserted, ['a', 'b']);
    expect(edit.deletes, 1);
  });

  testWidgets('a composition through deltas sends only its commit', (
    tester,
  ) async {
    final edit = await _pumpDeltas(tester, deleteDetection: false);

    edit.send(
      const TextEditingDeltaInsertion(
        oldText: '',
        textInserted: 'n',
        insertionOffset: 0,
        selection: TextSelection.collapsed(offset: 1),
        composing: TextRange(start: 0, end: 1),
      ),
    );
    edit.send(
      const TextEditingDeltaInsertion(
        oldText: 'n',
        textInserted: 'i',
        insertionOffset: 1,
        selection: TextSelection.collapsed(offset: 2),
        composing: TextRange(start: 0, end: 2),
      ),
    );
    edit.send(
      const TextEditingDeltaReplacement(
        oldText: 'ni',
        replacementText: '日',
        replacedRange: TextRange(start: 0, end: 2),
        selection: TextSelection.collapsed(offset: 1),
        composing: TextRange.empty,
      ),
    );

    expect(edit.inserted, ['日']);
    expect(edit.composing, ['n', 'ni', null]);
  });

  _imeRewrites();
}

/// An IME that rewrites what it already committed — dictation correcting
/// itself as it hears more (#2013) — is sent as the difference.
void _imeRewrites() {
  testWidgets('a commit leaves the platform its text to rewrite', (
    tester,
  ) async {
    // Told to empty its buffer after every commit, an IME that applied that
    // first could only take back the placeholder, and its rewrite was typed
    // after what it replaced.
    final edit = await _pumpDeltas(tester, deleteDetection: true);
    final before = tester.testTextInput.log.length;

    edit.send(_typed('  ', '我是真的'));
    edit.send(_rewritten('  我是真的', 2, '我是真的牛逼'));

    expect(_setStates(tester, before), isEmpty);
    expect(edit.inserted, ['我是真的', '牛逼']);
  });

  testWidgets('dictation extending what it committed sends only the rest', (
    tester,
  ) async {
    final edit = await _pumpDeltas(tester, deleteDetection: true);

    edit.send(_typed('  ', '我是真的'));
    edit.send(_rewritten('  我是真的', 2, '我是真的牛逼'));

    expect(edit.inserted, ['我是真的', '牛逼']);
    expect(edit.deletes, 0);
  });

  testWidgets('dictation correcting what it committed deletes what changed', (
    tester,
  ) async {
    final edit = await _pumpDeltas(tester, deleteDetection: true);

    edit.send(_typed('  ', '哈哈。你'));
    edit.send(_rewritten('  哈哈。你', 2, '哈哈，你说'));

    expect(edit.inserted, ['哈哈。你', '，你说']);
    expect(edit.deletes, 2);
  });

  testWidgets('a commit taken back and made again replaces it', (tester) async {
    final edit = await _pumpDeltas(tester, deleteDetection: true);

    edit.send(_typed('  ', 'hello'));
    edit.send(
      const TextEditingDeltaDeletion(
        oldText: '  hello',
        deletedRange: TextRange(start: 2, end: 7),
        selection: TextSelection.collapsed(offset: 2),
        composing: TextRange.empty,
      ),
    );
    edit.send(_typed('  ', 'help'));

    expect(edit.inserted, ['hello', 'help']);
    expect(edit.deletes, 5);
  });

  testWidgets('committed text composed again is taken back until committed', (
    tester,
  ) async {
    final edit = await _pumpDeltas(tester, deleteDetection: true);

    edit.send(_typed('  ', 'abc'));
    edit.send(
      const TextEditingDeltaNonTextUpdate(
        oldText: '  abc',
        selection: TextSelection.collapsed(offset: 5),
        composing: TextRange(start: 2, end: 5),
      ),
    );
    expect(edit.deletes, 3);
    expect(edit.composing.last, 'abc');
    edit.send(_rewritten('  abc', 2, 'abd'));

    expect(edit.inserted, ['abc', 'abd']);
    expect(edit.composing.last, isNull);
  });

  testWidgets('the end of a line empties the buffer', (tester) async {
    final edit = await _pumpDeltas(tester, deleteDetection: true);

    edit.send(_typed('  ', 'ls'));
    final before = tester.testTextInput.log.length;
    edit.enter();
    expect(_setStates(tester, before), ['  ']);
    edit.send(_typed('  ', 'pwd'));

    expect(edit.inserted, ['ls', 'pwd']);
    expect(edit.deletes, 0);
  });

  testWidgets('a line changed around the buffer empties it', (tester) async {
    final edit = await _pumpDeltas(tester, deleteDetection: true);

    edit.send(_typed('  ', 'git'));
    final before = tester.testTextInput.log.length;
    edit.state.lineChanged();
    expect(_setStates(tester, before), ['  ']);
    // The IME corrects the word on the text it had, of a line that is gone:
    // nothing of it reaches this one, and the platform is reminded.
    final rewrite = tester.testTextInput.log.length;
    edit.send(_rewritten('  git', 2, 'got'));
    expect(_setStates(tester, rewrite), ['  ']);
    expect(edit.deletes, 0);
    expect(edit.inserted, ['git']);
  });

  testWidgets('what is typed after a line changed is all sent', (tester) async {
    // Not measured against what the buffer held before: `g` after `git`.
    final edit = await _pumpDeltas(tester, deleteDetection: true);

    edit.send(_typed('  ', 'git'));
    edit.state.lineChanged();
    edit.send(_typed('  ', 'g'));
    edit.send(_typed('  g', 'i'));

    expect(edit.inserted, ['git', 'g', 'i']);
    expect(edit.deletes, 0);
  });

  testWidgets('a backspace after a line changed is a backspace', (
    tester,
  ) async {
    final edit = await _pumpDeltas(tester, deleteDetection: true);

    edit.send(_typed('  ', 'ls'));
    edit.state.lineChanged();
    edit.send(
      const TextEditingDeltaDeletion(
        oldText: '  ',
        deletedRange: TextRange(start: 1, end: 2),
        selection: TextSelection.collapsed(offset: 1),
        composing: TextRange.empty,
      ),
    );

    expect(edit.deletes, 1);
  });

  testWidgets(
    'an IME delete command after a line changed writes nothing back',
    (tester) async {
      final edit = await _pumpDeltas(tester, deleteDetection: true);

      edit.send(_typed('  ', 'abc'));
      edit.state.lineChanged();
      final before = tester.testTextInput.log.length;
      edit.state.performPrivateCommand('deleteSurroundingText', {
        'beforeLength': 1,
      });

      expect(edit.deletes, 1);
      expect(_setStates(tester, before), ['  ']);
    },
  );

  testWidgets('a line changed under a composition: its commit only adds', (
    tester,
  ) async {
    final edit = await _pumpDeltas(tester, deleteDetection: true);

    edit.send(_typed('  ', 'ab'));
    edit.send(
      const TextEditingDeltaInsertion(
        oldText: '  ab',
        textInserted: 'ni',
        insertionOffset: 4,
        selection: TextSelection.collapsed(offset: 6),
        composing: TextRange(start: 4, end: 6),
      ),
    );
    edit.state.lineChanged();
    final before = tester.testTextInput.log.length;
    edit.send(
      const TextEditingDeltaReplacement(
        oldText: '  abni',
        replacementText: '你',
        replacedRange: TextRange(start: 4, end: 6),
        selection: TextSelection.collapsed(offset: 5),
        composing: TextRange.empty,
      ),
    );

    expect(edit.inserted, ['ab', '你']);
    expect(edit.deletes, 0);
    expect(_setStates(tester, before), ['  ']);
  });

  TextEditingDelta composedAgain(String oldText, int from) =>
      TextEditingDeltaNonTextUpdate(
        oldText: oldText,
        selection: TextSelection.collapsed(offset: oldText.length),
        composing: TextRange(start: from, end: oldText.length),
      );

  testWidgets(
    'a line changed under sent text composed again puts it back first',
    (tester) async {
      final edit = await _pumpDeltas(tester, deleteDetection: true);

      edit.send(_typed('  ', 'ls -l'));
      edit.send(composedAgain('  ls -l', 5));
      expect(edit.deletes, 2);
      edit.state.lineChanged();
      expect(edit.inserted, ['ls -l', '-l']);
      expect(edit.composing.last, isNull);
      // The composition's commit, on the text of a line that is gone.
      edit.send(_rewritten('  ls -l', 5, '-lx'));

      expect(edit.inserted, ['ls -l', '-l']);
      expect(edit.deletes, 2);
    },
  );

  testWidgets(
    'a composition over sent text that ends uncommitted puts it back',
    (tester) async {
      final edit = await _pumpDeltas(tester, deleteDetection: true);

      edit.send(_typed('  ', 'say hello'));
      edit.send(composedAgain('  say hello', 6));
      expect(edit.deletes, 5);
      // The keyboard put away before the word was committed.
      edit.state.connectionClosed();

      expect(edit.inserted, ['say hello', 'hello']);
    },
  );

  testWidgets('the end of a line puts back what a composition took', (
    tester,
  ) async {
    final edit = await _pumpDeltas(tester, deleteDetection: true);

    edit.send(_typed('  ', 'say hello'));
    edit.send(composedAgain('  say hello', 6));
    edit.enter();

    expect(edit.inserted, ['say hello', 'hello']);
    expect(edit.deletes, 5);
  });

  testWidgets('a terminal made read-only is sent nothing back', (tester) async {
    final inserted = <String>[];
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);
    Widget edit({required bool readOnly}) => MaterialApp(
      home: Material(
        child: CustomTextEdit(
          focusNode: focusNode,
          deleteDetection: true,
          readOnly: readOnly,
          onInsert: inserted.add,
          onDelete: () {},
          onComposing: (_) {},
          onAction: (_) {},
          onKeyEvent: (_, _) => KeyEventResult.ignored,
          child: const SizedBox.shrink(),
        ),
      ),
    );
    await tester.pumpWidget(edit(readOnly: false));
    focusNode.requestFocus();
    await tester.pump();
    final state = tester.state<CustomTextEditState>(
      find.byType(CustomTextEdit),
    );
    state.updateEditingValueWithDeltas([_typed('  ', 'say hello')]);
    state.updateEditingValueWithDeltas([composedAgain('  say hello', 6)]);

    await tester.pumpWidget(edit(readOnly: true));

    expect(inserted, ['say hello']);
  });

  testWidgets('keys typed on the text of a gone line still reach this one', (
    tester,
  ) async {
    // Typed before the platform applied the reset: what is added at the end
    // and a single backspace are keys; a rewrite is of the gone line.
    final edit = await _pumpDeltas(tester, deleteDetection: true);

    edit.send(_typed('  ', 'cd fo'));
    edit.state.lineChanged();
    edit.send(_typed('  cd fo', 'o'));
    edit.send(
      const TextEditingDeltaDeletion(
        oldText: '  cd foo',
        deletedRange: TextRange(start: 7, end: 8),
        selection: TextSelection.collapsed(offset: 7),
        composing: TextRange.empty,
      ),
    );
    edit.send(_rewritten('  cd fo', 2, 'CD FO'));

    expect(edit.inserted, ['cd fo', 'o']);
    expect(edit.deletes, 1);
  });

  testWidgets(
    'a line changed right after the end of one keeps the old text off it',
    (tester) async {
      final edit = await _pumpDeltas(tester, deleteDetection: true);

      edit.send(_typed('  ', 'ls'));
      edit.enter();
      // A key row key before the platform applied the reset.
      edit.state.lineChanged();
      edit.send(_rewritten('  ls', 2, 'LS'));
      // And the end of another line before it did.
      edit.enter();
      edit.send(_rewritten('  LS', 2, 'Ls'));
      edit.send(_typed('  ', 'x'));

      expect(edit.inserted, ['ls', 'x']);
      expect(edit.deletes, 0);
    },
  );

  testWidgets(
    'a composition that grows over the line it changed adds only past it',
    (tester) async {
      final edit = await _pumpDeltas(tester, deleteDetection: true);

      edit.send(_typed('  ', 'foo'));
      edit.send(
        const TextEditingDeltaInsertion(
          oldText: '  foo',
          textInserted: 'bar',
          insertionOffset: 5,
          selection: TextSelection.collapsed(offset: 8),
          composing: TextRange(start: 5, end: 8),
        ),
      );
      edit.state.lineChanged();
      edit.send(composedAgain('  foobar', 2));
      edit.send(_rewritten('  foobar', 2, 'foobar'));

      expect(edit.inserted, ['foo', 'bar']);
      expect(edit.deletes, 0);
    },
  );

  testWidgets('a composition ended by the end of the line leaves no preview', (
    tester,
  ) async {
    final edit = await _pumpDeltas(tester, deleteDetection: true);

    edit.send(
      const TextEditingDeltaInsertion(
        oldText: '  ',
        textInserted: 'ni',
        insertionOffset: 2,
        selection: TextSelection.collapsed(offset: 4),
        composing: TextRange(start: 2, end: 4),
      ),
    );
    expect(edit.composing.last, 'ni');
    edit.enter();

    expect(edit.composing.last, isNull);
    expect(edit.inserted, isEmpty);
  });

  testWidgets('content the keyboard inserts empties the buffer', (
    tester,
  ) async {
    final edit = await _pumpDeltas(tester, deleteDetection: true);

    edit.send(_typed('  ', 'ab'));
    final before = tester.testTextInput.log.length;
    edit.state.insertContent(
      KeyboardInsertedContent(
        mimeType: 'text/plain',
        uri: 'content://x',
        data: Uint8List.fromList(utf8.encode('XY')),
      ),
    );

    expect(edit.inserted, ['ab', 'XY']);
    expect(_setStates(tester, before), ['  ']);
  });

  testWidgets('an IME delete command and its own update delete once', (
    tester,
  ) async {
    final edit = await _pumpDeltas(tester, deleteDetection: true);

    edit.send(_typed('  ', 'ls'));
    edit.state.performPrivateCommand('deleteSurroundingText', {
      'beforeLength': 1,
    });
    edit.send(
      const TextEditingDeltaDeletion(
        oldText: '  ls',
        deletedRange: TextRange(start: 3, end: 4),
        selection: TextSelection.collapsed(offset: 3),
        composing: TextRange.empty,
      ),
    );
    edit.send(_typed('  l', 'a'));

    expect(edit.deletes, 1);
    expect(edit.inserted, ['ls', 'a']);
  });
}
