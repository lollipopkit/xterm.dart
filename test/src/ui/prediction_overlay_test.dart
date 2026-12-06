import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xterm_plus/xterm_plus.dart';

void main() {
  test('TerminalPredictionOverlay equality and empty checks', () {
    const a = TerminalPredictionOverlay(
      cells: [
        TerminalPredictionCell(row: 0, col: 2, char: 'a', underline: true),
      ],
      cursorRow: 0,
      cursorCol: 3,
    );
    const b = TerminalPredictionOverlay(
      cells: [
        TerminalPredictionCell(row: 0, col: 2, char: 'a', underline: true),
      ],
      cursorRow: 0,
      cursorCol: 3,
    );
    expect(a, equals(b));
    expect(a.hashCode, equals(b.hashCode));
    expect(a.isEmpty, isFalse);
    expect(TerminalPredictionOverlay.empty.isEmpty, isTrue);
  });

  testWidgets(
    'TerminalView paints prediction overlay without mutating buffer',
    (tester) async {
      final terminal = Terminal();
      terminal.write(r'$ ');
      final overlay = ValueNotifier(TerminalPredictionOverlay.empty);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 200,
              child: TerminalView(terminal, predictionOverlay: overlay),
            ),
          ),
        ),
      );
      await tester.pump();

      overlay.value = const TerminalPredictionOverlay(
        cells: [
          TerminalPredictionCell(row: 0, col: 2, char: 'l', underline: false),
          TerminalPredictionCell(row: 0, col: 3, char: 's', underline: true),
          // Wide character at right edge should clip cleanly.
          TerminalPredictionCell(row: 0, col: 79, char: '中', underline: false),
          // Out-of-bounds cell should be ignored cleanly.
          TerminalPredictionCell(row: 999, col: 999, char: 'x'),
          // Erased cell (space) should mask underlying glyph cleanly even on transparent bg.
          TerminalPredictionCell(row: 0, col: 4, char: ' '),
        ],
        cursorRow: 0,
        cursorCol: 4,
      );
      await tester.pump();

      // Authoritative terminal buffer remains untouched by overlay.
      expect(terminal.buffer.lines[0].getText().trimRight(), r'$');

      // cursorOffset follows the speculative cursor for IME anchoring.
      final viewState = tester.state<TerminalViewState>(
        find.byType(TerminalView),
      );
      expect(
        viewState.renderTerminal.cursorOffset.dx,
        closeTo(4 * viewState.renderTerminal.cellSize.width, 0.1),
      );

      // Reverse-display mode paints without throwing.
      terminal.write('\x1b[?5h');
      await tester.pump();

      // Alt-screen suppresses overlay cleanly without throwing.
      terminal.write('\x1b[?1049h');
      await tester.pump();
      expect(terminal.isUsingAltBuffer, isTrue);

      // Detaching listener on dispose should not leave stale listeners.
      await tester.pumpWidget(const SizedBox.shrink());
      overlay.value = TerminalPredictionOverlay.empty;
      overlay.dispose();
    },
  );
}
