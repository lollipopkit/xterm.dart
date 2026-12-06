import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm_plus/xterm_plus.dart';

/// A terminal with scrollback whose program reports the wheel on the main
/// screen, as a TUI attached through tmux does: one finger is the program's.
Future<(Terminal, ScrollController, TerminalViewState, List<String>)>
pumpReportingTerminal(WidgetTester tester) async {
  final outputs = <String>[];
  final terminal = Terminal(maxLines: 1000, onOutput: outputs.add);
  final scroll = ScrollController();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: TerminalView(
          terminal,
          controller: TerminalController(),
          scrollController: scroll,
        ),
      ),
    ),
  );
  terminal.write('line\n' * 80);
  terminal.write('\x1b[?1002h\x1b[?1006h');
  await tester.pump();
  outputs.clear();
  final state = tester.state<TerminalViewState>(find.byType(TerminalView));
  return (terminal, scroll, state, outputs);
}

/// Two fingers moved by [a] and [b] in [steps] steps.
Future<void> twoFingers(
  WidgetTester tester, {
  required Offset a,
  required Offset b,
  Offset first = const Offset(100, 200),
  Offset second = const Offset(200, 200),
  int steps = 10,
  Duration lag = Duration.zero,
}) async {
  final one = await tester.startGesture(
    first,
    pointer: 1,
    kind: PointerDeviceKind.touch,
  );
  if (lag > Duration.zero) await tester.pump(lag);
  final two = await tester.startGesture(
    second,
    pointer: 2,
    kind: PointerDeviceKind.touch,
  );
  await tester.pump();
  for (var i = 0; i < steps; i++) {
    await one.moveBy(a / steps.toDouble());
    await two.moveBy(b / steps.toDouble());
    await tester.pump();
  }
  await one.up();
  await two.up();
  await tester.pump();
}

bool isClick(String out) => out.startsWith('\x1b[<0;');

bool isWheel(String out) =>
    out.startsWith('\x1b[<64;') || out.startsWith('\x1b[<65;');

void main() {
  testWidgets('one finger scrolls the program that reports the wheel', (
    tester,
  ) async {
    final (_, scroll, _, outputs) = await pumpReportingTerminal(tester);
    final before = scroll.position.pixels;
    final gesture = await tester.startGesture(
      const Offset(100, 200),
      kind: PointerDeviceKind.touch,
    );
    await gesture.moveBy(const Offset(0, 120));
    await gesture.up();
    await tester.pump();
    expect(outputs.where(isWheel), isNotEmpty);
    expect(scroll.position.pixels, before);
  });

  testWidgets(
    'two fingers dragged down scroll the scrollback, not the program',
    (tester) async {
      final (_, scroll, state, outputs) = await pumpReportingTerminal(tester);
      final before = scroll.position.pixels;
      final size = state.textSizeNoti.value;
      await twoFingers(
        tester,
        a: const Offset(0, 150),
        b: const Offset(0, 150),
      );
      expect(scroll.position.pixels, lessThan(before));
      expect(outputs.where(isWheel), isEmpty);
      expect(outputs.where(isClick), isEmpty, reason: '$outputs');
      expect(state.textSizeNoti.value, size);

      // And back up again.
      final up = scroll.position.pixels;
      await twoFingers(
        tester,
        a: const Offset(0, -100),
        b: const Offset(0, -100),
      );
      expect(scroll.position.pixels, greaterThan(up));
      expect(outputs.where(isWheel), isEmpty);
    },
  );

  testWidgets('a drag that spreads a little does not resize the text', (
    tester,
  ) async {
    final (_, scroll, state, _) = await pumpReportingTerminal(tester);
    final before = scroll.position.pixels;
    final size = state.textSizeNoti.value;
    // Down together first, then the fingers drift apart.
    await twoFingers(tester, a: const Offset(0, 120), b: const Offset(0, 120));
    await twoFingers(
      tester,
      a: const Offset(-10, 100),
      b: const Offset(10, 100),
    );
    expect(scroll.position.pixels, lessThan(before));
    expect(state.textSizeNoti.value, size);
  });

  testWidgets('a pinch resizes the text and leaves the scrollback', (
    tester,
  ) async {
    final (_, scroll, state, outputs) = await pumpReportingTerminal(tester);
    final size = state.textSizeNoti.value;
    await twoFingers(tester, a: const Offset(-60, 0), b: const Offset(60, 0));
    expect(state.textSizeNoti.value, greaterThan(size));
    expect(outputs.where(isClick), isEmpty, reason: '$outputs');
    // Still following the output: the bottom moved with the line height.
    expect(scroll.position.pixels, scroll.position.maxScrollExtent);
    expect(outputs.where(isWheel), isEmpty);
  });

  testWidgets('on the alternate screen two fingers scroll the program', (
    tester,
  ) async {
    final (terminal, scroll, _, outputs) = await pumpReportingTerminal(tester);
    terminal.write('\x1b[?1049h');
    await tester.pump();
    outputs.clear();
    final before = scroll.position.pixels;
    await twoFingers(tester, a: const Offset(0, 150), b: const Offset(0, 150));
    expect(scroll.position.pixels, before);
    // Fingers moving down show what is above: the wheel up, and nothing else.
    expect(outputs.where(isWheel), isNotEmpty);
    expect(
      outputs.where(isWheel).every((o) => o.startsWith('\x1b[<64;')),
      isTrue,
      reason: '$outputs',
    );
    expect(outputs.where(isClick), isEmpty);
  });

  testWidgets('a pinch grows the text from where it was, without a jump', (
    tester,
  ) async {
    final (_, _, state, _) = await pumpReportingTerminal(tester);
    final sizes = <double>[state.textSizeNoti.value];
    final one = await tester.startGesture(
      const Offset(150, 200),
      pointer: 1,
      kind: PointerDeviceKind.touch,
    );
    final two = await tester.startGesture(
      const Offset(250, 200),
      pointer: 2,
      kind: PointerDeviceKind.touch,
    );
    await tester.pump();
    for (var i = 0; i < 30; i++) {
      await one.moveBy(const Offset(-2, 0));
      await two.moveBy(const Offset(2, 0));
      await tester.pump();
      sizes.add(state.textSizeNoti.value);
    }
    await one.up();
    await two.up();
    expect(sizes.last, greaterThan(sizes.first));
    for (var i = 1; i < sizes.length; i++) {
      expect(sizes[i] / sizes[i - 1], lessThan(1.02), reason: '$sizes');
    }
  });

  for (final lag in [50, 150, 300]) {
    testWidgets('a pinch whose second finger lands ${lag}ms late is no click', (
      tester,
    ) async {
      final (_, _, state, outputs) = await pumpReportingTerminal(tester);
      final size = state.textSizeNoti.value;
      await twoFingers(
        tester,
        a: const Offset(-60, 0),
        b: const Offset(60, 0),
        lag: Duration(milliseconds: lag),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(state.textSizeNoti.value, greaterThan(size));
      expect(outputs.where(isClick), isEmpty, reason: '$outputs');
    });
  }

  testWidgets('a finger held past a long press before the second is no click', (
    tester,
  ) async {
    final (_, _, _, outputs) = await pumpReportingTerminal(tester);
    await twoFingers(
      tester,
      a: const Offset(-60, 0),
      b: const Offset(60, 0),
      lag: const Duration(milliseconds: 600),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(outputs.where(isClick), isEmpty, reason: '$outputs');
  });

  testWidgets('a tap is still a click, pressed and released where it was', (
    tester,
  ) async {
    final (_, _, _, outputs) = await pumpReportingTerminal(tester);
    await tester.tapAt(const Offset(100, 200), kind: PointerDeviceKind.touch);
    await tester.pump(const Duration(seconds: 1));
    final clicks = outputs.where(isClick).toList();
    expect(clicks, hasLength(2), reason: '$outputs');
    expect(clicks.first, endsWith('M'));
    expect(clicks.last, endsWith('m'));
    expect(
      clicks.first.substring(0, clicks.first.length - 1),
      clicks.last.substring(0, clicks.last.length - 1),
    );
  });

  testWidgets('a tap is no click once pointer input was suspended', (
    tester,
  ) async {
    final (_, _, state, outputs) = await pumpReportingTerminal(tester);
    final finger = await tester.startGesture(
      const Offset(100, 200),
      kind: PointerDeviceKind.touch,
    );
    await tester.pump(const Duration(milliseconds: 100));
    state.widget.controller!.setSuspendPointerInput(true);
    await finger.up();
    await tester.pump(const Duration(seconds: 1));
    expect(outputs.where(isClick), isEmpty, reason: '$outputs');
  });

  group('a trackpad pan is scrolled once', () {
    Future<TestGesture> pan(WidgetTester tester, double dy) async {
      final gesture = await tester.createGesture(
        kind: PointerDeviceKind.trackpad,
      );
      await gesture.panZoomStart(const Offset(100, 200));
      await tester.pump();
      for (var i = 0; i < 10; i++) {
        await gesture.panZoomUpdate(
          const Offset(100, 200),
          pan: Offset(0, dy * (i + 1) / 10),
        );
        await tester.pump();
      }
      await gesture.panZoomEnd();
      await tester.pump();
      return gesture;
    }

    testWidgets('on the main screen, by the program alone', (tester) async {
      final (_, scroll, _, outputs) = await pumpReportingTerminal(tester);
      final before = scroll.position.pixels;
      await pan(tester, 150);
      expect(outputs.where(isWheel), isNotEmpty);
      expect(scroll.position.pixels, before);
    });

    testWidgets('on the alternate screen, a line a line of travel', (
      tester,
    ) async {
      final (terminal, _, state, outputs) = await pumpReportingTerminal(tester);
      terminal.write('\x1b[?1049h');
      await tester.pump();
      outputs.clear();
      await pan(tester, 150);
      final lineHeight = state.renderTerminal.lineHeight;
      expect(outputs.where(isWheel).length, (150 / lineHeight).floor());
    });
  });
}
