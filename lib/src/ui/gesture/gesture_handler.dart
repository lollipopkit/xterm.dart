import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:xterm_plus/src/ui/render.dart';
import 'package:xterm_plus/src/ui/scroll_handler.dart';
import 'package:xterm_plus/xterm_plus.dart';

enum _DragHandleType { none, start, end }

/// How much of the text a click takes, and how much a drag started by that
/// click adds at a time. Which one applies is decided by how many times the
/// pointer went down in the same place, as it is in a text field.
enum _SelectionGranularity { character, word, line }

class TerminalGestureHandler extends StatefulWidget {
  const TerminalGestureHandler({
    super.key,
    required this.terminalView,
    required this.terminalController,
    this.child,
    this.onTapUp,
    this.onTapDown,
    this.onSecondaryTapDown,
    this.onSecondaryTapUp,
    this.onTertiaryTapDown,
    this.onTertiaryTapUp,
    this.readOnly = false,
    this.viewOffset = Offset.zero,
    this.showToolbar = true,
    this.cursorColor = Colors.cyan,
    this.scrollController,
  });

  final TerminalViewState terminalView;
  final TerminalController terminalController;
  final Widget? child;
  final GestureTapUpCallback? onTapUp;
  final GestureTapDownCallback? onTapDown;
  final GestureTapDownCallback? onSecondaryTapDown;
  final GestureTapUpCallback? onSecondaryTapUp;
  final GestureTapDownCallback? onTertiaryTapDown;
  final GestureTapUpCallback? onTertiaryTapUp;
  final bool readOnly;
  final Offset viewOffset;
  final bool showToolbar;
  final Color cursorColor;
  final ScrollController? scrollController;

  @override
  State<TerminalGestureHandler> createState() => _TerminalGestureHandlerState();
}

class _TerminalGestureHandlerState extends State<TerminalGestureHandler> {
  TerminalViewState get terminalView => widget.terminalView;
  RenderTerminal get renderTerminal => terminalView.renderTerminal;

  BufferRangeLine? _selectedRange;
  CellOffset? _longPressInitialCellOffset;
  late double _originTextSize = terminalView.widget.textStyle.fontSize;

  /// What a two-finger gesture turned out to be, settled by whichever of a
  /// pinch and a drag passes its threshold first: once a drag, a change in
  /// the fingers' spread no longer resizes the text, which would reflow the
  /// terminal and resize the remote's window.
  _TwoFingerGesture _twoFinger = _TwoFingerGesture.undecided;

  /// Whether the two fingers are on the screen. A trackpad's pan reaches
  /// here as two pointers too, and is scrolled by
  /// [TerminalScrollGestureHandler] alone: only its pinch is this one's.
  bool _twoFingerTouch = false;
  double _twoFingerTravel = 0;

  /// A two-finger drag on the alternate screen, in lines for the program.
  final _twoFingerLines = TerminalScrollLines();

  // Selection handles.
  _DragHandleType _activeDragHandle = _DragHandleType.none;
  CellOffset? _dragHandleFixedPoint; // The end a handle drag holds still.
  bool _isDragHandleReady = false; // A tap landed on a handle; a drag may come.

  static const double _selectionTolerance = 20.0;
  static const Duration _tapTolerance = Duration(milliseconds: 150);

  DateTime? _lastTapTime;
  Offset? _lastTapPosition;
  bool _isDraggingHandle = false;

  // Dragging a selection out with a mouse.
  bool _isMouseDeviceDown = false;
  bool _isMouseSelectionInProgress = false;
  CellOffset? _mouseSelectionBase;
  PointerDeviceKind? _mousePointerKind;
  bool _suppressNextTapUp = false;
  bool _mouseTapDownDispatched = false;
  Offset? _mouseSelectionLastPosition;

  /// Whether the selection being dragged out is a rectangle, which is what
  /// alt held as the button went down asks for.
  bool _blockSelection = false;

  // A mouse press the program in the terminal takes, by having a mouse mode
  // on: its presses, drags and releases go to the program and nothing here
  // acts on them. Shift held, or a press on the selection or the scrollback,
  // stays here, as in every terminal. See [_reportsPress].
  int? _reportedPointer;
  int _reportedButtons = 0;
  CellOffset? _lastReportedCell;

  /// Whether the gesture callbacks now arriving belong to a press the
  /// program took. Kept past the release, since the tap and drag callbacks
  /// arrive after it, until a press handled here begins.
  bool _gestureIsReported = false;

  /// Where a touch went down, for each button its tap would press. A touch
  /// is a click only once it is lifted as a tap — held, dragged or joined by
  /// a second finger it is a selection, a scroll or a pinch — so the program
  /// is told of the press then, together with the release, and never of a
  /// press that turned out to be something else.
  final Map<TerminalMouseButton, Offset> _tapPresses = {};

  // Held back so that a long press or a drag beginning at the same point is
  // seen first, and the terminal is not told about a click that turned out to
  // be the start of something else.
  Timer? _tapDownTimer;
  TapDownDetails? _pendingTapDownDetails;
  static const Duration _tapDownDelay = Duration(milliseconds: 50);

  /// How many times the pointer has gone down in the same place without the
  /// run being broken by [kDoubleTapTimeout] or by moving further than
  /// [kDoubleTapSlop]. One is a click, two is a word, three is a line.
  ///
  /// Counted here rather than taken from a [DoubleTapGestureRecognizer],
  /// which stops at two, or from [TapAndPanGestureRecognizer], which would
  /// mean taking the drag out of the arena that pinch-to-zoom shares. The
  /// rule for what breaks a run is the framework's own, from
  /// `_TapStatusTrackerMixin`.
  int _consecutiveTapCount = 0;
  Offset? _lastTapDownPosition;
  Timer? _tapCountResetTimer;

  /// The last pointer to go down, seen by [_onPointerDown] rather than by the
  /// arena, so that a drag which never produced a tap still knows where it
  /// started and what it started with.
  PointerDeviceKind? _lastPointerDownKind;
  Offset? _lastPointerDownPosition;
  int? _lastPointerDownPointer;

  /// The first pointer to go down in the current multi-touch sequence, which
  /// Flutter's [LongPressGestureRecognizer] keeps as its primary pointer even
  /// if another finger lands before the long-press timeout.
  int? _primaryDownPointer;

  /// The handle under [_lastPointerDownPosition] when the press went down,
  /// captured before `onTapDown` can create a new selection (e.g. double-click)
  /// and before slop moves the focal point off the handle.
  _DragHandleType _pointerDownHandle = _DragHandleType.none;

  /// The pointer driving the current selection or handle drag, so cancelling
  /// it while another finger is down still tears down auto-scroll and overlays.
  int? _activeDragPointer;

  /// The pointer captured by a handle widget's own [Listener], so outer
  /// [_onPointerUp] can finish the drag if that handle unmounts mid-drag.
  int? _handleListenerPointer;

  /// What the drag now under way grows by. Set when it starts, from the tap
  /// count that started it, and read on every move: a drag begun by a double
  /// click keeps taking whole words however far it goes.
  _SelectionGranularity _granularity = _SelectionGranularity.character;

  /// Set when this tap made or grew a selection, so that its own tap-up does
  /// not turn round and clear it.
  bool _tapChangedSelection = false;

  /// The loupe shown while a finger is choosing where the selection ends.
  ///
  /// A finger covers the text it is pointing at, which is the whole reason a
  /// text field shows one; the terminal was asking people to place a boundary
  /// they could not see. It is the Material loupe on touch platforms, and on
  /// a desktop [_magnifierBuilder] returns null and nothing is shown — which
  /// is right, since a mouse hides nothing.
  final MagnifierController _magnifierController = MagnifierController();
  final ValueNotifier<MagnifierInfo> _magnifierInfo =
      ValueNotifier<MagnifierInfo>(MagnifierInfo.empty);

  /// Material handles on every platform, like the selection toolbar in
  /// [CustomTextEdit].
  static final TextSelectionControls _selectionControls =
      MaterialTextSelectionControls();

  ScrollController? _attachedScrollController;
  bool _scrollUpdateScheduled = false;
  ValueListenable<bool>? _scrollActivityNotifier;

  /// Pointers currently down inside this widget. Auto-scroll and the magnifier
  /// cannot outlive the last pointer leaving, even if a gesture is cancelled
  /// mid-flight or a selection handle unmounts before its own listener sees
  /// pointer-up.
  final Set<int> _activePointers = <int>{};

  /// The end of the selection as the controller has it, one past the last
  /// selected cell. [_selectedRange] ends on that cell instead, and holding
  /// it still while the other end moves lost the cell from the selection.
  CellOffset get _exclusiveSelectionEnd =>
      widget.terminalController.selection?.normalized.end ??
      _selectedRange!.normalized.end;

  bool get _isBlockSelection =>
      widget.terminalController.selectionMode == SelectionMode.block;

  // A rectangle is a mouse's, and its corners are not where a handle on a
  // run of text would go.
  bool get _shouldShowHandles =>
      widget.showToolbar &&
      !_isBlockSelection &&
      _selectedRange != null &&
      !_selectedRange!.isCollapsed;

  bool get _isViewportScrolling => _scrollActivityNotifier?.value ?? false;

  @override
  void initState() {
    super.initState();
    widget.terminalController.addListener(_handleControllerSelectionChanged);
    _syncSelectionFromController();
    _attachScrollController(widget.scrollController);
  }

  @override
  Widget build(BuildContext context) {
    Widget content = widget.child ?? const SizedBox.shrink();

    final List<Widget> handles = _buildSelectionHandles();
    if (handles.isNotEmpty) {
      content = Stack(
        clipBehavior: Clip.none,
        children: <Widget>[content, ...handles],
      );
    }

    // The pointer going down is watched outside the arena, because half of
    // what this widget does keys off it and the tap recogniser cannot be
    // relied on to report it: see [_onPointerDown].
    return Listener(
      behavior: HitTestBehavior.deferToChild,
      onPointerDown: _onPointerDown,
      onPointerMove: _onReportedPointerEvent,
      onPointerUp: _onPointerUp,
      onPointerCancel: _onPointerCancel,
      onPointerHover: _onPointerHover,
      // A trackpad pinch has no pointer-down to begin a gesture with.
      onPointerPanZoomStart: (_) {
        _lastPointerDownPosition = null;
        _lastPointerDownPointer = null;
        _primaryDownPointer = null;
        _pointerDownHandle = _DragHandleType.none;
        _beginLocalGesture();
      },
      // Every callback goes through [_unlessReported], so that none of them
      // acts on a press the program took.
      child: GestureDetector(
        behavior: HitTestBehavior.deferToChild,
        child: content,
        onTapUp: _unlessReported(onTapUp),
        onTapDown: _unlessReported(onTapDown),
        onTapCancel: _onTapCancel,
        onSecondaryTapDown: _unlessReported(widget.onSecondaryTapDown),
        onSecondaryTapUp: _unlessReported(widget.onSecondaryTapUp),
        onTertiaryTapDown: _unlessReported(widget.onTertiaryTapDown),
        onTertiaryTapUp: _unlessReported(widget.onTertiaryTapUp),
        // No `onDoubleTapDown`. Registering a double tap takes the second tap
        // out of `onTapDown`, and then a third one looks like a second.
        onScaleEnd: _unlessReported(onScaleEnd),
        onScaleStart: _unlessReported(onScaleStart),
        onScaleUpdate: _unlessReported(onScaleUpdate),
        onLongPressStart: _unlessReported(_onLongPressStart),
        onLongPressMoveUpdate: _unlessReported(_onLongPressMoveUpdate),
        onLongPressEnd: _unlessReported(_onLongPressEnd),
      ),
    );
  }

  @override
  void didUpdateWidget(TerminalGestureHandler oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.terminalController != widget.terminalController) {
      oldWidget.terminalController.removeListener(
        _handleControllerSelectionChanged,
      );
      widget.terminalController.addListener(_handleControllerSelectionChanged);
      _cancelActiveDrag();
      _syncSelectionFromController();
    }
    if (oldWidget.scrollController != widget.scrollController) {
      _detachScrollController(oldWidget.scrollController);
      _attachScrollController(widget.scrollController);
    }
  }

  @override
  void deactivate() {
    _activePointers.clear();
    _lastPointerDownPosition = null;
    _lastPointerDownPointer = null;
    _primaryDownPointer = null;
    _pointerDownHandle = _DragHandleType.none;
    _cancelActiveDrag();
    super.deactivate();
  }

  @override
  void dispose() {
    _activePointers.clear();
    _lastPointerDownPosition = null;
    _lastPointerDownPointer = null;
    _primaryDownPointer = null;
    _pointerDownHandle = _DragHandleType.none;
    _cancelActiveDrag();
    _cancelPendingTapDown();
    _tapCountResetTimer?.cancel();
    // The loupe is in an overlay, which outlives this widget and would keep
    // the last thing it magnified on screen.
    _hideMagnifier();
    _magnifierInfo.dispose();
    widget.terminalController.removeListener(_handleControllerSelectionChanged);
    _detachScrollController(_attachedScrollController);
    super.dispose();
  }

  bool get _shouldSendTapEvent =>
      !widget.readOnly &&
      widget.terminalController.shouldSendPointerInput(PointerInput.tap);

  /// [callback], or null-safe nothing while the gesture is the program's.
  void Function(T)? _unlessReported<T>(void Function(T)? callback) {
    if (callback == null) return null;
    return (details) {
      if (!_gestureIsReported) callback(details);
    };
  }

  /// A tap that turned into a long press, a drag or a pinch: the program was
  /// told nothing of it.
  void _onTapCancel() {
    if (_gestureIsReported) return;
    _cancelPendingTapDown();
    _tapPresses.clear();
  }

  /// A press handled here begins, unless a press the program took is still
  /// held, whose gesture this would cut short.
  void _beginLocalGesture() {
    if (_reportedPointer == null) {
      _gestureIsReported = false;
    }
  }

  /// Drops a tap-down that was being held back, so it never reaches the
  /// terminal.
  void _cancelPendingTapDown() {
    final hadPending = _pendingTapDownDetails != null || _tapDownTimer != null;
    _tapDownTimer?.cancel();
    _tapDownTimer = null;
    _pendingTapDownDetails = null;
    if (hadPending) {
      _mouseTapDownDispatched = false;
    }
  }

  /// Sends the tap-down that was being held back.
  void _executePendingTapDown() {
    if (_pendingTapDownDetails != null) {
      final pendingDetails = _pendingTapDownDetails!;
      _tapDown(widget.onTapDown, pendingDetails, TerminalMouseButton.left);
      if (_isPointerKindMouse(pendingDetails.kind)) {
        _mouseTapDownDispatched = true;
        _mouseSelectionLastPosition = pendingDetails.localPosition;
      }
      _pendingTapDownDetails = null;
    }
  }

  void _handleControllerSelectionChanged() {
    if (!mounted) {
      return;
    }
    _syncSelectionFromController();
  }

  void _syncSelectionFromController() {
    final selection = widget.terminalController.selection;

    BufferRangeLine? nextRange;
    if (selection == null) {
      nextRange = null;
    } else {
      nextRange = _controllerRangeAsLine(selection);
    }

    final previousRange = _selectedRange;
    final bool changed = previousRange != nextRange;

    if (changed) {
      setState(() {
        _selectedRange = nextRange;
      });
    } else {
      _selectedRange = nextRange;
    }

    if ((nextRange == null &&
            (_activeDragHandle != _DragHandleType.none ||
                _isDraggingHandle ||
                _isDragHandleReady)) ||
        (nextRange != null &&
            nextRange.isCollapsed &&
            _isDragHandleReady &&
            !_isDraggingHandle)) {
      _hideMagnifier();
      _resetDragHandleState();
    }

    if (!widget.showToolbar ||
        !widget.terminalView.isSelectionToolbarShown ||
        nextRange == null ||
        nextRange.isCollapsed) {
      if (widget.showToolbar &&
          widget.terminalView.isSelectionToolbarShown &&
          (nextRange == null || nextRange.isCollapsed)) {
        widget.terminalView.hideSelectionToolbar();
      }
      return;
    }

    if (_isViewportScrolling) {
      return;
    }

    final Rect? rect = _selectionRectForRange(nextRange);
    if (rect != null) {
      widget.terminalView.showSelectionToolbar(rect);
    }
  }

  List<Widget> _buildSelectionHandles() {
    if (!_shouldShowHandles) {
      return const <Widget>[];
    }

    final BufferRangeLine range = _selectedRange!.normalized;
    final _SelectionGeometry? geometry = _selectionGeometry(range);
    if (geometry == null) {
      return const <Widget>[];
    }

    final TextDirection textDirection = Directionality.of(context);
    final TextSelectionHandleType startHandleType = _startHandleTypeFor(
      textDirection,
    );
    final TextSelectionHandleType endHandleType = _endHandleTypeFor(
      textDirection,
    );

    return <Widget>[
      _buildHandleWidget(
        geometry.startAnchor,
        startHandleType,
        _DragHandleType.start,
      ),
      _buildHandleWidget(
        geometry.endAnchor,
        endHandleType,
        _DragHandleType.end,
      ),
    ];
  }

  TextSelectionHandleType _startHandleTypeFor(TextDirection textDirection) {
    return textDirection == TextDirection.ltr
        ? TextSelectionHandleType.left
        : TextSelectionHandleType.right;
  }

  TextSelectionHandleType _endHandleTypeFor(TextDirection textDirection) {
    return textDirection == TextDirection.ltr
        ? TextSelectionHandleType.right
        : TextSelectionHandleType.left;
  }

  Widget _buildHandleWidget(
    Offset anchor,
    TextSelectionHandleType visualType,
    _DragHandleType dragType,
  ) {
    final Offset handleAnchor = _selectionControls.getHandleAnchor(
      visualType,
      renderTerminal.cellSize.height,
    );
    final Offset position = anchor - handleAnchor;

    return Positioned(
      left: position.dx,
      top: position.dy,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (PointerDownEvent event) {
          // A right click on a handle is still a right click on the selection.
          if (event.buttons != kPrimaryButton) return;
          _handleListenerPointer = event.pointer;
          _activeDragPointer = event.pointer;
          _beginHandleDrag(dragType);
          _updateHandleDragFromGlobal(event.position);
        },
        onPointerMove: (PointerMoveEvent event) {
          if (event.pointer != _handleListenerPointer) return;
          _updateHandleDragFromGlobal(event.position);
        },
        onPointerUp: (PointerUpEvent event) {
          if (event.pointer != _handleListenerPointer) return;
          _handleListenerPointer = null;
          _finishHandleDrag();
        },
        onPointerCancel: (PointerCancelEvent event) {
          if (event.pointer != _handleListenerPointer) return;
          _handleListenerPointer = null;
          _cancelActiveDrag();
        },
        child: _selectionControls.buildHandle(
          context,
          visualType,
          renderTerminal.cellSize.height,
          widget.showToolbar
              ? () {
                  final Rect? rect = _currentSelectionGlobalRect();
                  if (rect != null) {
                    widget.terminalView.showSelectionToolbar(rect);
                  }
                }
              : null,
        ),
      ),
    );
  }

  _SelectionGeometry? _selectionGeometry(BufferRangeLine range) {
    // Asked while building the handles, which can come before the viewport
    // has a render object at all; then there is nothing to place them against
    // yet, and the next frame asks again.
    final renderTerminal = terminalView.laidOutRenderTerminal;
    if (renderTerminal == null) return null;
    final BufferRangeLine normalized = range.normalized;
    final Size cellSize = renderTerminal.cellSize;
    final Offset startTopLeft = renderTerminal.getOffset(normalized.begin);
    final Offset startAnchor = startTopLeft + Offset(0, cellSize.height);

    final Offset endTopLeft = renderTerminal.getOffset(normalized.end);
    final Offset endBottomRight =
        endTopLeft + Offset(cellSize.width, cellSize.height);
    final Offset endAnchor = endBottomRight;

    return _SelectionGeometry(
      localRect: Rect.fromPoints(startTopLeft, endBottomRight),
      startAnchor: startAnchor,
      endAnchor: endAnchor,
    );
  }

  bool _selectionContains(BufferRangeLine range, CellOffset offset) {
    return range.normalized.contains(offset);
  }

  BufferRangeLine? _controllerRangeAsLine(BufferRange selection) {
    if (selection is BufferRangeLine) {
      return _inclusiveControllerRange(selection);
    }
    // Its corners as they were set, so that a click elsewhere still finds a
    // selection to drop and a shift-click grows it from the far corner.
    if (selection is BufferRangeBlock && !selection.isCollapsed) {
      final block = selection.normalized;
      return BufferRangeLine(block.begin, block.end);
    }
    if (selection.isCollapsed) {
      return BufferRangeLine(selection.begin, selection.begin);
    }
    return null;
  }

  BufferRangeLine _inclusiveControllerRange(BufferRangeLine range) {
    final BufferRangeLine normalized = range.normalized;
    if (normalized.isCollapsed) {
      return normalized;
    }
    final bool shouldAdjust;
    if (normalized.end.y == normalized.begin.y) {
      shouldAdjust = normalized.end.x >= normalized.begin.x;
    } else {
      shouldAdjust = normalized.end.x >= normalized.begin.x;
    }
    if (!shouldAdjust) {
      return normalized;
    }
    final CellOffset inclusiveEnd = _exclusiveToInclusive(normalized.end);
    return BufferRangeLine(normalized.begin, inclusiveEnd);
  }

  CellOffset _exclusiveToInclusive(CellOffset exclusiveEnd) {
    if (exclusiveEnd.x > 0) {
      return CellOffset(exclusiveEnd.x - 1, exclusiveEnd.y);
    }
    final int lastColumn = terminalView.widget.terminal.viewWidth - 1;
    final int previousRow = math.max(0, exclusiveEnd.y - 1);
    return CellOffset(lastColumn, previousRow);
  }

  /// The selection handle under [localPosition], or none.
  _DragHandleType _detectDragHandle(Offset localPosition) {
    final BufferRangeLine? range = _selectedRange;
    if (range == null || range.isCollapsed || _isBlockSelection) {
      return _DragHandleType.none;
    }

    final _SelectionGeometry? geometry = _selectionGeometry(range);
    if (geometry == null) {
      return _DragHandleType.none;
    }

    final TextDirection textDirection = Directionality.of(context);
    final TextSelectionHandleType startHandleType = _startHandleTypeFor(
      textDirection,
    );
    final TextSelectionHandleType endHandleType = _endHandleTypeFor(
      textDirection,
    );
    final double lineHeight = renderTerminal.cellSize.height;
    final Size handleSize = _selectionControls.getHandleSize(lineHeight);

    (_DragHandleType, double)? bestMatch;

    void considerHandle(
      _DragHandleType type,
      Offset anchor,
      TextSelectionHandleType visualType,
    ) {
      final Offset handleAnchor = _selectionControls.getHandleAnchor(
        visualType,
        lineHeight,
      );
      final Rect handleRect = Rect.fromLTWH(
        anchor.dx - handleAnchor.dx,
        anchor.dy - handleAnchor.dy,
        handleSize.width,
        handleSize.height,
      );
      // Out to the minimum touch target, as a text field's handles are. It
      // was 32 pixels on every side, three rows under the selection on a
      // phone, so a long press on the next lines took hold of a handle
      // instead of selecting what it was on.
      final Rect hitRect = Rect.fromCenter(
        center: handleRect.center,
        width: math.max(handleRect.width, kMinInteractiveDimension),
        height: math.max(handleRect.height, kMinInteractiveDimension),
      );

      if (!hitRect.contains(localPosition)) {
        return;
      }

      final Offset center = hitRect.center;
      final double dx = localPosition.dx - center.dx;
      final double dy = localPosition.dy - center.dy;
      final double distanceSquared = dx * dx + dy * dy;

      if (bestMatch == null || distanceSquared < bestMatch!.$2) {
        bestMatch = (type, distanceSquared);
      }
    }

    considerHandle(
      _DragHandleType.start,
      geometry.startAnchor,
      startHandleType,
    );
    considerHandle(_DragHandleType.end, geometry.endAnchor, endHandleType);

    return bestMatch?.$1 ?? _DragHandleType.none;
  }

  /// Whether [localPosition] is inside the selection or close enough to it
  /// to count as on it.
  bool _isNearSelection(Offset localPosition) {
    final BufferRangeLine? range = _selectedRange;
    if (range == null || range.isCollapsed) {
      return false;
    }

    final cellOffset = renderTerminal.getCellOffset(localPosition);

    if (_selectionContains(range, cellOffset)) {
      return true;
    }

    final _SelectionGeometry? geometry = _selectionGeometry(range);
    if (geometry == null) {
      return false;
    }

    final Rect expandedRect = geometry.localRect.inflate(_selectionTolerance);
    return expandedRect.contains(localPosition);
  }

  /// Whether this is the same tap as the last one arriving twice.
  bool _isDuplicateTap(Offset position) {
    final now = DateTime.now();
    if (_lastTapTime != null && _lastTapPosition != null) {
      final timeDiff = now.difference(_lastTapTime!);
      final positionDiff = (position - _lastTapPosition!).distance;

      if (timeDiff < _tapTolerance && positionDiff < 10.0) {
        return true;
      }
    }

    _lastTapTime = now;
    _lastTapPosition = position;
    return false;
  }

  /// Every pointer going down, before the arena has decided anything.
  ///
  /// [GestureDetector.onTapDown] is not that. A tap recogniser reports one
  /// only when it wins the arena or when [kPressTimeout] passes, and a press
  /// that turns straight into a drag gives it neither: the drag takes the
  /// arena first. Anything hung off `onTapDown` therefore does not happen at
  /// all unless the pointer is held still for a moment first, which is how
  /// dragging a selection out came to need a pause before it would start,
  /// and how the second click of a double click went uncounted when the
  /// drag began on it.
  void _onPointerDown(PointerDownEvent event) {
    _activePointers.add(event.pointer);
    if (_reportsPress(event)) {
      terminalView.stopAutoScroll();
      _hideMagnifier();
      _reportedPointer = event.pointer;
      _gestureIsReported = true;
      _cancelPendingTapDown();
      if (_selectedRange != null) {
        _clearSelection();
      }
      _reportedButtons = 0;
      _reportPointer(event);
      // Focus, which the press would have given had it stayed here.
      widget.onTapDown?.call(
        TapDownDetails(
          globalPosition: event.position,
          localPosition: renderTerminal.globalToLocal(event.position),
          kind: event.kind,
        ),
      );
      return;
    }
    _beginLocalGesture();
    if (_gestureIsReported) return;

    _lastPointerDownKind = event.kind;
    _lastPointerDownPosition = renderTerminal.globalToLocal(event.position);
    _lastPointerDownPointer = event.pointer;
    if (_activePointers.length == 1) {
      _tapChangedSelection = false;
    }
    if (_primaryDownPointer == null &&
        (event.buttons == 0 || (event.buttons & kPrimaryButton) != 0)) {
      _primaryDownPointer = event.pointer;
    }

    // Per gesture, and this is a new one. Set at the end of the last drag for
    // a tap-up that only arrives if the tap recogniser won.
    _suppressNextTapUp = false;

    final tapCount = _countTap(_lastPointerDownPosition!);
    _pointerDownHandle =
        _activePointers.length == 1 &&
            tapCount <= 1 &&
            _selectedRange != null &&
            !_selectedRange!.isCollapsed
        ? _detectDragHandle(_lastPointerDownPosition!)
        : _DragHandleType.none;
  }

  /// Whether a mouse event at [event] goes to the program: a mouse mode is
  /// on, shift is not held, and the pointer is on the screen and not on the
  /// selection. Touch is reported by the tap path instead.
  bool _reportsPointerAt(PointerEvent event) {
    if (event.kind != PointerDeviceKind.mouse ||
        !_shouldSendTapEvent ||
        terminalView.widget.terminal.mouseMode == MouseMode.none ||
        HardwareKeyboard.instance.isShiftPressed) {
      return false;
    }
    final local = renderTerminal.globalToLocal(event.position);
    return renderTerminal.getScreenCellOffset(local).y >= 0 &&
        !_isNearSelection(local);
  }

  bool _reportsPress(PointerDownEvent event) =>
      _reportedPointer == null && _reportsPointerAt(event);

  void _onPointerUp(PointerUpEvent event) {
    _activePointers.remove(event.pointer);
    if (event.pointer == _primaryDownPointer) {
      _primaryDownPointer = null;
    }
    _onReportedPointerEvent(event);
    // If the handle widget unmounted mid-drag (for example when the selection
    // collapsed to one cell), its own Listener never sees pointer-up.
    if (event.pointer == _handleListenerPointer) {
      _handleListenerPointer = null;
      _finishHandleDrag();
    }
    if (event.pointer == _activeDragPointer || _activePointers.isEmpty) {
      terminalView.stopAutoScroll();
      _hideMagnifier();
      if (event.pointer == _activeDragPointer) {
        _activeDragPointer = null;
      }
    }
    if (_activePointers.isEmpty) {
      if (!_isMouseSelectionInProgress) {
        _resetMouseSelectionState();
      }
      _lastPointerDownPosition = null;
      _lastPointerDownPointer = null;
      _primaryDownPointer = null;
      _pointerDownHandle = _DragHandleType.none;
    }
  }

  void _onPointerCancel(PointerCancelEvent event) {
    _activePointers.remove(event.pointer);
    if (event.pointer == _primaryDownPointer) {
      _primaryDownPointer = null;
    }
    _onReportedPointerEvent(event);
    if (event.pointer == _handleListenerPointer) {
      _handleListenerPointer = null;
    }
    if (event.pointer == _activeDragPointer || _activePointers.isEmpty) {
      _cancelActiveDrag();
    }
    if (_activePointers.isEmpty) {
      _lastPointerDownPosition = null;
      _lastPointerDownPointer = null;
      _primaryDownPointer = null;
      _pointerDownHandle = _DragHandleType.none;
    }
  }

  /// Tears down any selection or handle drag interrupted before its normal end
  /// callback could run (for example a [PointerCancelEvent] on an already
  /// accepted long press, which Flutter's recognizer drops without firing
  /// [onLongPressEnd] or [onLongPressCancel]).
  void _cancelActiveDrag() {
    terminalView.stopAutoScroll();
    _hideMagnifier();
    _activeDragPointer = null;
    _handleListenerPointer = null;
    _longPressInitialCellOffset = null;
    _resetDragHandleState();
    _resetMouseSelectionState();
  }

  void _onReportedPointerEvent(PointerEvent event) {
    if (event.pointer != _reportedPointer) return;
    _reportPointer(event);
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      _reportedPointer = null;
    }
  }

  void _onPointerHover(PointerHoverEvent event) {
    if (terminalView.widget.terminal.mouseMode != MouseMode.upDownScrollMove ||
        !widget.terminalController.shouldSendPointerInput(PointerInput.move) ||
        !_reportsPointerAt(event)) {
      return;
    }
    _reportedButtons = 0;
    _reportPointer(event);
  }

  static const _reportedButtonBits = <(int, TerminalMouseButton)>[
    (kPrimaryMouseButton, TerminalMouseButton.left),
    (kMiddleMouseButton, TerminalMouseButton.middle),
    (kSecondaryMouseButton, TerminalMouseButton.right),
  ];

  /// Tells the program what changed since the last event of this pointer:
  /// each button that went down or up, then, if none did, a move to another
  /// cell, which the program's mouse mode decides whether to report.
  void _reportPointer(PointerEvent event) {
    final terminal = terminalView.widget.terminal;
    final local = renderTerminal.globalToLocal(event.position);
    final buttons = event is PointerUpEvent || event is PointerCancelEvent
        ? 0
        : event.buttons;
    // Kept on the screen: a drag that leaves it still ends somewhere the
    // program can be told about, release included.
    final screen = renderTerminal.getScreenCellOffset(local);
    final cell = CellOffset(
      screen.x,
      screen.y.clamp(0, terminal.viewHeight - 1),
    );
    final keyboard = HardwareKeyboard.instance;
    final modifiers = TerminalMouseModifiers(
      shift: keyboard.isShiftPressed,
      alt: keyboard.isAltPressed,
      ctrl: keyboard.isControlPressed,
    );

    if (buttons != _reportedButtons) {
      for (final (bit, button) in _reportedButtonBits) {
        final wasDown = _reportedButtons & bit != 0;
        final isDown = buttons & bit != 0;
        if (wasDown != isDown) {
          terminal.mouseInput(
            button,
            isDown
                ? TerminalMouseButtonState.down
                : TerminalMouseButtonState.up,
            cell,
            modifiers: modifiers,
          );
        }
      }
      _reportedButtons = buttons;
      _lastReportedCell = cell;
      return;
    }

    if (cell == _lastReportedCell) {
      return;
    }
    _lastReportedCell = cell;

    final held = _reportedButtonBits
        .where((entry) => buttons & entry.$1 != 0)
        .map((entry) => entry.$2)
        .firstOrNull;
    if (held != null &&
        !widget.terminalController.shouldSendPointerInput(PointerInput.drag)) {
      return;
    }
    terminal.mouseInput(
      held ?? TerminalMouseButton.none,
      TerminalMouseButtonState.motion,
      cell,
      modifiers: modifiers,
    );
  }

  /// Counts this pointer-down into the run of taps at the same place, and
  /// returns how many that makes. A run is broken by moving too far or by
  /// waiting too long, and stops counting up at three, which is the most any
  /// of them means something.
  int _countTap(Offset position) {
    final last = _lastTapDownPosition;
    if (last == null || (position - last).distance > kDoubleTapSlop) {
      _consecutiveTapCount = 1;
    } else if (_consecutiveTapCount < 3) {
      _consecutiveTapCount++;
    }

    _lastTapDownPosition = position;

    // Restarted on every tap, so the timeout runs from the last one rather
    // than from the first: a slow but steady run of clicks is still a run.
    _tapCountResetTimer?.cancel();
    _tapCountResetTimer = Timer(kDoubleTapTimeout, _resetTapCount);

    return _consecutiveTapCount;
  }

  void _resetTapCount() {
    _tapCountResetTimer?.cancel();
    _tapCountResetTimer = null;
    _consecutiveTapCount = 0;
    _lastTapDownPosition = null;
  }

  static _SelectionGranularity _granularityForTapCount(int count) {
    switch (count) {
      case 1:
        return _SelectionGranularity.character;
      case 2:
        return _SelectionGranularity.word;
      default:
        return _SelectionGranularity.line;
    }
  }

  /// The selection from [base] to [current], grown at both ends to whole
  /// words or whole lines when that is what the drag is taking.
  ///
  /// Both ends grow, not just the moving one: a drag that started inside a
  /// word and ran left has that first word in it, and losing it as soon as
  /// the pointer passes the word's start is the thing this avoids.
  BufferRangeLine _rangeFor(CellOffset base, CellOffset current) {
    final plain = current.isBefore(base)
        ? BufferRangeLine(current, base)
        : BufferRangeLine(base, current);

    switch (_granularity) {
      case _SelectionGranularity.character:
        return plain;
      case _SelectionGranularity.word:
        final begin = renderTerminal.wordBoundaryAt(plain.begin);
        final end = renderTerminal.wordBoundaryAt(plain.end);
        if (begin == null && end == null) return plain;
        return (begin ?? plain).merge(end ?? plain);
      case _SelectionGranularity.line:
        return renderTerminal
            .lineBoundaryAt(plain.begin)
            .merge(renderTerminal.lineBoundaryAt(plain.end));
    }
  }

  /// Grows the selection to [target], keeping whichever of its ends is
  /// further away. This is shift-click: the end that moves is the near one,
  /// so the text between the anchor and the pointer is what ends up selected
  /// however the two are ordered.
  void _extendSelectionTo(CellOffset target) {
    final range = _selectedRange?.normalized;
    if (range == null) {
      return;
    }

    final CellOffset anchor;
    if (_blockSelection) {
      // A rectangle keeps the corner across from the pointer, along each
      // side on its own.
      final begin = range.begin;
      final end = range.end;
      anchor = CellOffset(
        target.x * 2 < begin.x + end.x ? end.x : begin.x,
        target.y * 2 < begin.y + end.y ? end.y : begin.y,
      );
    } else {
      anchor = target.isBefore(range.begin)
          ? _exclusiveSelectionEnd
          : range.begin;
    }
    _mouseSelectionBase = anchor;
    _isMouseSelectionInProgress = true;
    _activeDragPointer = _lastPointerDownPointer;
    _applySelection(_rangeFor(anchor, target));
  }

  /// Puts the loupe over [localPosition], or moves it there if it is already
  /// up. Does nothing on a platform that has no loupe.
  void _showMagnifier(Offset localPosition) {
    if (!mounted) {
      return;
    }

    final cellSize = renderTerminal.cellSize;
    final cell = renderTerminal.getCellOffset(localPosition);
    final cellTopLeft = renderTerminal.localToGlobal(
      renderTerminal.getOffset(cell),
    );
    final viewTopLeft = renderTerminal.localToGlobal(Offset.zero);
    final viewSize = renderTerminal.size;

    _magnifierInfo.value = MagnifierInfo(
      globalGesturePosition: renderTerminal.localToGlobal(localPosition),
      // The cell being pointed at stands in for the caret: it is the thing
      // the loupe is meant to centre on and what the finger is covering.
      caretRect: cellTopLeft & cellSize,
      fieldBounds: viewTopLeft & viewSize,
      currentLineBoundaries: Rect.fromLTWH(
        viewTopLeft.dx,
        cellTopLeft.dy,
        viewSize.width,
        cellSize.height,
      ),
    );

    if (_magnifierController.shown) {
      return;
    }

    const builder = _magnifierBuilder;

    // Asked before the overlay is put up rather than inside it: a platform
    // with no loupe answers null, and an overlay holding nothing would still
    // be an overlay, taking the pointer and outliving the gesture.
    if (builder(context, _magnifierController, _magnifierInfo) == null) {
      return;
    }

    _magnifierController.show(
      context: context,
      builder: (BuildContext context) {
        return builder(context, _magnifierController, _magnifierInfo)!;
      },
    );
  }

  /// [TextMagnifier.adaptiveMagnifierConfiguration] without its Cupertino
  /// loupe on iOS.
  static Widget? _magnifierBuilder(
    BuildContext context,
    MagnifierController controller,
    ValueNotifier<MagnifierInfo> magnifierInfo,
  ) {
    return switch (defaultTargetPlatform) {
      TargetPlatform.android ||
      TargetPlatform.iOS => TextMagnifier(magnifierInfo: magnifierInfo),
      TargetPlatform.fuchsia ||
      TargetPlatform.linux ||
      TargetPlatform.macOS ||
      TargetPlatform.windows => null,
    };
  }

  void _hideMagnifier() {
    if (_magnifierController.shown) {
      _magnifierController.hide();
    }
  }

  bool _isPointerKindMouse(PointerDeviceKind? kind) {
    return kind == PointerDeviceKind.mouse ||
        kind == PointerDeviceKind.trackpad ||
        kind == PointerDeviceKind.stylus ||
        kind == PointerDeviceKind.invertedStylus;
  }

  void _tapDown(
    GestureTapDownCallback? callback,
    TapDownDetails details,
    TerminalMouseButton button,
  ) {
    // A mouse is reported by [_reportPointer], from the pointer itself; a
    // touch when it is lifted, by [_tapUp].
    if (details.kind != PointerDeviceKind.mouse &&
        _shouldSendTapEvent &&
        !_isNearSelection(details.localPosition)) {
      _tapPresses[button] = details.localPosition;
    }
    callback?.call(details);
  }

  void _tapUp(
    GestureTapUpCallback? callback,
    TapUpDetails details,
    TerminalMouseButton button, {
    bool forceCallback = false,
  }) {
    var handled = false;
    final press = _tapPresses.remove(button);
    // Taken back if the terminal stopped taking input while the finger was
    // down: the program is told of both halves of a click or of neither.
    if (press != null &&
        _shouldSendTapEvent &&
        renderTerminal.mouseEvent(
          button,
          TerminalMouseButtonState.down,
          press,
        )) {
      handled = renderTerminal.mouseEvent(
        button,
        TerminalMouseButtonState.up,
        details.localPosition,
      );
    }
    if (!handled || forceCallback) {
      callback?.call(details);
    }
  }

  bool _handleMouseSelectionUpdate(Offset localPosition) {
    if (!_isMouseDeviceDown ||
        !_isPointerKindMouse(_mousePointerKind) ||
        _isDraggingHandle ||
        _isDragHandleReady) {
      return false;
    }

    final base = _mouseSelectionBase;
    if (base == null) {
      return false;
    }

    final current = renderTerminal.getCellOffset(localPosition);
    _mouseSelectionLastPosition = localPosition;

    if (!_isMouseSelectionInProgress) {
      if (current == base) {
        return false;
      }

      _isMouseSelectionInProgress = true;
      _activeDragPointer = _lastPointerDownPointer;
      _cancelPendingTapDown();
      _longPressInitialCellOffset = null;
      _resetDragHandleState();

      if (widget.showToolbar) {
        widget.terminalView.hideSelectionToolbar();
      }
    }

    _applySelection(_rangeFor(base, current));

    terminalView.updateAutoScroll(
      localPosition,
      onTick: () {
        if (!_handleMouseSelectionUpdate(localPosition)) {
          terminalView.stopAutoScroll();
        }
      },
    );

    return true;
  }

  void _dispatchMouseTapUpIfNeeded() {
    if (!_mouseTapDownDispatched) {
      return;
    }

    Offset localPosition;

    if (_mouseSelectionLastPosition != null) {
      localPosition = _mouseSelectionLastPosition!;
    } else if (_mouseSelectionBase != null) {
      final baseOffset = renderTerminal.getOffset(_mouseSelectionBase!);
      localPosition =
          baseOffset +
          Offset(
            renderTerminal.cellSize.width / 2,
            renderTerminal.cellSize.height / 2,
          );
    } else {
      localPosition = Offset.zero;
    }

    final globalPosition = renderTerminal.localToGlobal(localPosition);

    final details = TapUpDetails(
      kind: _mousePointerKind ?? PointerDeviceKind.mouse,
      localPosition: localPosition,
      globalPosition: globalPosition,
    );

    _tapUp(
      widget.onTapUp,
      details,
      TerminalMouseButton.left,
      forceCallback: true,
    );

    _mouseTapDownDispatched = false;
  }

  void _finishMouseSelection() {
    terminalView.stopAutoScroll();
    if (!_isMouseSelectionInProgress) {
      _resetMouseSelectionState();
      return;
    }

    _cancelPendingTapDown();

    final hasSelection = _selectedRange != null && !_selectedRange!.isCollapsed;

    if (widget.showToolbar && hasSelection) {
      final Rect? rect = _currentSelectionGlobalRect();
      if (rect != null) {
        widget.terminalView.showSelectionToolbar(rect);
      }
    }

    _dispatchMouseTapUpIfNeeded();
    _resetMouseSelectionState();
    _suppressNextTapUp = true;
  }

  void _resetMouseSelectionState() {
    if (_isMouseSelectionInProgress) {
      terminalView.stopAutoScroll();
    }
    _isMouseDeviceDown = false;
    _blockSelection = false;
    _isMouseSelectionInProgress = false;
    _mouseSelectionBase = null;
    _mousePointerKind = null;
    _mouseTapDownDispatched = false;
    _mouseSelectionLastPosition = null;
  }

  void onTapUp(TapUpDetails details) {
    if (_suppressNextTapUp) {
      _suppressNextTapUp = false;
      _resetMouseSelectionState();
      return;
    }

    if (_isMouseSelectionInProgress) {
      _finishMouseSelection();
      return;
    }

    _resetMouseSelectionState();

    // A tap-down still being held back has run out of reasons to wait.
    if (_pendingTapDownDetails != null) {
      _executePendingTapDown();
    }
    _cancelPendingTapDown();

    // The same tap arriving twice.
    if (_isDuplicateTap(details.localPosition)) {
      return;
    }

    // A handle was taken hold of but never dragged.
    if (_isDragHandleReady && !_isDraggingHandle) {
      _resetDragHandleState();
    }

    // Reported here and only here: the view's own callback reports nothing.
    _tapUp(
      widget.onTapUp,
      details,
      TerminalMouseButton.left,
      forceCallback: true,
    );

    // The tap that made this selection is still going up. Clearing here would
    // undo what the same gesture just did, which is what a registered double
    // tap used to hide by swallowing the second tap.
    if (_tapChangedSelection) {
      return;
    }

    if (_selectedRange != null) {
      final dragHandle = _detectDragHandle(details.localPosition);
      if (dragHandle != _DragHandleType.none) {
        // On a handle. Leave the selection alone and wait for the drag.
        return;
      }

      // A click anywhere else drops the selection, inside it or out.
      _clearSelection();
    } else if (widget.showToolbar &&
        widget.terminalView.isSelectionToolbarShown) {
      // The menu a long press on nothing put up.
      widget.terminalView.hideSelectionToolbar();
    }
  }

  void onTapDown(TapDownDetails details) {
    if (_isDraggingHandle) {
      return;
    }
    _suppressNextTapUp = false;
    _tapChangedSelection = false;

    if (_isPointerKindMouse(details.kind)) {
      _isMouseDeviceDown = true;
      _blockSelection = HardwareKeyboard.instance.isAltPressed;
      _mousePointerKind = details.kind;
      _mouseSelectionBase = renderTerminal.getCellOffset(details.localPosition);
      _isMouseSelectionInProgress = false;
      _mouseSelectionLastPosition = details.localPosition;
      _mouseTapDownDispatched = false;
    } else {
      _resetMouseSelectionState();
    }

    // Already counted, by [_onPointerDown], for this same press.
    final tapCount = _consecutiveTapCount;
    final cellOffset = renderTerminal.getCellOffset(details.localPosition);

    final hasSelection = _selectedRange != null && !_selectedRange!.isCollapsed;

    // Shift held asks for a bigger selection rather than a new one, and says
    // so plainly enough to come before the handles: extending backwards means
    // clicking to the left of the selection, which is where its start handle
    // is, and no one holds shift to take hold of one.
    //
    // The granularity stays whatever the run that made the selection set, so
    // shift-clicking after a double click goes on taking whole words. That is
    // what a text field on this platform does, and an editor.
    if (HardwareKeyboard.instance.isShiftPressed && hasSelection) {
      _resetTapCount();
      _cancelPendingTapDown();
      _tapChangedSelection = true;
      // Grows the selection as the kind it already is.
      _blockSelection = _isBlockSelection;
      _extendSelectionTo(cellOffset);
      return;
    }

    // A handle takes the tap ahead of anything else — but only a tap that
    // begins a run. The second and third clicks of one land in the middle of
    // the selection the first made, which is where that selection's handles
    // now are, and reading those as a grab is what stopped a third click ever
    // arriving.
    if (tapCount <= 1 && hasSelection) {
      final dragHandle = _detectDragHandle(details.localPosition);
      if (dragHandle != _DragHandleType.none) {
        _resetTapCount();
        _prepareDragHandle(dragHandle);
        return;
      }
    }

    _granularity = _granularityForTapCount(tapCount);

    if (_granularity != _SelectionGranularity.character) {
      _tapChangedSelection = true;
      _cancelPendingTapDown();
      _resetDragHandleState();
      _selectAtGranularity(cellOffset, details.kind);
      return;
    }

    // Held back so that a long press or a drag beginning here is seen first.
    _cancelPendingTapDown();
    _pendingTapDownDetails = details;

    _tapDownTimer = Timer(_tapDownDelay, () {
      if (!_isDragHandleReady) {
        _executePendingTapDown();
      }
      _tapDownTimer = null;
    });
  }

  /// Selects the word or the line under [cellOffset], whichever the run of
  /// taps has reached.
  void _selectAtGranularity(CellOffset cellOffset, PointerDeviceKind? kind) {
    final BufferRangeLine? range;

    switch (_granularity) {
      case _SelectionGranularity.character:
        return;
      case _SelectionGranularity.word:
        // A word, whatever the pointer was. A second click is what asks for
        // the word under it, in a text field and in every other terminal; the
        // mouse used to get a single cell here, which is what one click
        // already gives.
        range = renderTerminal.selectWord(cellOffset);
      case _SelectionGranularity.line:
        range = renderTerminal.selectLine(cellOffset);
    }

    if (range != null) {
      _applySelection(range);
    }

    if (widget.showToolbar) {
      final Rect? selectionRect = _currentSelectionGlobalRect();
      if (selectionRect != null) {
        widget.terminalView.showSelectionToolbar(selectionRect);
      }
    }

    // Only where there is something to feel it: a mouse double click on a
    // desktop would buzz the phone-shaped part of the API for nothing.
    if (kind == PointerDeviceKind.touch) {
      HapticFeedback.lightImpact();
    }
  }

  /// Arms a handle drag: the tap landed on one, and a drag may follow.
  void _prepareDragHandle(_DragHandleType dragHandle) {
    if (_selectedRange == null) {
      return;
    }
    final BufferRangeLine range = _selectedRange!.normalized;
    _activeDragHandle = dragHandle;
    _isDragHandleReady = true;
    _dragHandleFixedPoint = dragHandle == _DragHandleType.start
        ? _exclusiveSelectionEnd
        : range.begin;

    // Confirms the handle was found, before anything has moved.
    HapticFeedback.lightImpact();
  }

  void _beginHandleDrag(_DragHandleType dragHandle) {
    if (_selectedRange == null) {
      return;
    }
    final BufferRangeLine range = _selectedRange!.normalized;
    _activeDragHandle = dragHandle;
    _dragHandleFixedPoint = dragHandle == _DragHandleType.start
        ? _exclusiveSelectionEnd
        : range.begin;
    _isDragHandleReady = false;
    _isDraggingHandle = true;
    _longPressInitialCellOffset = null;
    if (widget.showToolbar) {
      widget.terminalView.hideSelectionToolbar();
    }
    HapticFeedback.selectionClick();
  }

  void _updateHandleDragFromGlobal(Offset globalPosition) {
    if (_activeDragHandle == _DragHandleType.none) {
      return;
    }
    final Offset localPosition = renderTerminal.globalToLocal(globalPosition);
    _handleDragUpdate(localPosition);
  }

  void _finishHandleDrag() {
    terminalView.stopAutoScroll();
    _hideMagnifier();
    if (_activeDragHandle == _DragHandleType.none) {
      return;
    }
    if (widget.showToolbar) {
      final Rect? rect = _currentSelectionGlobalRect();
      if (rect != null) {
        widget.terminalView.showSelectionToolbar(rect);
      }
    }
    _resetDragHandleState();
  }

  void _onViewportChanged() {
    if (!mounted) {
      return;
    }
    if (_selectedRange == null || _selectedRange!.isCollapsed) {
      if (widget.showToolbar && widget.terminalView.isSelectionToolbarShown) {
        widget.terminalView.hideSelectionToolbar();
      }
      return;
    }

    setState(() {});

    if (widget.showToolbar &&
        widget.terminalView.isSelectionToolbarShown &&
        !_isViewportScrolling) {
      final Rect? rect = _currentSelectionGlobalRect();
      if (rect != null) {
        widget.terminalView.showSelectionToolbar(rect);
      }
    }
  }

  void _handleScrollChange() {
    if (_scrollUpdateScheduled || !mounted) {
      return;
    }
    if (_scrollActivityNotifier == null) {
      _ensureScrollActivityBinding();
    }
    _scrollUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        _scrollUpdateScheduled = false;
        return;
      }
      _scrollUpdateScheduled = false;
      _onViewportChanged();
    });
  }

  void _attachScrollController(ScrollController? controller) {
    if (controller == null || controller == _attachedScrollController) {
      return;
    }
    controller.addListener(_handleScrollChange);
    _attachedScrollController = controller;
    _ensureScrollActivityBinding();
  }

  void _detachScrollController(ScrollController? controller) {
    if (controller == null) {
      return;
    }
    controller.removeListener(_handleScrollChange);
    if (_attachedScrollController == controller) {
      _scrollActivityNotifier?.removeListener(_handleScrollActivityChanged);
      _scrollActivityNotifier = null;
      _attachedScrollController = null;
    }
  }

  void _ensureScrollActivityBinding() {
    final controller = _attachedScrollController;
    if (controller == null) {
      return;
    }
    if (!controller.hasClients) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _attachedScrollController != controller) {
          return;
        }
        _ensureScrollActivityBinding();
      });
      return;
    }

    final ValueListenable<bool> notifier =
        controller.position.isScrollingNotifier;
    if (identical(_scrollActivityNotifier, notifier)) {
      return;
    }
    _scrollActivityNotifier?.removeListener(_handleScrollActivityChanged);
    _scrollActivityNotifier = notifier;
    _scrollActivityNotifier!.addListener(_handleScrollActivityChanged);
    _handleScrollActivityChanged();
  }

  void _handleScrollActivityChanged() {
    if (!mounted) {
      return;
    }
    if (_isViewportScrolling) {
      if (widget.showToolbar && widget.terminalView.isSelectionToolbarShown) {
        widget.terminalView.hideSelectionToolbar();
      }
      return;
    }

    if (!widget.showToolbar ||
        _selectedRange == null ||
        _selectedRange!.isCollapsed ||
        !widget.terminalView.isSelectionToolbarShown) {
      return;
    }

    final Rect? rect = _currentSelectionGlobalRect();
    if (rect != null) {
      widget.terminalView.showSelectionToolbar(rect);
    }
  }

  void _applySelection(BufferRangeLine range) {
    final BufferRangeLine normalized = range.normalized;
    if (normalized.isCollapsed) {
      renderTerminal.selectCharacters(normalized.begin);
    } else if (_blockSelection && _isMouseDeviceDown) {
      final a = normalized.begin;
      final b = normalized.end;
      renderTerminal.selectBufferRange(
        BufferRangeBlock(
          CellOffset(math.min(a.x, b.x), a.y),
          CellOffset(math.max(a.x, b.x), b.y),
        ),
        mode: SelectionMode.block,
      );
    } else {
      renderTerminal.selectBufferRange(normalized, mode: SelectionMode.line);
    }

    _syncSelectionFromController();
  }

  /// Forgets any handle drag, armed or under way.
  void _resetDragHandleState() {
    terminalView.stopAutoScroll();
    _activeDragHandle = _DragHandleType.none;
    _isDragHandleReady = false;
    _dragHandleFixedPoint = null;
    _isDraggingHandle = false;
    _handleListenerPointer = null;
  }

  /// Anchors a mouse selection that [onTapDown] never got to anchor.
  ///
  /// The anchor is where the button went down, not where the drag was
  /// recognised: by then the pointer has already moved past the slop, and
  /// starting there would drop the first character or two of every selection
  /// dragged out in one motion.
  void _anchorMouseSelectionIfNeeded() {
    if (_isMouseDeviceDown || _isDraggingHandle || _isDragHandleReady) {
      return;
    }

    final position = _lastPointerDownPosition;
    if (position == null || !_isPointerKindMouse(_lastPointerDownKind)) {
      return;
    }

    _isMouseDeviceDown = true;
    _blockSelection = HardwareKeyboard.instance.isAltPressed;
    _mousePointerKind = _lastPointerDownKind;
    _mouseSelectionBase = renderTerminal.getCellOffset(position);
    _isMouseSelectionInProgress = false;
    _mouseSelectionLastPosition = position;
    _mouseTapDownDispatched = false;

    // From the run this press belongs to, which [_onPointerDown] counted even
    // though no tap came of it. Dragging off the second click of a double
    // click goes on taking whole words.
    _granularity = _granularityForTapCount(_consecutiveTapCount);
  }

  void onScaleStart(ScaleStartDetails details) {
    // Whatever this turns out to be, it is not the click being held back.
    _cancelPendingTapDown();
    _tapPresses.clear();
    _twoFingerTouch =
        details.kind == PointerDeviceKind.touch ||
        details.kind == PointerDeviceKind.stylus;

    if (details.pointerCount == 1) {
      // Already dragging via the handle widget's own Listener: do not let
      // ScaleGestureRecognizer overwrite or reset the active handle drag when
      // the first move jumps past the handle's hit box.
      if (_isDraggingHandle && _activeDragHandle != _DragHandleType.none) {
        return;
      }

      // Already armed by the tap that landed on the handle.
      if (_isDragHandleReady && _activeDragHandle != _DragHandleType.none) {
        _resetMouseSelectionState();
        _isDraggingHandle = true;
        _activeDragPointer = _lastPointerDownPointer;
        _longPressInitialCellOffset = null;
        if (widget.showToolbar) {
          widget.terminalView.hideSelectionToolbar();
        }

        // The drag is under way.
        HapticFeedback.selectionClick();
        return;
      }

      // A single-pointer drag that began on a handle without onTapDown arming
      // it first. Reuse the handle captured at pointer-down (before slop moved
      // the focal point off it, and never for a double/triple click that just
      // created a selection under this press).
      if (_pointerDownHandle != _DragHandleType.none &&
          !_tapChangedSelection &&
          _selectedRange != null &&
          !_selectedRange!.isCollapsed) {
        _resetMouseSelectionState();
        _activeDragHandle = _pointerDownHandle;
        _isDraggingHandle = true;
        _activeDragPointer = _lastPointerDownPointer;
        final BufferRangeLine range = _selectedRange!.normalized;
        _dragHandleFixedPoint = _activeDragHandle == _DragHandleType.start
            ? _exclusiveSelectionEnd
            : range.begin;
        _longPressInitialCellOffset = null;
        if (widget.showToolbar) {
          widget.terminalView.hideSelectionToolbar();
        }

        // The drag is under way.
        HapticFeedback.selectionClick();
        return;
      }

      _anchorMouseSelectionIfNeeded();
    }

    // Not a single-pointer handle drag, so a pinch, two-finger scroll, or drag
    // on the background.
    _hideMagnifier();
    _resetDragHandleState();

    // Away from the selection, which drops it.
    if (details.pointerCount == 1 &&
        _selectedRange != null &&
        !_isNearSelection(details.localFocalPoint)) {
      _clearSelection();
    }

    _longPressInitialCellOffset = null;
    _originTextSize = terminalView.textSizeNoti.value;
    // A finger added or lifted starts the gesture again.
    _twoFinger = _TwoFingerGesture.undecided;
    _twoFingerTravel = 0;
    _twoFingerLines.reset();
  }

  void onScaleUpdate(ScaleUpdateDetails details) {
    if (details.pointerCount == 1 &&
        _activeDragHandle != _DragHandleType.none &&
        (_isDraggingHandle || _isDragHandleReady)) {
      // Moving a handle.
      if (!_isDraggingHandle) {
        // Armed, and now moving.
        _isDraggingHandle = true;
        HapticFeedback.selectionClick();
      }
      _handleDragUpdate(details.localFocalPoint);
    } else if (details.pointerCount == 1 &&
        _handleMouseSelectionUpdate(details.localFocalPoint)) {
      return;
    } else if (details.pointerCount == 2 &&
        !_isDraggingHandle &&
        !_isDragHandleReady) {
      _handleTwoFingerUpdate(details);
    }
  }

  /// How far two fingers move together, or apart, before the gesture is
  /// taken for a drag or a pinch.
  static const _twoFingerDragSlop = 18.0;
  static const _twoFingerPinchSlop = 0.08;

  /// Two fingers: a pinch is the font size, a drag the scrollback.
  void _handleTwoFingerUpdate(ScaleUpdateDetails details) {
    if (!_twoFingerTouch) {
      _handleZoomUpdate(details);
      return;
    }
    if (_twoFinger == _TwoFingerGesture.undecided) {
      _twoFingerTravel += details.focalPointDelta.dy;
      if ((details.scale - 1).abs() >= _twoFingerPinchSlop) {
        _twoFinger = _TwoFingerGesture.pinch;
        // The size grows from here, not by the spread it took to decide.
        _originTextSize =
            terminalView.textSizeNoti.value / math.pow(details.scale, 0.3);
      } else if (_twoFingerTravel.abs() >= _twoFingerDragSlop &&
          // Where the program does not take the scroll, the scrollable has
          // the drag, and this one stays a pinch to be.
          terminalWantsScroll(terminalView.widget.terminal)) {
        _twoFinger = _TwoFingerGesture.drag;
        _scrollScrollbackBy(_twoFingerTravel);
        return;
      }
    }
    switch (_twoFinger) {
      case _TwoFingerGesture.pinch:
        _handleZoomUpdate(details);
      case _TwoFingerGesture.drag:
        _scrollScrollbackBy(details.focalPointDelta.dy);
      case _TwoFingerGesture.undecided:
        break;
    }
  }

  /// Moves the scrollback with fingers that moved [dy], when the program in
  /// the terminal has the one-finger drag for itself: the scrollable does not
  /// scroll then, and this is the way left to the history above it. The
  /// alternate screen has none, so there the drag is the program's scroll, as
  /// one finger's is.
  void _scrollScrollbackBy(double dy) {
    final terminal = terminalView.widget.terminal;
    if (!terminalWantsScroll(terminal)) return;
    if (terminal.isUsingAltBuffer) {
      if (terminalView.widget.readOnly) return;
      // Three lines of travel a line, as one finger.
      final lines = _twoFingerLines.add(-dy, renderTerminal.lineHeight * 3);
      final position = renderTerminal.getScreenCellOffset(
        _lastPointerDownPosition ?? Offset.zero,
      );
      for (var i = 0; i < lines.abs(); i++) {
        sendTerminalScroll(
          terminal,
          up: lines < 0,
          position: position,
          simulateScroll: terminalView.widget.simulateScroll,
        );
      }
      return;
    }
    final controller = widget.scrollController;
    if (controller == null || !controller.hasClients) return;
    final position = controller.position;
    position.jumpTo(
      (position.pixels - dy).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      ),
    );
  }

  void onScaleEnd(ScaleEndDetails details) {
    terminalView.stopAutoScroll();
    _hideMagnifier();
    if (_isMouseSelectionInProgress) {
      _finishMouseSelection();
    } else if (_activeDragHandle != _DragHandleType.none && _isDraggingHandle) {
      // A handle was let go of.
      HapticFeedback.selectionClick();
      if (widget.showToolbar) {
        final Rect? rect = _currentSelectionGlobalRect();
        if (rect != null) {
          widget.terminalView.showSelectionToolbar(rect);
        }
      }
    } else if (!_isDraggingHandle && !_isDragHandleReady) {
      // A pinch ended; the size it reached is the one to grow from next.
      _originTextSize = terminalView.textSizeNoti.value;
    }

    _resetDragHandleState();
  }

  void _handleDragUpdate(Offset localPosition) {
    if (_dragHandleFixedPoint == null) {
      terminalView.stopAutoScroll();
      return;
    }

    // Ahead of the did-anything-change test below. The loupe and auto-scroll
    // follow the finger rather than the cell, so moving out of the edge band
    // while still on the same row still stops auto-scroll.
    _showMagnifier(localPosition);
    terminalView.updateAutoScroll(
      localPosition,
      onTick: () => _handleDragUpdate(localPosition),
    );

    final currentCellOffset = renderTerminal.getCellOffset(localPosition);

    // Still on the cell it was already on.
    final currentHandleEnd = _activeDragHandle == _DragHandleType.start
        ? _selectedRange?.begin
        : _selectedRange?.end;
    if (currentCellOffset == currentHandleEnd) {
      return;
    }

    // Which handle is being held makes no difference to the range: it runs
    // from the fixed end to the pointer either way.
    final isBefore = currentCellOffset.isBefore(_dragHandleFixedPoint!);
    final newStart = isBefore ? currentCellOffset : _dragHandleFixedPoint!;
    final newEnd = isBefore ? _dragHandleFixedPoint! : currentCellOffset;

    final draggingStart = _activeDragHandle == _DragHandleType.start;
    if (draggingStart && currentCellOffset.isAfter(_dragHandleFixedPoint!)) {
      _activeDragHandle = _DragHandleType.end;
      _dragHandleFixedPoint = newStart;
    } else if (!draggingStart && isBefore) {
      _activeDragHandle = _DragHandleType.start;
      _dragHandleFixedPoint = newEnd;
    }

    _applySelection(BufferRangeLine(newStart, newEnd));
  }

  void _handleZoomUpdate(ScaleUpdateDetails details) {
    // Two fingers moving apart or together, and nothing else.
    if (details.pointerCount != 2 || details.scale == 1.0) {
      return;
    }

    final scale = math.pow(details.scale, 0.3);
    final fontSize = _originTextSize * scale;

    // Outside this the terminal stops being readable.
    if (fontSize >= 7 && fontSize <= 17) {
      terminalView.textSizeNoti.value = fontSize;
    }
  }

  void _clearSelection() {
    if (_selectedRange != null) {
      setState(() {
        _selectedRange = null;
      });
    }
    renderTerminal.clearSelection();
    _resetDragHandleState();
    if (widget.showToolbar) {
      widget.terminalView.hideSelectionToolbar();
    }
  }

  void _onLongPressStart(LongPressStartDetails details) {
    // This is a long press, not the click being held back.
    _cancelPendingTapDown();
    _tapPresses.clear();

    // A handle is armed or already being dragged via its Listener, so a long
    // press starts nothing.
    if (_isDragHandleReady || _isDraggingHandle) {
      return;
    }

    if (_selectedRange != null && !_selectedRange!.isCollapsed) {
      // Outside it, so start again from here.
      if (!_isNearSelection(details.localPosition)) {
        _clearSelection();
      } else {
        // On it, which asks for its menu, on release.
        return;
      }
    }

    // Nothing is selected now, whether or not something was.
    _clearSelection();

    final longPressCellOffset = renderTerminal.getCellOffset(
      details.localPosition,
    );

    // Where a drag that grows out of this press starts from, and how much it
    // takes at a time. Set on both paths below: it used to be set only when
    // there was no word to select, so a long press that found one - which is
    // nearly all of them - could not be dragged at all. Dragging on from the
    // press is how a selection is made on a touch screen without going for a
    // handle, and it did nothing.
    _longPressInitialCellOffset = longPressCellOffset;
    _activeDragPointer = _primaryDownPointer ?? _lastPointerDownPointer;
    _granularity = _SelectionGranularity.word;

    final wordRange = renderTerminal.selectWord(longPressCellOffset);
    if (wordRange != null) {
      _applySelection(wordRange);
    } else {
      // No word here — a blank, or the edge. Take the one cell instead, and
      // let a drag from it go by the cell rather than by the word.
      _granularity = _SelectionGranularity.character;
      _applySelection(BufferRangeLine.collapsed(longPressCellOffset));
    }

    // The handles this selection just put on screen are untouched so far.
    _resetDragHandleState();

    // The press registered.
    HapticFeedback.lightImpact();
  }

  void _onLongPressMoveUpdate(LongPressMoveUpdateDetails details) {
    // A handle is being moved, and it has its own path for this.
    if (_isDragHandleReady || _isDraggingHandle) {
      return;
    }

    // Only a long press that started a selection of its own extends it.
    if (_longPressInitialCellOffset == null) {
      terminalView.stopAutoScroll();
      return;
    }

    // Before the did-anything-change test, as in [_handleDragUpdate].
    _showMagnifier(details.localPosition);
    terminalView.updateAutoScroll(
      details.localPosition,
      onTick: () => _onLongPressMoveUpdate(details),
    );

    final currentCellOffset = renderTerminal.getCellOffset(
      details.localPosition,
    );

    // Still on the cell it was already on.
    if (currentCellOffset == _longPressInitialCellOffset) {
      return;
    }

    // Whole words, since the press took one. The word it started on stays in
    // however far the finger travels, which is what stops the selection
    // collapsing the moment it moves back over its own start.
    _applySelection(_rangeFor(_longPressInitialCellOffset!, currentCellOffset));
  }

  void _onLongPressEnd(LongPressEndDetails details) {
    terminalView.stopAutoScroll();
    _hideMagnifier();
    _longPressInitialCellOffset = null;
    _resetMouseSelectionState();

    // The press that armed a handle became this long press, so the tap-up
    // that would disarm it never comes. Left armed, every long press after
    // this one returned at its first line, until a tap.
    if (_isDragHandleReady && !_isDraggingHandle) {
      _resetDragHandleState();
    }

    if (!widget.showToolbar) {
      return;
    }

    if (_selectedRange != null && !_selectedRange!.isCollapsed) {
      final Rect? selectionRect = _currentSelectionGlobalRect();
      if (selectionRect != null) {
        widget.terminalView.showSelectionToolbar(selectionRect);
      }
      return;
    }

    // Nothing here to select. A menu anyway, which is how a touch screen
    // pastes: a long press on an empty text field gives one too. A mouse has
    // a secondary click for that, and a held click is not asking for a menu.
    if (_isPointerKindMouse(_lastPointerDownKind)) {
      return;
    }
    final cell = renderTerminal.getCellOffset(details.localPosition);
    // The one cell the press took, which is nothing to copy.
    _clearSelection();
    widget.terminalView.showSelectionToolbar(_cellGlobalRect(cell));
  }

  Rect _cellGlobalRect(CellOffset cell) {
    final topLeft = renderTerminal.getOffset(cell);
    return Rect.fromPoints(
      renderTerminal.localToGlobal(topLeft),
      renderTerminal.localToGlobal(
        topLeft + renderTerminal.cellSize.bottomRight(Offset.zero),
      ),
    );
  }

  Rect? _selectionRectForRange(BufferRangeLine range) {
    final _SelectionGeometry? geometry = _selectionGeometry(range);
    if (geometry == null) {
      return null;
    }
    final Offset globalTopLeft = renderTerminal.localToGlobal(
      geometry.localRect.topLeft,
    );
    final Offset globalBottomRight = renderTerminal.localToGlobal(
      geometry.localRect.bottomRight,
    );
    return Rect.fromPoints(globalTopLeft, globalBottomRight);
  }

  Rect? _currentSelectionGlobalRect() {
    final range = _selectedRange;
    if (range == null || range.isCollapsed) {
      return null;
    }
    return _selectionRectForRange(range);
  }
}

class _SelectionGeometry {
  const _SelectionGeometry({
    required this.localRect,
    required this.startAnchor,
    required this.endAnchor,
  });

  final Rect localRect;
  final Offset startAnchor;
  final Offset endAnchor;
}

enum _TwoFingerGesture { undecided, pinch, drag }
