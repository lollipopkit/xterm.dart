import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xterm_plus/src/ui/render.dart';
import 'package:xterm_plus/xterm_plus.dart';

Future<(Terminal, ScrollController, RenderTerminal)> _pumpTerminal(
  WidgetTester tester, {
  required ValueNotifier<double> height,
  bool autoResize = true,
  TerminalStyle textStyle = const TerminalStyle(),
  EdgeInsets padding = EdgeInsets.zero,
}) async {
  final terminal = Terminal(maxLines: 1000);
  final scroll = ScrollController();
  addTearDown(scroll.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(padding: padding),
        child: Align(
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
  final clipRects = <Rect>[];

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
  }) {
    clipRects.add(rect);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// The cursor's row in the view, in rows from its top, for each frame of an
/// animated height change from [from] to [to] rows, then while it settles.
/// Both heights leave 0.4 of a row over.
Future<
  ({
    List<double> animating,
    List<double> settling,
    List<double> extents,
    List<double> pixels,
  })
>
_resizeFrames(
  WidgetTester tester, {
  required int from,
  required int to,
  required bool promptAtTop,
}) async {
  final height = ValueNotifier(400.0);
  addTearDown(height.dispose);
  final (terminal, scroll, render) = await _pumpTerminal(
    tester,
    height: height,
  );
  final cell = render.lineHeight;
  double rowsTall(double rows) => rows * cell + cell * 0.4;
  height.value = rowsTall(from.toDouble());
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
  terminal.write('history line\r\n' * 80);
  if (promptAtTop) terminal.write('\x1b[2J\x1b[H');
  terminal.write('/ # ');
  await tester.pump();

  double row() => render.cursorOffset.dy / cell;
  final animating = [row()];
  final extents = [scroll.position.maxScrollExtent];
  final pixels = [scroll.position.pixels];
  for (var step = 1; step <= 8; step++) {
    height.value = rowsTall(from + (to - from) * step / 8);
    await tester.pump(const Duration(milliseconds: 16));
    animating.add(row());
    extents.add(scroll.position.maxScrollExtent);
    pixels.add(scroll.position.pixels);
  }
  final settling = <double>[];
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    settling.add(row());
    extents.add(scroll.position.maxScrollExtent);
    pixels.add(scroll.position.pixels);
  }
  expect(terminal.viewHeight, to);
  return (
    animating: animating,
    settling: settling,
    extents: extents,
    pixels: pixels,
  );
}

void main() {
  for (final promptAtTop in [false, true]) {
    testWidgets(
      'a taller view follows the screen while it grows, promptAtTop: '
      '$promptAtTop',
      (tester) async {
        final frames = await _resizeFrames(
          tester,
          from: 20,
          to: 30,
          promptAtTop: promptAtTop,
        );
        final rows = [...frames.animating, ...frames.settling];
        for (final row in rows) {
          expect(row, closeTo(row.roundToDouble(), 0.001), reason: '$rows');
        }
        for (var i = 1; i < rows.length; i++) {
          // 1.25 rows a frame, whole rows at a time.
          expect(
            rows[i] - rows[i - 1],
            inInclusiveRange(0, 2),
            reason: '$rows',
          );
        }
        for (var i = 0; i < frames.extents.length; i++) {
          expect(
            frames.pixels[i],
            closeTo(frames.extents[i], 0.001),
            reason: 'ghost scroll extent on frame $i',
          );
        }
        expect(frames.animating.last, promptAtTop ? 10 : 29);
        expect(
          frames.settling.toSet(),
          {frames.animating.last},
          reason: '$rows',
        );
      },
    );
  }

  testWidgets(
    'growing past available scrollback leaves zero maxScrollExtent',
    (tester) async {
      final height = ValueNotifier(400.0);
      addTearDown(height.dispose);
      final (terminal, scroll, render) = await _pumpTerminal(
        tester,
        height: height,
      );
      final cell = render.lineHeight;
      height.value = 20 * cell + cell * 0.4;
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      // 25 lines total -> 5 lines of scrollback at 20 rows.
      terminal.write('line\r\n' * 24);
      terminal.write('/ # ');
      await tester.pump();
      expect(terminal.buffer.scrollBack, 5);

      // Grow to 30 rows (> 25 lines): all lines fit immediately, no ghost extent.
      height.value = 30 * cell + cell * 0.4;
      await tester.pump(const Duration(milliseconds: 16));
      expect(scroll.position.maxScrollExtent, closeTo(0.0, 0.001));
      expect(scroll.position.pixels, closeTo(0.0, 0.001));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(terminal.viewHeight, 30);
      expect(scroll.position.maxScrollExtent, closeTo(0.0, 0.001));
      expect(scroll.position.pixels, closeTo(0.0, 0.001));
    },
  );

  testWidgets(
    'scrolling up during grow stays detached from the bottom',
    (tester) async {
      final height = ValueNotifier(400.0);
      addTearDown(height.dispose);
      final (terminal, scroll, render) = await _pumpTerminal(
        tester,
        height: height,
      );
      final cell = render.lineHeight;
      height.value = 20 * cell + cell * 0.4;
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      terminal.write('history line\r\n' * 80);
      await tester.pump();
      final initialExtent = scroll.position.maxScrollExtent;

      // Scroll up 3 rows above bottom before growing.
      scroll.jumpTo(initialExtent - 3 * cell);
      await tester.pump();

      // Grow by 10 rows: buffer now fits closer to top, clamped to new bottom,
      // and scrolling up by 1 row must not snap to bottom.
      height.value = 30 * cell + cell * 0.4;
      await tester.pump(const Duration(milliseconds: 16));
      final grownExtent = scroll.position.maxScrollExtent;
      expect(grownExtent, lessThan(initialExtent));
      scroll.jumpTo(grownExtent - cell);
      await tester.pump(const Duration(milliseconds: 16));
      expect(scroll.position.pixels, closeTo(grownExtent - cell, 0.001));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(scroll.position.pixels, closeTo(grownExtent - cell, 0.001));
    },
  );

  testWidgets(
    'viewport shorter than one row keeps following the bottom',
    (tester) async {
      final height = ValueNotifier(400.0);
      addTearDown(height.dispose);
      final (terminal, scroll, render) = await _pumpTerminal(
        tester,
        height: height,
      );
      final cell = render.lineHeight;
      terminal.write('line\r\n' * 60);
      await tester.pump();

      height.value = cell * 0.5;
      await tester.pump(const Duration(milliseconds: 16));

      expect(
        scroll.position.pixels,
        closeTo(scroll.position.maxScrollExtent, 0.001),
      );
      expect(
        render.cursorOffset.dy + cell,
        closeTo(height.value, 0.001),
      );
    },
  );

  testWidgets(
    'non-zero padding excludes the bottom-edge row and clips fractional scroll',
    (tester) async {
      const padding = EdgeInsets.only(top: 24, bottom: 32);
      final height = ValueNotifier(400.0);
      addTearDown(height.dispose);
      final (terminal, scroll, render) = await _pumpTerminal(
        tester,
        height: height,
        padding: padding,
      );
      final cell = render.lineHeight;
      const rows = 10;
      height.value = rows * cell + padding.vertical;
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(terminal.viewHeight, rows);

      for (var i = 0; i < 30; i++) {
        terminal.write('\x1b[41mline $i\x1b[0m\r\n');
      }
      await tester.pump();

      // Scroll up 5 exact rows so there are lines both above and below the
      // viewport, aligned on row boundaries.
      scroll.jumpTo((terminal.buffer.scrollBack - 5) * cell);
      await tester.pump();

      final alignedCanvas = _RecordingCanvas();
      render.paint(
        _TestPaintingContext(alignedCanvas, Offset.zero & render.size),
        Offset.zero,
      );
      final viewportTop = padding.top;
      final viewportBottom = padding.top + rows * cell;
      expect(
        alignedCanvas.drawYs.where((y) => y < viewportTop - 0.001),
        isEmpty,
        reason: 'row above top padding was painted',
      );
      expect(
        alignedCanvas.drawYs.where((y) => y >= viewportBottom - 0.001),
        isEmpty,
        reason: 'row starting at exclusive bottom edge was painted in padding',
      );
      expect(
        alignedCanvas.clipRects.first,
        Rect.fromLTWH(0, viewportTop, render.size.width, rows * cell),
      );

      // Scroll to a fractional offset: paint must still clip to padded bounds.
      scroll.jumpTo(scroll.position.pixels - cell * 0.25);
      await tester.pump();

      final fractionalCanvas = _RecordingCanvas();
      render.paint(
        _TestPaintingContext(fractionalCanvas, Offset.zero & render.size),
        Offset.zero,
      );
      expect(
        fractionalCanvas.clipRects.first,
        Rect.fromLTWH(0, viewportTop, render.size.width, rows * cell),
      );
    },
  );

  testWidgets(
    'a shorter view keeps the screen flush at top with the cursor on its '
    'last row',
    (tester) async {
      final frames = await _resizeFrames(
        tester,
        from: 30,
        to: 20,
        promptAtTop: false,
      );
      final rows = [...frames.animating, ...frames.settling];
      for (final row in rows) {
        expect(row, closeTo(row.roundToDouble(), 0.001), reason: '$rows');
      }
      expect(
        frames.settling.toSet(),
        {frames.animating.last},
        reason: '$rows',
      );
      expect(frames.animating.last, 19);
    },
  );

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
