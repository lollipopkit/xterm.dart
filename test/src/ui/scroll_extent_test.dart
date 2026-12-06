import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xterm/src/ui/render.dart';
import 'package:xterm/xterm.dart';

Future<(Terminal, ScrollController, RenderTerminal)> _pumpTerminal(
  WidgetTester tester, {
  required ValueNotifier<double> height,
  bool autoResize = true,
  TerminalStyle textStyle = const TerminalStyle(),
}) async {
  final terminal = Terminal(maxLines: 1000);
  final scroll = ScrollController();
  addTearDown(scroll.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Align(
        alignment: Alignment.topCenter,
        child: ValueListenableBuilder(
          valueListenable: height,
          builder: (_, h, _) => SizedBox(
            width: 400,
            height: h,
            child: TerminalView(
              terminal,
              scrollController: scroll,
              autoResize: autoResize,
              textStyle: textStyle,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  final state = tester.state<TerminalViewState>(find.byType(TerminalView));
  return (terminal, scroll, state.renderTerminal);
}

/// Captures the y-coordinates of paragraph and rect draw calls issued during
/// [RenderTerminal.paint].
class _RecordingCanvas implements Canvas {
  final drawYs = <double>[];

  @override
  void drawParagraph(ui.Paragraph paragraph, Offset offset) {
    drawYs.add(offset.dy);
  }

  @override
  void drawRect(Rect rect, Paint paint) {
    drawYs.add(rect.top);
  }

  @override
  void drawRawAtlas(
    ui.Image atlas,
    Float32List rstTransforms,
    Float32List rects,
    Int32List? colors,
    BlendMode? blendMode,
    Rect? cullRect,
    Paint paint,
  ) {
    // Each RSTransform is (scos, ssin, tx, ty) in groups of 4.
    for (var i = 3; i < rstTransforms.length; i += 4) {
      drawYs.add(rstTransforms[i]);
    }
  }

  @override
  void save() {}

  @override
  void restore() {}

  @override
  void clipRect(
    Rect rect, {
    ui.ClipOp clipOp = ui.ClipOp.intersect,
    bool doAntiAlias = true,
  }) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  testWidgets(
    'non-multiple viewport height keeps screen row 0 flush at top with scrollback',
    (tester) async {
      // First lay out at a round height to measure the exact cell height, then
      // resize to a height with a non-zero remainder (rows * cell + 0.6 * cell).
      final height = ValueNotifier(400.0);
      addTearDown(height.dispose);
      final (terminal, scroll, render) = await _pumpTerminal(
        tester,
        height: height,
      );
      final cellHeight = render.lineHeight;
      final targetRows = 15;
      final remainder = cellHeight * 0.6;
      height.value = targetRows * cellHeight + remainder;
      await tester.pump();
      // Let the height-settle post-frame callback finish resizing the terminal.
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(terminal.viewHeight, targetRows);

      // Push lines into scrollback, then clear the active screen and print a
      // prompt at row 0.
      terminal.write('history line\r\n' * 60);
      terminal.write('\x1b[2J\x1b[H/ # ');
      await tester.pump();

      final scrollBack = terminal.buffer.scrollBack;
      expect(scrollBack, greaterThan(0));

      final expectedBottom = scrollBack * cellHeight;
      expect(scroll.position.maxScrollExtent, closeTo(expectedBottom, 0.001));
      expect(scroll.position.pixels, closeTo(expectedBottom, 0.001));

      // Row 0 of the active screen sits flush at y = 0; the last scrollback
      // line ends at y = 0 rather than peeking into the viewport.
      final screenRow0Top = render.getOffset(CellOffset(0, scrollBack)).dy;
      final lastHistoryBottom =
          render.getOffset(CellOffset(0, scrollBack - 1)).dy + cellHeight;
      expect(screenRow0Top, closeTo(0.0, 0.001));
      expect(lastHistoryBottom, lessThanOrEqualTo(0.001));
      expect(render.cursorOffset.dy, closeTo(0.0, 0.001));
    },
  );

  testWidgets(
    'keyboard shrink with scrollback keeps prompt at top without exposing history',
    (tester) async {
      final height = ValueNotifier(600.0);
      addTearDown(height.dispose);
      final (terminal, scroll, render) = await _pumpTerminal(
        tester,
        height: height,
      );
      final cellHeight = render.lineHeight;

      terminal.write('history line\r\n' * 80);
      terminal.write('\x1b[2J\x1b[H/ # ');
      await tester.pump();

      final scrollBack = terminal.buffer.scrollBack;
      expect(scrollBack, greaterThan(0));

      // Slide the height down through non-multiple intermediate heights.
      const from = 600.0;
      final to = 12 * cellHeight + cellHeight * 0.55;
      for (var i = 1; i <= 8; i++) {
        height.value = from + (to - from) * i / 8;
        await tester.pump(const Duration(milliseconds: 16));
        expect(
          render.cursorOffset.dy,
          closeTo(0.0, 0.001),
          reason: 'prompt shifted down on slide frame $i',
        );
        expect(
          scroll.position.pixels,
          greaterThanOrEqualTo(scrollBack * cellHeight - 0.001),
          reason: 'scrollback peeked above row 0 on slide frame $i',
        );
      }
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(render.cursorOffset.dy, closeTo(0.0, 0.001));
      }
    },
  );

  testWidgets(
    'at bottom with scrollback, painting and hit-testing exclude the line above row 0',
    (tester) async {
      final height = ValueNotifier(200.0);
      addTearDown(height.dispose);
      final (terminal, scroll, render) = await _pumpTerminal(
        tester,
        height: height,
        textStyle: const TerminalStyle(fontSize: 14, height: 1.2),
      );
      final cellHeight = render.lineHeight;
      const targetScrollBack = 5;

      // Fill the screen and push exactly targetScrollBack lines into scrollback,
      // giving each history line a distinct background so it would definitely
      // emit a draw call if painted.
      final totalNewlines = terminal.viewHeight - 1 + targetScrollBack;
      for (var i = 0; i < totalNewlines; i++) {
        terminal.write('\x1b[41mhistory $i\x1b[0m\r\n');
      }
      terminal.write('\x1b[2J\x1b[H/ # ');
      await tester.pump();

      expect(terminal.buffer.scrollBack, targetScrollBack);
      expect(
        scroll.position.pixels,
        closeTo(targetScrollBack * cellHeight, 0.001),
      );

      final canvas = _RecordingCanvas();
      final context = _TestPaintingContext(canvas, Offset.zero & render.size);
      render.paint(context, Offset.zero);

      expect(
        canvas.drawYs.where((y) => y < -0.001),
        isEmpty,
        reason: 'scrolled-off history line was painted above y = 0',
      );
      expect(render.getScreenCellOffset(Offset.zero).y, 0);
    },
  );

  testWidgets(
    'autoResize false with shorter viewport still reaches the bottom screen row',
    (tester) async {
      final height = ValueNotifier(250.0);
      addTearDown(height.dispose);
      final (terminal, scroll, render) = await _pumpTerminal(
        tester,
        height: height,
        autoResize: false,
      );
      terminal.resize(80, 30);
      terminal.write('line\r\n' * 60);
      await tester.pump();

      final cellHeight = render.lineHeight;
      final expectedExtent =
          terminal.buffer.lines.length * cellHeight - render.size.height;
      expect(scroll.position.maxScrollExtent, closeTo(expectedExtent, 0.001));
      expect(scroll.position.pixels, closeTo(expectedExtent, 0.001));
    },
  );
}

class _TestPaintingContext extends PaintingContext {
  _TestPaintingContext(this._canvas, Rect estimatedBounds)
    : super(ContainerLayer(), estimatedBounds);

  final Canvas _canvas;

  @override
  Canvas get canvas => _canvas;
}
