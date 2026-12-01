import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xterm/xterm.dart';

void main() {
  _mouse();
  testWidgets('a key sent around the keyboard empties its buffer', (
    tester,
  ) async {
    // The host's key row calls the terminal directly: an IME rewriting what
    // it typed before must not reach the line the key changed.
    final outputs = <String>[];
    final terminal = Terminal(onOutput: outputs.add);
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TerminalView(terminal, focusNode: focus, deleteDetection: true),
        ),
      ),
    );
    focus.requestFocus();
    await tester.pump();

    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '  git',
        selection: TextSelection.collapsed(offset: 5),
      ),
    );
    await tester.pump();
    expect(outputs.join(), 'git');

    final before = tester.testTextInput.log.length;
    terminal.keyInput(TerminalKey.arrowUp);
    final states = [
      for (final call in tester.testTextInput.log.skip(before))
        if (call.method == 'TextInput.setEditingState')
          (call.arguments as Map)['text'],
    ];
    expect(states, ['  ']);

    // What the keyboard sends itself after that leaves the buffer as it is.
    outputs.clear();
    final after = tester.testTextInput.log.length;
    for (final text in ['  ls', '  lsx']) {
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        ),
      );
      await tester.pump();
    }
    expect(outputs.join(), 'lsx');
    expect(
      tester.testTextInput.log
          .skip(after)
          .where((c) => c.method == 'TextInput.setEditingState'),
      isEmpty,
    );
  });

  testWidgets('an insert a key handler sends as something else empties it', (
    tester,
  ) async {
    // The host's Ctrl on its key row turns the keyboard's `w` into ^W, which
    // takes a word off the line the buffer still holds.
    final outputs = <String>[];
    final terminal = Terminal(onOutput: outputs.add)..inputHandler = _CtrlW();
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TerminalView(terminal, focusNode: focus, deleteDetection: true),
        ),
      ),
    );
    focus.requestFocus();
    await tester.pump();

    void type(String text) => tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      ),
    );
    type('  foo');
    await tester.pump();
    final before = tester.testTextInput.log.length;
    type('  foow');
    await tester.pump();

    expect(outputs.join(), 'foo\x17');
    final states = [
      for (final call in tester.testTextInput.log.skip(before))
        if (call.method == 'TextInput.setEditingState')
          (call.arguments as Map)['text'],
    ];
    expect(states, contains('  '));
  });
}

void _mouse() {
  testWidgets('a mouse report to the program empties the buffer', (
    tester,
  ) async {
    final terminal = Terminal()..write('\x1b[?1000h\x1b[?1006h');
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TerminalView(terminal, focusNode: focus, deleteDetection: true),
        ),
      ),
    );
    focus.requestFocus();
    await tester.pump();
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '  hello',
        selection: TextSelection.collapsed(offset: 7),
      ),
    );
    await tester.pump();
    final before = tester.testTextInput.log.length;
    terminal.mouseInput(
      TerminalMouseButton.left,
      TerminalMouseButtonState.down,
      const CellOffset(1, 1),
    );
    final states = [
      for (final call in tester.testTextInput.log.skip(before))
        if (call.method == 'TextInput.setEditingState')
          (call.arguments as Map)['text'],
    ];
    expect(states, ['  ']);
  });
}

class _CtrlW implements TerminalInputHandler {
  @override
  String? call(TerminalKeyboardEvent event) =>
      event.key == TerminalKey.keyW ? '\x17' : defaultInputHandler(event);
}
