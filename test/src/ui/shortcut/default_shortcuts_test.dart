import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xterm_plus/core.dart';
import 'package:xterm_plus/ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  test('windows shortcuts expose common clipboard aliases', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;

    final shortcuts = defaultTerminalShortcuts;

    bool hasActivator(bool Function(SingleActivator) predicate) {
      return shortcuts.keys.whereType<SingleActivator>().any(predicate);
    }

    expect(
      hasActivator(
        (activator) =>
            activator.trigger == LogicalKeyboardKey.keyV &&
            activator.control &&
            activator.shift,
      ),
      isTrue,
    );

    expect(
      hasActivator(
        (activator) =>
            activator.trigger == LogicalKeyboardKey.insert && activator.control,
      ),
      isTrue,
    );

    expect(
      hasActivator(
        (activator) =>
            activator.trigger == LogicalKeyboardKey.insert && activator.shift,
      ),
      isTrue,
    );

    expect(
      hasActivator(
        (activator) =>
            activator.trigger == LogicalKeyboardKey.delete && activator.shift,
      ),
      isTrue,
    );
  });

  testWidgets(
    'PasteTextIntent invokes TerminalView.onPaste and respects readOnly',
    (tester) async {
      final sent = <String>[];
      final terminal = Terminal(onOutput: sent.add);
      final controller = TerminalController();
      final key = GlobalKey<TerminalViewState>();
      var pasteCalls = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TerminalView(
              terminal,
              key: key,
              controller: controller,
              autofocus: true,
              onPaste: () => pasteCalls++,
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(pasteCalls, 1);

      // TerminalViewState.paste and sendTerminalKey work cleanly when writable.
      terminal.write('hello world');
      await tester.pump();
      key.currentState!.renderTerminal.selectAll();
      expect(controller.selection, isNotNull);

      key.currentState!.paste('pasted');
      expect(sent, ['pasted']);
      expect(controller.selection, isNull);

      expect(
        key.currentState!.sendTerminalKey(TerminalKey.keyV, ctrl: true),
        isTrue,
      );
      expect(sent, ['pasted', '\x16']);

      // readOnly blocks PasteTextIntent, paste, and sendTerminalKey.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TerminalView(
              terminal,
              key: key,
              controller: controller,
              autofocus: true,
              readOnly: true,
              onPaste: () => pasteCalls++,
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(pasteCalls, 1);

      key.currentState!.paste('ignored');
      expect(
        key.currentState!.sendTerminalKey(TerminalKey.keyV, ctrl: true),
        isFalse,
      );
      expect(sent, ['pasted', '\x16']);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
