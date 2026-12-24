import 'package:test/test.dart';
import 'package:xterm_plus/src/core/input/keytab/keytab.dart';
import 'package:xterm_plus/xterm_plus.dart';

void main() {
  group('defaultInputHandler', () {
    test('supports numpad enter', () {
      final output = <String>[];
      final terminal = Terminal(onOutput: output.add);
      terminal.keyInput(TerminalKey.numpadEnter);
      expect(output, ['\r']);
    });
  });

  group('KeytabInputHandler', () {
    test('can insert modifier code', () {
      final handler = KeytabInputHandler(
        Keytab.parse(r'key Home +AnyMod : "\E[1;*H"'),
      );

      final terminal = Terminal(inputHandler: handler);

      late String output;

      terminal.onOutput = (data) {
        output = data;
      };

      terminal.keyInput(TerminalKey.home, ctrl: true);

      expect(output, '\x1b[1;5H');

      terminal.keyInput(TerminalKey.home, shift: true);

      expect(output, '\x1b[1;2H');
    });

    test('uses VT52 mappings when ANSI mode is disabled', () {
      final outputs = <String>[];
      final terminal = Terminal(onOutput: outputs.add);

      terminal.keyInput(TerminalKey.arrowUp);
      expect(outputs.removeLast(), '\x1b[A');

      terminal.write('\x1b[?2l'); // DECANM reset -> enter VT52 mode.

      terminal.keyInput(TerminalKey.arrowUp);
      expect(outputs.removeLast(), '\x1bA');

      terminal.write('\x1b[?2h'); // DECANM set -> return to ANSI.

      terminal.keyInput(TerminalKey.arrowUp);
      expect(outputs.removeLast(), '\x1b[A');
    });
  });

  group('TerminalKeyboardEvent.simulatedScroll', () {
    test('defaults to false and is preserved/updated by copyWith', () {
      final terminal = Terminal();
      final event = TerminalKeyboardEvent(
        key: TerminalKey.arrowUp,
        shift: false,
        ctrl: false,
        alt: false,
        state: terminal,
        altBuffer: true,
        platform: TerminalTargetPlatform.linux,
      );

      expect(event.simulatedScroll, isFalse);
      expect(event.copyWith(ctrl: true).simulatedScroll, isFalse);

      final scroll = event.copyWith(simulatedScroll: true);
      expect(scroll.simulatedScroll, isTrue);
      expect(scroll.copyWith(ctrl: true).simulatedScroll, isTrue);
      expect(scroll.copyWith(simulatedScroll: false).simulatedScroll, isFalse);
      expect(scroll.toString(), contains('simulatedScroll: true'));
    });

    test('keyInput forwards simulatedScroll to inputHandler', () {
      final events = <TerminalKeyboardEvent>[];
      final outputs = <String>[];
      final terminal = Terminal(
        inputHandler: _RecordingInputHandler(events),
        onOutput: outputs.add,
      );

      terminal.keyInput(TerminalKey.arrowUp);
      terminal.keyInput(TerminalKey.arrowDown, simulatedScroll: true);

      expect(events, hasLength(2));
      expect(events[0].key, TerminalKey.arrowUp);
      expect(events[0].simulatedScroll, isFalse);
      expect(events[1].key, TerminalKey.arrowDown);
      expect(events[1].simulatedScroll, isTrue);
      expect(outputs, ['\x1b[A', '\x1b[B']);
    });
  });
}

class _RecordingInputHandler implements TerminalInputHandler {
  _RecordingInputHandler(this.events);

  final List<TerminalKeyboardEvent> events;

  @override
  String? call(TerminalKeyboardEvent event) {
    events.add(event);
    return defaultInputHandler.call(event);
  }
}
