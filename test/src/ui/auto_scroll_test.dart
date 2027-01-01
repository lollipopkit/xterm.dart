import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm_plus/xterm_plus.dart';

// A selection dragged to the edge of the view and held there.
//
// The pointer stops sending events the moment it stops moving, so anything
// driven by them scrolls once and stops - which is what this used to do, and
// what made selecting more than a screenful mean dragging out and back in over
// and over. A ticker keeps going while the pointer is held, and these are the
// two halves of that: it goes on without further events, and it stops on
// release rather than running on.
//
// Driven through the long press. A mouse drag is deliverable in a widget test
// and test/src/ui/selection_gesture_test.dart does deliver one, but only along
// a row: this needs a drag to the top edge, and a vertical one is taken by the
// scrollable inside the view before the selection ever sees it.

void main() {
  testWidgets('a drag held at the top edge goes on scrolling', (tester) async {
    final harness = await _pump(tester);

    final gesture = await harness.longPressAtRow(4);
    final started = harness.selectionTop;

    await harness.dragToTopEdge(gesture);
    final afterFirstMove = harness.selectionTop;

    // Nothing moves the pointer from here on. Only the ticker is running.
    //
    // The first tick is the clock the rest are measured against and moves
    // nothing, so it is spent before anything is read.
    await tester.pump(const Duration(milliseconds: 16));
    final beforeWaiting = harness.selectionTop;

    await tester.pump(const Duration(milliseconds: 100));
    final afterWaiting = harness.selectionTop;

    await tester.pump(const Duration(milliseconds: 100));
    final afterWaitingLonger = harness.selectionTop;

    await gesture.up();
    await tester.pump();

    expect(afterFirstMove, lessThan(started));
    expect(afterWaiting, lessThan(beforeWaiting));
    expect(afterWaitingLonger, lessThan(afterWaiting));
  });

  testWidgets('the scrolling stops when the pointer goes up', (tester) async {
    final harness = await _pump(tester);

    final gesture = await harness.longPressAtRow(4);
    await harness.dragToTopEdge(gesture);

    await tester.pump(const Duration(milliseconds: 16));
    final beforeWaiting = harness.selectionTop;
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    // Or the rest of this would hold however dead the ticker was.
    expect(harness.selectionTop, lessThan(beforeWaiting));

    await gesture.up();
    await tester.pump();

    final atRelease = harness.selectionTop;
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    expect(harness.selectionTop, atRelease);
  });

  testWidgets('a drag that stays inside the view does not scroll', (
    tester,
  ) async {
    // The band that starts it is a few lines deep at the edge, not the whole
    // view, or a selection could not be dragged across one without running.
    final harness = await _pump(tester);

    final gesture = await harness.longPressAtRow(10);
    final started = harness.selectionTop;

    await gesture.moveTo(harness.offsetOfRow(8));
    await tester.pump();
    final afterMove = harness.selectionTop;

    await tester.pump(const Duration(milliseconds: 200));

    expect(harness.selectionTop, afterMove);
    expect(afterMove, lessThan(started));

    await gesture.up();
    await tester.pump();
  });

  testWidgets('cancelling a long-press drag at the top edge stops scrolling', (
    tester,
  ) async {
    final harness = await _pump(tester);

    final gesture = await harness.longPressAtRow(4);
    await harness.dragToTopEdge(gesture);

    await tester.pump(const Duration(milliseconds: 16));
    final beforeWaiting = harness.scroll.position.pixels;
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(harness.scroll.position.pixels, lessThan(beforeWaiting));

    // A system gesture / edge swipe cancels the pointer after the long press
    // has been accepted: Flutter's LongPressGestureRecognizer fires neither
    // onLongPressEnd nor onLongPressCancel.
    await gesture.cancel();
    await tester.pump();

    final atCancel = harness.scroll.position.pixels;
    await tester.pump(const Duration(milliseconds: 200));
    expect(harness.scroll.position.pixels, closeTo(atCancel, 0.001));

    // Subsequent user scroll downward must not be pulled back to the top.
    final target = harness.scroll.position.maxScrollExtent;
    harness.scroll.jumpTo(target);
    await tester.pump(const Duration(milliseconds: 200));
    expect(harness.scroll.position.pixels, closeTo(target, 0.001));
  });

  testWidgets('releasing a handle drag at the top edge stops scrolling', (
    tester,
  ) async {
    final harness = await _pump(tester);

    // Long-press on the second word ("280") so both handles sit well inside
    // the viewport, then release to leave the selection handles visible.
    final selectGesture = await harness.longPressSecondWordAtRow(8);
    await selectGesture.up();
    await tester.pump();

    // Find the end selection handle rendered in TerminalGestureHandler's Stack.
    final handleFinder = find.descendant(
      of: find.byType(TerminalView),
      matching: find.byType(Positioned),
    );
    final handleRect = tester.getRect(handleFinder.last);
    // Tap inside the kMinInteractiveDimension (48x48) hit area around the
    // handle, just outside the handle widget itself so GestureDetector's
    // onScaleStart/Update/End owns the drag rather than the handle's Listener.
    final hitStart = Offset(handleRect.right + 8, handleRect.center.dy);
    final handleDrag = await tester.startGesture(
      hitStart,
      kind: PointerDeviceKind.touch,
    );
    await tester.pump(const Duration(milliseconds: 60));
    // Cross ScaleGestureRecognizer's horizontal pan slop (2 * kTouchSlop = 36)
    // so ScaleGestureRecognizer wins over the inner vertical Scrollable.
    await handleDrag.moveTo(hitStart + const Offset(40, 0));
    await tester.pump();
    await handleDrag.moveTo(
      Offset(harness._viewRect.center.dx, harness._viewRect.top + 1),
    );
    await tester.pump();

    await tester.pump(const Duration(milliseconds: 16));
    final beforeWaiting = harness.scroll.position.pixels;
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(harness.scroll.position.pixels, lessThan(beforeWaiting));

    await handleDrag.up();
    await tester.pump();

    final atRelease = harness.scroll.position.pixels;
    await tester.pump(const Duration(milliseconds: 200));
    expect(harness.scroll.position.pixels, closeTo(atRelease, 0.001));

    // Subsequent downward scroll stays put instead of snapping back to top.
    final bottom = harness.scroll.position.maxScrollExtent;
    harness.scroll.jumpTo(bottom);
    await tester.pump(const Duration(milliseconds: 200));
    expect(harness.scroll.position.pixels, closeTo(bottom, 0.001));
  });

  testWidgets('clearing selection mid-handle-drag stops auto-scrolling', (
    tester,
  ) async {
    final harness = await _pump(tester);

    final selectGesture = await harness.longPressSecondWordAtRow(8);
    await selectGesture.up();
    await tester.pump();

    // Hit directly on the end handle's Listener widget.
    final handleFinder = find.descendant(
      of: find.byType(TerminalView),
      matching: find.byType(Positioned),
    );
    final handleRect = tester.getRect(handleFinder.last);
    final handleDrag = await tester.startGesture(
      handleRect.center,
      kind: PointerDeviceKind.touch,
    );
    await tester.pump();
    await handleDrag.moveTo(
      Offset(harness._viewRect.center.dx, harness._viewRect.top + 1),
    );
    await tester.pump();

    await tester.pump(const Duration(milliseconds: 16));
    final beforeWaiting = harness.scroll.position.pixels;
    await tester.pump(const Duration(milliseconds: 100));
    expect(harness.scroll.position.pixels, lessThan(beforeWaiting));

    // Clearing selection unmounts the handle widget before its Listener sees
    // pointer-up; auto-scroll must stop immediately.
    harness.controller.clearSelection();
    await tester.pump();

    final atClear = harness.scroll.position.pixels;
    await tester.pump(const Duration(milliseconds: 200));
    expect(harness.scroll.position.pixels, closeTo(atClear, 0.001));

    await handleDrag.up();
    await tester.pump();
  });

  testWidgets(
    'moving back to the initial cell out of the edge band stops auto-scrolling',
    (tester) async {
      final harness = await _pump(tester);

      // Long-press on row 4 (outside the 3-line top edge band), drag into the
      // top edge band to start auto-scroll, then immediately move back onto
      // the exact initial cell before any tick scrolls the viewport.
      final gesture = await harness.longPressAtRow(4);
      await harness.dragToTopEdge(gesture);
      await gesture.moveTo(harness.offsetOfRow(4));
      await tester.pump();

      final afterReturn = harness.scroll.position.pixels;
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 200));
      expect(harness.scroll.position.pixels, closeTo(afterReturn, 0.001));

      await gesture.up();
      await tester.pump();
    },
  );

  testWidgets(
    'cancelling the drag pointer while a second finger stays down stops auto-scrolling',
    (tester) async {
      final harness = await _pump(tester);

      final drag = await harness.longPressAtRow(4);
      await harness.dragToTopEdge(drag);

      await tester.pump(const Duration(milliseconds: 16));
      final beforeWaiting = harness.scroll.position.pixels;
      await tester.pump(const Duration(milliseconds: 100));
      expect(harness.scroll.position.pixels, lessThan(beforeWaiting));

      // Second finger lands while the drag pointer is still active, then the
      // drag pointer is cancelled while finger 2 remains on screen.
      final second = await tester.startGesture(
        harness.offsetOfRow(10),
        kind: PointerDeviceKind.touch,
      );
      await tester.pump();
      await drag.cancel();
      await tester.pump();

      final atCancel = harness.scroll.position.pixels;
      await tester.pump(const Duration(milliseconds: 200));
      expect(harness.scroll.position.pixels, closeTo(atCancel, 0.001));

      await second.up();
      await tester.pump();
    },
  );

  testWidgets(
    'trackpad pinch after clicking near a handle zooms instead of dragging the handle',
    (tester) async {
      final harness = await _pump(tester);
      final state = tester.state<TerminalViewState>(find.byType(TerminalView));
      final initialSize = state.textSizeNoti.value;

      // Create a selection with handles, then click near the end handle and release.
      final selectGesture = await harness.longPressSecondWordAtRow(8);
      await selectGesture.up();
      await tester.pump();

      final handleFinder = find.descendant(
        of: find.byType(TerminalView),
        matching: find.byType(Positioned),
      );
      final handleRect = tester.getRect(handleFinder.last);
      final tap = await tester.startGesture(
        Offset(handleRect.right + 8, handleRect.center.dy),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await tap.up();
      await tester.pump();

      final beforeSelection = harness.controller.selection;

      // Trackpad pinch away from the selection sends pan-zoom without pointer-down.
      final pinchPoint = harness.offsetOfRow(12);
      final pinch = await tester.createGesture(
        kind: PointerDeviceKind.trackpad,
      );
      await pinch.panZoomStart(pinchPoint);
      await tester.pump();
      await pinch.panZoomUpdate(pinchPoint, scale: 1.2);
      await tester.pump();
      await pinch.panZoomUpdate(pinchPoint, scale: 1.8);
      await tester.pump();
      await pinch.panZoomEnd();
      await tester.pump();

      expect(state.textSizeNoti.value, greaterThan(initialSize));
      expect(harness.controller.selection, beforeSelection);
    },
  );

  testWidgets(
    'double-click drag near word start extends by whole words instead of dragging the start handle',
    (tester) async {
      final harness = await _pump(tester);
      final state = tester.state<TerminalViewState>(find.byType(TerminalView));
      final cell = state.renderTerminal.cellSize;
      // Row 8 contains "line <N>". Double-click near the lower-left of "line"
      // and hold past onTapDown before dragging right over the number word.
      final wordStart = Offset(
        harness._viewRect.left + cell.width * 0.5,
        harness._viewRect.top + (8 + 0.8) * harness._lineHeight,
      );
      final click1 = await tester.startGesture(
        wordStart,
        kind: PointerDeviceKind.mouse,
      );
      await click1.up();
      await tester.pump(const Duration(milliseconds: 50));

      final click2 = await tester.startGesture(
        wordStart,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(kPressTimeout + const Duration(milliseconds: 10));
      // Stop on the first digit of the 3-digit line number to verify both that
      // "line" stayed selected and that expansion ran at word granularity.
      await click2.moveTo(wordStart + Offset(cell.width * 5.5, 0));
      await tester.pump();
      await click2.up();
      await tester.pump();

      final selected = state.renderTerminal.selectedText ?? '';
      expect(selected, matches(RegExp(r'^line \d{3}$')));
    },
  );

  testWidgets(
    'collapsing a selection during a handle drag still finishes cleanly on release',
    (tester) async {
      final harness = await _pump(tester);

      final selectGesture = await harness.longPressSecondWordAtRow(8);
      await selectGesture.up();
      await tester.pump();

      final handleFinder = find.descendant(
        of: find.byType(TerminalView),
        matching: find.byType(Positioned),
      );
      final handleRect = tester.getRect(handleFinder.last);
      final startRange = harness.controller.selection!.normalized;
      final state = tester.state<TerminalViewState>(find.byType(TerminalView));
      final beginPoint = state.renderTerminal.localToGlobal(
        state.renderTerminal.getOffset(startRange.begin) +
            Offset(
              state.renderTerminal.cellSize.width * 0.5,
              state.renderTerminal.cellSize.height * 0.5,
            ),
      );

      // Grab the end handle directly, collapse selection to begin cell (which
      // unmounts the handle widget), then release.
      final drag = await tester.startGesture(
        handleRect.center,
        kind: PointerDeviceKind.touch,
      );
      await tester.pump();
      await drag.moveTo(beginPoint);
      await tester.pump();
      expect(handleFinder, findsNothing);

      await drag.up();
      await tester.pump();

      // Next drag on row 12 must create a fresh selection on row 12 instead of
      // extending from the old row 8 handle drag.
      final row12Start = Offset(
        harness._viewRect.left + state.renderTerminal.cellSize.width * 0.5,
        harness._viewRect.top + (12 + 0.5) * harness._lineHeight,
      );
      final freshDrag = await tester.startGesture(
        row12Start,
        kind: PointerDeviceKind.mouse,
      );
      await freshDrag.moveTo(
        row12Start + Offset(state.renderTerminal.cellSize.width * 4, 0),
      );
      await tester.pump();
      await freshDrag.up();
      await tester.pump();

      final nextRange = harness.controller.selection!.normalized;
      expect(nextRange.begin.y, startRange.begin.y + 4);
      expect(nextRange.end.y, startRange.begin.y + 4);
    },
  );

  testWidgets(
    'fast touch handle drag after a double-click selection still adjusts the handle',
    (tester) async {
      final harness = await _pump(tester);
      final state = tester.state<TerminalViewState>(find.byType(TerminalView));
      final cell = state.renderTerminal.cellSize;
      final wordCenter = Offset(
        harness._viewRect.left + cell.width * 6.5,
        harness._viewRect.top + (8 + 0.5) * harness._lineHeight,
      );

      // Double-click selects the word and sets _tapChangedSelection = true.
      final c1 = await tester.startGesture(
        wordCenter,
        kind: PointerDeviceKind.touch,
      );
      await c1.up();
      await tester.pump(const Duration(milliseconds: 50));
      final c2 = await tester.startGesture(
        wordCenter,
        kind: PointerDeviceKind.touch,
      );
      await c2.up();
      await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 50));

      final beforeEnd = harness.controller.selection!.normalized.end;
      final handleFinder = find.descendant(
        of: find.byType(TerminalView),
        matching: find.byType(Positioned),
      );
      final handleRect = tester.getRect(handleFinder.last);

      // Start inside the expanded handle hit area (outside the teardrop) and
      // drag fast (before kPressTimeout so onTapDown never runs).
      final hitStart = Offset(handleRect.right + 8, handleRect.center.dy);
      final handleDrag = await tester.startGesture(
        hitStart,
        kind: PointerDeviceKind.touch,
      );
      await handleDrag.moveTo(hitStart + const Offset(40, 0));
      await tester.pump();
      await handleDrag.moveTo(harness.offsetOfRow(10));
      await tester.pump();
      await handleDrag.up();
      await tester.pump();

      expect(
        harness.controller.selection!.normalized.end.y,
        greaterThan(beforeEnd.y),
      );
    },
  );

  testWidgets(
    'cancelling a second finger that landed before long-press acceptance keeps primary drag active',
    (tester) async {
      final harness = await _pump(tester);

      // Pointer A goes down; pointer B lands before kLongPressTimeout; A's
      // long press accepts; then B cancels while A remains down.
      final pointerA = await tester.startGesture(
        harness.offsetOfRow(8),
        kind: PointerDeviceKind.touch,
      );
      await tester.pump(const Duration(milliseconds: 120));

      final pointerB = await tester.startGesture(
        harness.offsetOfRow(14),
        kind: PointerDeviceKind.touch,
      );
      await tester.pump(kLongPressTimeout);

      await pointerB.cancel();
      await tester.pump();

      // Pointer A must still be able to drag upward and grow the selection.
      final beforeTop = harness.selectionTop;
      await pointerA.moveTo(harness.offsetOfRow(5));
      await tester.pump();
      expect(harness.selectionTop, lessThan(beforeTop));

      await pointerA.up();
      await tester.pump();
    },
  );
}

Future<_Harness> _pump(WidgetTester tester) async {
  final terminal = Terminal(maxLines: 400);
  final controller = TerminalController();
  final scroll = ScrollController();
  addTearDown(scroll.dispose);

  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: TerminalView(
          terminal,
          controller: controller,
          scrollController: scroll,
        ),
      ),
    ),
  );
  await tester.pump();

  // Enough scrollback that there is somewhere to go. The view sits at the
  // bottom of it, so the room is above.
  for (var i = 0; i < 300; i++) {
    terminal.write('line $i\r\n');
  }
  await tester.pump();

  return _Harness(tester, terminal, controller, scroll);
}

class _Harness {
  _Harness(this.tester, this.terminal, this.controller, this.scroll);

  final WidgetTester tester;
  final Terminal terminal;
  final TerminalController controller;
  final ScrollController scroll;

  /// The first buffer row the selection covers. It rises as the view scrolls
  /// up under a pointer that is not moving.
  int get selectionTop => controller.selection!.normalized.begin.y;

  Rect get _viewRect => tester.getRect(find.byType(TerminalView));

  double get _lineHeight => _viewRect.height / terminal.viewHeight;

  Offset offsetOfRow(int row) {
    return Offset(
      _viewRect.center.dx,
      _viewRect.top + (row + 0.5) * _lineHeight,
    );
  }

  Future<TestGesture> longPressAtRow(int row) async {
    final gesture = await tester.startGesture(
      offsetOfRow(row),
      kind: PointerDeviceKind.touch,
    );
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 1));
    return gesture;
  }

  Future<TestGesture> longPressSecondWordAtRow(int row) async {
    final state = tester.state<TerminalViewState>(find.byType(TerminalView));
    final cell = state.renderTerminal.cellSize;
    final gesture = await tester.startGesture(
      Offset(
        _viewRect.left + cell.width * 6.5,
        _viewRect.top + (row + 0.5) * _lineHeight,
      ),
      kind: PointerDeviceKind.touch,
    );
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 1));
    return gesture;
  }

  /// Moves onto the top edge and leaves the pointer there.
  Future<void> dragToTopEdge(TestGesture gesture) async {
    await gesture.moveTo(Offset(_viewRect.center.dx, _viewRect.top + 1));
    await tester.pump();
  }
}
