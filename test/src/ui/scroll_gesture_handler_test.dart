import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm_plus/core.dart';
import 'package:xterm_plus/src/ui/scroll_handler.dart';

void main() {
  _multiTouch();
  group('TerminalScrollGestureHandler', () {
    testWidgets('reports SGR wheel up with button 64', (tester) async {
      final outputs = <String>[];
      final terminal = Terminal(onOutput: outputs.add);
      terminal.resize(20, 10);
      terminal.write('\x1b[?1049h');
      terminal.write('\x1b[?1002h');
      terminal.write('\x1b[?1006h');

      await tester.pumpWidget(_ScrollHarness(terminal: terminal));

      await tester.sendEventToBinding(
        const PointerScrollEvent(
          position: Offset(50, 50),
          scrollDelta: Offset(0, -20),
        ),
      );

      expect(outputs, contains('\x1b[<64;6;6M'));
    });

    testWidgets('click-only mouse mode falls back to simulated scroll', (
      tester,
    ) async {
      final outputs = <String>[];
      final terminal = Terminal(onOutput: outputs.add);
      terminal.resize(20, 10);
      terminal.write('\x1b[?1049h');
      terminal.write('\x1b[?9h');

      await tester.pumpWidget(_ScrollHarness(terminal: terminal));

      await tester.sendEventToBinding(
        const PointerScrollEvent(
          position: Offset(50, 50),
          scrollDelta: Offset(0, -20),
        ),
      );

      expect(outputs, contains('\x1b[A'));
    });

    testWidgets('touch drag up reports wheel down for natural scrolling', (
      tester,
    ) async {
      final outputs = <String>[];
      final terminal = Terminal(onOutput: outputs.add);
      terminal.resize(20, 10);
      terminal.write('\x1b[?1049h');
      terminal.write('\x1b[?1002h');
      terminal.write('\x1b[?1006h');

      await tester.pumpWidget(_ScrollHarness(terminal: terminal));

      final gesture = await tester.startGesture(
        const Offset(50, 50),
        kind: PointerDeviceKind.touch,
      );
      await gesture.moveTo(const Offset(50, 10));
      await gesture.up();

      expect(outputs, contains('\x1b[<65;6;2M'));
    });

    testWidgets(
      'touch drag falls back to simulated scroll without mouse mode',
      (tester) async {
        final outputs = <String>[];
        final terminal = Terminal(onOutput: outputs.add);
        terminal.resize(20, 10);
        terminal.write('\x1b[?1049h');

        await tester.pumpWidget(_ScrollHarness(terminal: terminal));

        final gesture = await tester.startGesture(
          const Offset(50, 50),
          kind: PointerDeviceKind.touch,
        );
        await gesture.moveTo(const Offset(50, 10));
        await gesture.up();

        expect(outputs, contains('\x1b[B'));

        // The alt buffer alone forwards the gesture; no mouse mode was
        // enabled, so nothing may be reported as a mouse event. Without this
        // the test would also pass if the drag were reported both ways.
        expect(
          outputs,
          isNot(contains(predicate<String>((output) => output.contains('M')))),
          reason: 'a mouse report was sent alongside the arrow key',
        );
      },
    );
  });
}

void _multiTouch() {
  Terminal reporting(List<String> outputs) => Terminal(onOutput: outputs.add)
    ..resize(20, 10)
    ..write('\x1b[?1049h\x1b[?1002h\x1b[?1006h');

  testWidgets('two fingers send the program no scroll of their own', (
    tester,
  ) async {
    final outputs = <String>[];
    await tester.pumpWidget(_ScrollHarness(terminal: reporting(outputs)));
    final one = await tester.startGesture(
      const Offset(30, 50),
      pointer: 1,
      kind: PointerDeviceKind.touch,
    );
    final two = await tester.startGesture(
      const Offset(70, 50),
      pointer: 2,
      kind: PointerDeviceKind.touch,
    );
    for (var i = 0; i < 5; i++) {
      await one.moveBy(const Offset(-5, 8));
      await two.moveBy(const Offset(5, -8));
    }
    await one.up();
    await two.up();
    expect(outputs, isEmpty);
  });

  testWidgets('a finger lifted while read-only does not count as held', (
    tester,
  ) async {
    final outputs = <String>[];
    final terminal = reporting(outputs);
    await tester.pumpWidget(_ScrollHarness(terminal: terminal));
    final held = await tester.startGesture(
      const Offset(30, 50),
      pointer: 1,
      kind: PointerDeviceKind.touch,
    );
    await tester.pumpWidget(_ScrollHarness(terminal: terminal, readOnly: true));
    await held.up();
    await tester.pumpWidget(_ScrollHarness(terminal: terminal));

    final drag = await tester.startGesture(
      const Offset(50, 50),
      pointer: 2,
      kind: PointerDeviceKind.touch,
    );
    await drag.moveTo(const Offset(50, 10));
    await drag.up();
    expect(outputs, isNotEmpty);
  });
}

class _ScrollHarness extends StatelessWidget {
  const _ScrollHarness({required this.terminal, this.readOnly = false});

  final Terminal terminal;
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: TerminalScrollGestureHandler(
        terminal: terminal,
        getCellOffset: (offset) => CellOffset(offset.dx ~/ 10, offset.dy ~/ 10),
        getLineHeight: () => 10,
        readOnly: readOnly,
        child: const ColoredBox(
          color: Color(0xff000000),
          child: SizedBox(width: 100, height: 100),
        ),
      ),
    );
  }
}
