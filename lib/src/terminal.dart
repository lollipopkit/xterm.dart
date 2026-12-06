import 'dart:math' show max, min;

import 'package:xterm_plus/src/base/observable.dart';
import 'package:xterm_plus/src/core/buffer/buffer.dart';
import 'package:xterm_plus/src/core/buffer/cell_offset.dart';
import 'package:xterm_plus/src/core/buffer/line.dart';
import 'package:xterm_plus/src/core/color_scheme.dart';
import 'package:xterm_plus/src/core/cursor.dart';
import 'package:xterm_plus/src/core/cursor_type.dart';
import 'package:xterm_plus/src/core/escape/emitter.dart';
import 'package:xterm_plus/src/core/escape/handler.dart';
import 'package:xterm_plus/src/core/escape/parser.dart';
import 'package:xterm_plus/src/core/input/handler.dart';
import 'package:xterm_plus/src/core/input/keys.dart';
import 'package:xterm_plus/src/core/mouse/button.dart';
import 'package:xterm_plus/src/core/mouse/button_state.dart';
import 'package:xterm_plus/src/core/mouse/handler.dart';
import 'package:xterm_plus/src/core/mouse/mode.dart';
import 'package:xterm_plus/src/core/mouse/modifiers.dart';
import 'package:xterm_plus/src/core/platform.dart';
import 'package:xterm_plus/src/core/program_status.dart';
import 'package:xterm_plus/src/core/state.dart';
import 'package:xterm_plus/src/core/tabs.dart';
import 'package:xterm_plus/src/utils/ascii.dart';
import 'package:xterm_plus/src/utils/circular_buffer.dart';

/// [Terminal] is an interface to interact with command line applications. It
/// translates escape sequences from the application into updates to the
/// [buffer] and events such as [onTitleChange] or [onBell], as well as
/// translating user input into escape sequences that the application can
/// understand.
class Terminal with Observable implements TerminalState, EscapeHandler {
  /// The number of lines that the scrollback buffer can hold. If the buffer
  /// exceeds this size, the lines at the top of the buffer will be removed.
  final int maxLines;

  /// Function that is called when the program requests the terminal to ring
  /// the bell. If not set, the terminal will do nothing.
  void Function()? onBell;

  /// Function that is called when the program requests the terminal to change
  /// the title of the window to [title].
  void Function(String title)? onTitleChange;

  /// Function that is called when the program requests the terminal to change
  /// the icon of the window. [icon] is the name of the icon.
  void Function(String icon)? onIconChange;

  /// Function that is called when the terminal emits data to the underlying
  /// program. This is typically caused by user inputs from [textInput],
  /// [keyInput], [mouseInput], or [paste].
  void Function(String data)? onOutput;

  /// Function that is called when the dimensions of the terminal change.
  void Function(int width, int height, int pixelWidth, int pixelHeight)?
  onResize;

  /// The [TerminalInputHandler] used by this terminal. [defaultInputHandler] is
  /// used when not specified. User of this class can provide their own
  /// implementation of [TerminalInputHandler] or extend [defaultInputHandler]
  /// with [CascadeInputHandler].
  TerminalInputHandler? inputHandler;

  TerminalMouseHandler? mouseHandler;

  /// The callback that is called when the terminal receives a unrecognized
  /// escape sequence.
  void Function(String code, List<String> args)? onPrivateOSC;

  /// Called for program status reports (OSC 7501), progress bars (OSC 9;4),
  /// shell integration marks (OSC 133) and full resets. The terminal keeps no
  /// records itself: feed them to a [ProgramStatusRecords].
  ///
  /// The terminal answers the program status query only while this is set,
  /// so that programs don't send reports nothing reads.
  void Function(TerminalStatusEvent event)? onStatus;

  /// Flag to toggle os specific behaviors.
  final TerminalTargetPlatform platform;

  /// Characters that break selection when double clicking. If not set, the
  /// [Buffer.defaultWordSeparators] will be used.
  final Set<int>? wordSeparators;

  Terminal({
    this.maxLines = 1000,
    this.onBell,
    this.onTitleChange,
    this.onIconChange,
    this.onOutput,
    this.onResize,
    this.platform = TerminalTargetPlatform.unknown,
    this.inputHandler = defaultInputHandler,
    this.mouseHandler = defaultMouseHandler,
    this.onPrivateOSC,
    this.onStatus,
    this.reflowEnabled = true,
    this.wordSeparators,
    TerminalColorScheme? colorScheme,
  }) : _colorScheme = colorScheme ?? TerminalColorScheme.defaultDark;

  late final _parser = EscapeParser(this);

  final _emitter = const EscapeEmitter();

  late var _buffer = _mainBuffer;

  late final _mainBuffer = Buffer(
    this,
    maxLines: maxLines,
    isAltBuffer: false,
    wordSeparators: wordSeparators,
  );

  late final _altBuffer = Buffer(
    this,
    maxLines: maxLines,
    isAltBuffer: true,
    wordSeparators: wordSeparators,
  );

  final _tabStops = TabStops();

  /// The last character written to the buffer. Used to implement some escape
  /// sequences that repeat the last character.
  var _precedingCodepoint = 0;

  /* TerminalState */

  int _viewWidth = 80;

  int _viewHeight = 24;

  final _cursorStyle = CursorStyle();

  bool _insertMode = false;

  bool _lineFeedMode = false;

  bool _cursorKeysMode = false;

  bool _reverseDisplayMode = false;

  bool _originMode = false;

  bool _autoWrapMode = true;

  bool _ansiMode = true;

  MouseMode _mouseMode = MouseMode.none;

  MouseReportMode _mouseReportMode = MouseReportMode.normal;

  bool _cursorBlinkMode = false;

  bool _cursorVisibleMode = true;

  TerminalCursorType? _cursorTypeOverride;

  bool _appKeypadMode = false;

  bool _reportFocusMode = false;

  bool _altBufferMouseScrollMode = false;

  bool _bracketedPasteMode = false;

  bool _colorSchemeUpdatesMode = false;

  TerminalColorScheme _colorScheme;

  /* State getters */

  /// Number of cells in a terminal row.
  @override
  int get viewWidth => _viewWidth;

  /// Number of rows in this terminal.
  @override
  int get viewHeight => _viewHeight;

  @override
  CursorStyle get cursor => _cursorStyle;

  @override
  bool get insertMode => _insertMode;

  @override
  bool get lineFeedMode => _lineFeedMode;

  @override
  bool get cursorKeysMode => _cursorKeysMode;

  @override
  bool get reverseDisplayMode => _reverseDisplayMode;

  @override
  bool get originMode => _originMode;

  @override
  bool get autoWrapMode => _autoWrapMode;

  @override
  bool get ansiMode => _ansiMode;

  @override
  MouseMode get mouseMode => _mouseMode;

  @override
  MouseReportMode get mouseReportMode => _mouseReportMode;

  @override
  bool get cursorBlinkMode => _cursorBlinkMode;

  @override
  bool get cursorVisibleMode => _cursorVisibleMode;

  /// Cursor shape requested by the application running in the terminal.
  ///
  /// This exposes [_cursorTypeOverride], which is updated by cursor-shape
  /// escape sequences such as `DECSCUSR`. A non-null value overrides the
  /// cursor type configured by the UI at paint time. A null value means no
  /// runtime override is active, so the UI should use its configured cursor
  /// type. Changing this value through terminal input notifies listeners via
  /// [write] and causes cursor rendering to update.
  TerminalCursorType? get cursorTypeOverride => _cursorTypeOverride;

  @override
  bool get appKeypadMode => _appKeypadMode;

  @override
  bool get reportFocusMode => _reportFocusMode;

  @override
  bool get altBufferMouseScrollMode => _altBufferMouseScrollMode;

  @override
  bool get bracketedPasteMode => _bracketedPasteMode;

  @override
  bool get colorSchemeUpdatesMode => _colorSchemeUpdatesMode;

  /// The color palette and dark/light appearance reported in response to
  /// `OSC 4 / 10 / 11 / 12` and `CSI ? 996 n` queries.
  TerminalColorScheme get colorScheme => _colorScheme;

  /// Updates the terminal's reported colors and dark/light appearance.
  ///
  /// When DEC Mode 2031 ([colorSchemeUpdatesMode]) is enabled and
  /// [TerminalColorScheme.isDark] changes, immediately emits
  /// `CSI ? 997 ; 1 n` (dark) or `CSI ? 997 ; 2 n` (light) via [onOutput].
  void updateColorScheme(TerminalColorScheme scheme) {
    if (_colorScheme == scheme) return;
    final wasDark = _colorScheme.isDark;
    _colorScheme = scheme;
    if (_colorSchemeUpdatesMode && wasDark != scheme.isDark) {
      onOutput?.call(_emitter.colorSchemeReport(isDark: scheme.isDark));
    }
  }

  /// Current active buffer of the terminal. This is initially [mainBuffer] and
  /// can be switched back and forth from [altBuffer] to [mainBuffer] when
  /// the underlying program requests it.
  Buffer get buffer => _buffer;

  Buffer get mainBuffer => _mainBuffer;

  Buffer get altBuffer => _altBuffer;

  bool get isUsingAltBuffer => _buffer == _altBuffer;

  /// Lines of the active buffer.
  IndexAwareCircularBuffer<BufferLine> get lines => _buffer.lines;

  /// Whether the terminal performs reflow when the viewport size changes or
  /// simply truncates lines. true by default.
  @override
  bool reflowEnabled;

  /// Writes the data from the underlying program to the terminal. Calling this
  /// updates the states of the terminal and emits events such as [onBell] or
  /// [onTitleChange] when the escape sequences in [data] request it.
  void write(String data) {
    if (data.isEmpty) {
      return;
    }

    _parser.write(data);
    notifyListeners();
  }

  final _inputListeners = <void Function(String output)>[];

  /// Calls [listener] with each key, character, text, paste or mouse report
  /// before it is sent to the program.
  ///
  /// A text input connection that mirrors the line being edited uses this to
  /// learn of input that bypasses it. It is told before the input goes, so it
  /// can first put back on the line any text it had taken off.
  void addInputListener(void Function(String output) listener) =>
      _inputListeners.add(listener);

  void removeInputListener(void Function(String output) listener) =>
      _inputListeners.remove(listener);

  void _input(String output) {
    for (final listener in List.of(_inputListeners)) {
      listener(output);
    }
    onOutput?.call(output);
  }

  /// Sends a key event to the underlying program.
  ///
  /// See also:
  /// - [charInput]
  /// - [textInput]
  /// - [paste]
  bool keyInput(
    TerminalKey key, {
    bool shift = false,
    bool alt = false,
    bool ctrl = false,
  }) {
    final output = inputHandler?.call(
      TerminalKeyboardEvent(
        key: key,
        shift: shift,
        alt: alt,
        ctrl: ctrl,
        state: this,
        altBuffer: isUsingAltBuffer,
        platform: platform,
      ),
    );

    if (output != null) {
      _input(output);
      return true;
    }

    return false;
  }

  /// Similary to [keyInput], but takes a character as input instead of a
  /// [TerminalKey].
  ///
  /// See also:
  /// - [keyInput]
  /// - [textInput]
  /// - [paste]
  bool charInput(int charCode, {bool alt = false, bool ctrl = false}) {
    if (ctrl) {
      // A(65) ~ Z(90)
      if (charCode >= Ascii.A && charCode <= Ascii.Z) {
        final output = charCode - Ascii.A + 1;
        _input(String.fromCharCode(output));
        return true;
      }

      // a(97) ~ z(122)
      if (charCode >= Ascii.a && charCode <= Ascii.z) {
        final output = charCode - Ascii.a + 1;
        _input(String.fromCharCode(output));
        return true;
      }

      // [(91) ~ _(95)
      if (charCode >= Ascii.openBracket && charCode <= Ascii.underscore) {
        final output = charCode - Ascii.openBracket + 27;
        _input(String.fromCharCode(output));
        return true;
      }
    }

    // ESC and the character itself, as xterm's metaSendsEscape: Alt+a is
    // ESC a and Alt+. is ESC ., which readline reads as M-a and M-.
    if (alt && platform != TerminalTargetPlatform.macos) {
      if (charCode >= Ascii.space && charCode != Ascii.DEL) {
        _input(String.fromCharCodes([Ascii.ESC, charCode]));
        return true;
      }
    }

    return false;
  }

  /// Sends regular text input to the underlying program.
  ///
  /// See also:
  /// - [keyInput]
  /// - [charInput]
  /// - [paste]
  void textInput(String text) {
    if (text.isEmpty) {
      return;
    }

    _input(text);
  }

  /// Reports terminal view focus changes to the application when enabled.
  ///
  /// Call this when the input focus state changes, passing true after focus is
  /// gained and false after focus is lost. If [reportFocusMode] is enabled, the
  /// corresponding focus-in or focus-out escape sequence is sent immediately via
  /// [onOutput]. This method only reports focus; it does not move focus itself
  /// or schedule a focus change.
  void focusInput(bool focused) {
    if (reportFocusMode) {
      onOutput?.call(focused ? '\x1b[I' : '\x1b[O');
    }
  }

  /// Similar to [textInput], except that when the program tells the terminal
  /// that it supports [bracketedPasteMode], the text is wrapped in escape
  /// sequences to indicate that it is a paste operation. Prefer this method
  /// over [textInput] when pasting text.
  ///
  /// See also:
  /// - [textInput]
  void paste(String text) {
    if (text.isEmpty) {
      return;
    }

    if (_bracketedPasteMode) {
      _input(_emitter.bracketedPaste(text));
    } else {
      textInput(text);
    }
  }

  /// Handles a mouse event and returns true if it was reported. [position] is
  /// on the screen, counted from its top-left cell, not from the buffer's.
  bool mouseInput(
    TerminalMouseButton button,
    TerminalMouseButtonState buttonState,
    CellOffset position, {
    TerminalMouseModifiers modifiers = TerminalMouseModifiers.none,
  }) {
    if (position.x < 0 ||
        position.y < 0 ||
        position.x >= viewWidth ||
        position.y >= viewHeight) {
      return false;
    }

    final output = mouseHandler?.call(
      TerminalMouseEvent(
        button: button,
        buttonState: buttonState,
        position: position,
        state: this,
        platform: platform,
        modifiers: modifiers,
      ),
    );
    if (output != null) {
      _input(output);
      return true;
    }

    if (_shouldConvertAltBufferWheelToCursorKey(button, buttonState)) {
      return keyInput(
        button == TerminalMouseButton.wheelUp
            ? TerminalKey.arrowUp
            : TerminalKey.arrowDown,
      );
    }

    return false;
  }

  bool _shouldConvertAltBufferWheelToCursorKey(
    TerminalMouseButton button,
    TerminalMouseButtonState buttonState,
  ) {
    return _altBufferMouseScrollMode &&
        isUsingAltBuffer &&
        _mouseMode == MouseMode.none &&
        buttonState == TerminalMouseButtonState.down &&
        (button == TerminalMouseButton.wheelUp ||
            button == TerminalMouseButton.wheelDown);
  }

  /// Resize the terminal screen. [newWidth] and [newHeight] should be greater
  /// than 0. Text reflow is currently not implemented and will be avaliable in
  /// the future.
  @override
  void resize(
    int newWidth,
    int newHeight, [
    int? pixelWidth,
    int? pixelHeight,
  ]) {
    newWidth = max(newWidth, 1);
    newHeight = max(newHeight, 1);

    //we need to resize both buffers so that they are ready when we switch between them
    _altBuffer.resize(_viewWidth, _viewHeight, newWidth, newHeight);
    _mainBuffer.resize(_viewWidth, _viewHeight, newWidth, newHeight);

    _viewWidth = newWidth;
    _viewHeight = newHeight;

    if (buffer == _altBuffer) {
      buffer.clearScrollback();
    }

    _altBuffer.resetVerticalMargins();
    _mainBuffer.resetVerticalMargins();

    // Last, once the terminal already is the new size. The callback tells the
    // far end, and that can fail — an SSH channel whose transport has closed
    // throws. Called first, a throw left both buffers at the old size while
    // the view had moved on to the new one, and it is not retried: every later
    // paint and write then indexed rows the buffer does not have.
    onResize?.call(newWidth, newHeight, pixelWidth ?? 0, pixelHeight ?? 0);
  }

  @override
  String toString() {
    return 'Terminal(#$hashCode, $_viewWidth x $_viewHeight, ${_buffer.height} lines)';
  }

  /* Handlers */

  @override
  void writeChar(int char) {
    final writtenCodepoint = _buffer.writeChar(char);
    if (writtenCodepoint != null) {
      _precedingCodepoint = writtenCodepoint;
    }
  }

  /* SBC */

  @override
  void bell() {
    onBell?.call();
  }

  @override
  void backspaceReturn() {
    _buffer.backspace();
  }

  @override
  void tab() {
    final nextStop = _tabStops.find(_buffer.cursorX + 1, _viewWidth);

    if (nextStop != null) {
      _buffer.setCursorX(nextStop);
    } else {
      _buffer.setCursorX(_viewWidth - 1);
    }
  }

  @override
  void backTab(int amount) {
    for (var i = 0; i < amount; i++) {
      final previousStop = _tabStops.findPrevious(_buffer.cursorX, 0);
      _buffer.setCursorX(previousStop ?? 0);
    }
  }

  @override
  void lineFeed() {
    _buffer.lineFeed();
  }

  @override
  void carriageReturn() {
    _buffer.setCursorX(0);
  }

  @override
  void shiftOut() {
    _buffer.charset.use(1);
  }

  @override
  void shiftIn() {
    _buffer.charset.use(0);
  }

  @override
  void singleShift(int charset) {
    _buffer.charset.useOnce(charset);
  }

  @override
  void unknownSBC(int char) {
    // no-op
  }

  /* ANSI sequence */

  @override
  void saveCursor() {
    _buffer.saveCursor();
  }

  @override
  void restoreCursor() {
    _buffer.restoreCursor();
    _originMode = _buffer.savedOriginMode;
    _autoWrapMode = _buffer.savedAutoWrapMode;
  }

  @override
  void index() {
    _buffer.index();
  }

  @override
  void nextLine() {
    _buffer.index();
    _buffer.setCursorX(0);
  }

  @override
  void setTapStop() {
    _tabStops.setAt(_buffer.cursorX);
  }

  @override
  void reverseIndex() {
    _buffer.reverseIndex();
  }

  @override
  void backIndex() {
    _buffer.backIndex();
  }

  @override
  void forwardIndex() {
    _buffer.forwardIndex();
  }

  @override
  void designateCharset(int charset, int name) {
    _buffer.charset.designate(charset, name);
  }

  @override
  void unkownEscape(int char) {
    // no-op
  }

  @override
  void resetTerminal() {
    _insertMode = false;
    _lineFeedMode = false;
    _cursorKeysMode = false;
    _reverseDisplayMode = false;
    _originMode = false;
    _autoWrapMode = true;
    _ansiMode = true;
    _mouseMode = MouseMode.none;
    _mouseReportMode = MouseReportMode.normal;
    _cursorBlinkMode = false;
    _cursorVisibleMode = true;
    _cursorTypeOverride = null;
    _appKeypadMode = false;
    _reportFocusMode = false;
    _altBufferMouseScrollMode = false;
    _bracketedPasteMode = false;
    _colorSchemeUpdatesMode = false;
    _precedingCodepoint = 0;
    _cursorStyle.reset();
    _tabStops.reset();
    _mainBuffer.reset();
    _altBuffer.reset();
    _buffer = _mainBuffer;
    onStatus?.call(const TerminalStatusReset());
  }

  @override
  void softResetTerminal() {
    _insertMode = false;
    _lineFeedMode = false;
    _cursorKeysMode = false;
    _reverseDisplayMode = false;
    _originMode = false;
    _autoWrapMode = true;
    _ansiMode = true;
    _mouseMode = MouseMode.none;
    _mouseReportMode = MouseReportMode.normal;
    _cursorBlinkMode = false;
    _cursorVisibleMode = true;
    _cursorTypeOverride = null;
    _appKeypadMode = false;
    _reportFocusMode = false;
    _altBufferMouseScrollMode = false;
    _bracketedPasteMode = false;
    _colorSchemeUpdatesMode = false;
    _precedingCodepoint = 0;
    _cursorStyle.reset();
    _mainBuffer.softReset();
    _altBuffer.softReset();
    _tabStops.reset();
  }

  @override
  void screenAlignmentPattern() {
    _buffer.screenAlignmentPattern();
  }

  /* CSI */

  @override
  void repeatPreviousCharacter(int count) {
    if (_precedingCodepoint == 0) {
      return;
    }

    for (var i = 0; i < count; i++) {
      _buffer.writeChar(_precedingCodepoint, translate: false);
    }
  }

  @override
  void setCursor(int x, int y) {
    _buffer.setCursor(x, y);
  }

  @override
  void setCursorX(int x) {
    _buffer.setCursorX(x);
  }

  @override
  void setCursorY(int y) {
    if (_originMode) {
      _buffer.setCursor(_buffer.cursorX, y);
    } else {
      _buffer.setCursorY(y);
    }
  }

  @override
  void moveCursorX(int offset) {
    _buffer.moveCursorX(offset);
  }

  @override
  void moveCursorY(int n) {
    _buffer.moveCursorY(n);
  }

  @override
  void clearTabStopUnderCursor() {
    _tabStops.clearAt(_buffer.cursorX);
  }

  @override
  void clearAllTabStops() {
    _tabStops.clearAll();
  }

  @override
  void sendPrimaryDeviceAttributes() {
    onOutput?.call(_emitter.primaryDeviceAttributes());
  }

  @override
  void sendSecondaryDeviceAttributes() {
    onOutput?.call(_emitter.secondaryDeviceAttributes());
  }

  @override
  void sendTertiaryDeviceAttributes() {
    onOutput?.call(_emitter.tertiaryDeviceAttributes());
  }

  @override
  void sendOperatingStatus() {
    onOutput?.call(_emitter.operatingStatus());
  }

  @override
  void sendCursorPosition() {
    onOutput?.call(_emitter.cursorPosition(_reportedCursorX, _reportedCursorY));
  }

  @override
  void sendExtendedCursorPosition() {
    onOutput?.call(
      _emitter.extendedCursorPosition(_reportedCursorX, _reportedCursorY),
    );
  }

  @override
  void sendColorScheme() {
    onOutput?.call(_emitter.colorSchemeReport(isDark: _colorScheme.isDark));
  }

  @override
  void requestMode(int mode, {required bool isPrivate}) {
    final status = isPrivate
        ? _decModeStatus(mode)
        : _ansiModeStatus(mode);
    onOutput?.call(_emitter.modeReport(mode, status, isPrivate: isPrivate));
  }

  int _ansiModeStatus(int mode) {
    switch (mode) {
      case 4:
        return _insertMode ? 1 : 2;
      case 20:
        return _lineFeedMode ? 1 : 2;
      default:
        return 0;
    }
  }

  int _decModeStatus(int mode) {
    switch (mode) {
      case 1:
        return _cursorKeysMode ? 1 : 2;
      case 2:
        return _ansiMode ? 1 : 2;
      case 3: // DECCOLM: accepted, the width never changes.
      case 1001: // Highlight tracking: accepted as 1000, which reports it.
        return 4;
      case 5:
        return _reverseDisplayMode ? 1 : 2;
      case 6:
        return _originMode ? 1 : 2;
      case 7:
        return _autoWrapMode ? 1 : 2;
      case 9:
        return _mouseMode == MouseMode.clickOnly ? 1 : 2;
      case 12:
      case 13:
        return _cursorBlinkMode ? 1 : 2;
      case 25:
        return _cursorVisibleMode ? 1 : 2;
      case 47:
      case 1047:
      case 1049:
        return isUsingAltBuffer ? 1 : 2;
      case 66:
        return _appKeypadMode ? 1 : 2;
      case 1000:
        return _mouseMode == MouseMode.upDownScroll ? 1 : 2;
      case 1002:
        return _mouseMode == MouseMode.upDownScrollDrag ? 1 : 2;
      case 1003:
        return _mouseMode == MouseMode.upDownScrollMove ? 1 : 2;
      case 1004:
        return _reportFocusMode ? 1 : 2;
      case 1005:
        return _mouseReportMode == MouseReportMode.utf ? 1 : 2;
      case 1006:
        return _mouseReportMode == MouseReportMode.sgr ? 1 : 2;
      case 1007:
        return _altBufferMouseScrollMode ? 1 : 2;
      case 1015:
        return _mouseReportMode == MouseReportMode.urxvt ? 1 : 2;
      case 2004:
        return _bracketedPasteMode ? 1 : 2;
      case 2031:
        return _colorSchemeUpdatesMode ? 1 : 2;
      default:
        return 0;
    }
  }

  int get _reportedCursorX => min(_buffer.cursorX, viewWidth - 1);

  /// From the top margin in origin mode, which is where CUP counts from too.
  int get _reportedCursorY =>
      _originMode ? _buffer.cursorY - _buffer.marginTop : _buffer.cursorY;

  @override
  void setMargins(int top, [int? bottom]) {
    // A bottom past the screen is the last row; a top that is not above the
    // bottom leaves the margins as they were.
    final resolvedBottom = min(bottom ?? viewHeight - 1, viewHeight - 1);
    if (top >= resolvedBottom) {
      return;
    }
    _buffer.setVerticalMargins(top, resolvedBottom);
    _buffer.setCursor(0, 0);
  }

  @override
  void cursorNextLine(int amount) {
    _buffer.moveCursorY(amount);
    _buffer.setCursorX(0);
  }

  @override
  void cursorPrecedingLine(int amount) {
    _buffer.moveCursorY(-amount);
    _buffer.setCursorX(0);
  }

  @override
  void eraseDisplayBelow() {
    _buffer.eraseDisplayFromCursor();
  }

  @override
  void eraseDisplayAbove() {
    _buffer.eraseDisplayToCursor();
  }

  @override
  void eraseDisplay() {
    _buffer.eraseDisplay();
  }

  @override
  void eraseScrollbackOnly() {
    _buffer.clearScrollback();
  }

  @override
  void eraseLineRight() {
    _buffer.eraseLineFromCursor();
  }

  @override
  void eraseLineLeft() {
    _buffer.eraseLineToCursor();
  }

  @override
  void eraseLine() {
    _buffer.eraseLine();
  }

  @override
  void insertLines(int amount) {
    _buffer.insertLines(amount);
  }

  @override
  void deleteLines(int amount) {
    _buffer.deleteLines(amount);
  }

  @override
  void deleteChars(int amount) {
    _buffer.deleteChars(amount);
  }

  @override
  void scrollUp(int amount) {
    _buffer.scrollUp(amount);
  }

  @override
  void scrollDown(int amount) {
    _buffer.scrollDown(amount);
  }

  @override
  void eraseChars(int amount) {
    _buffer.eraseChars(amount);
  }

  @override
  void insertBlankChars(int amount) {
    _buffer.insertBlankChars(amount);
  }

  @override
  void sendSize() {
    onOutput?.call(_emitter.size(viewHeight, viewWidth));
  }

  @override
  void unknownCSI(int finalByte) {
    // no-op
  }

  /* Modes */

  @override
  void setInsertMode(bool enabled) {
    _insertMode = enabled;
  }

  @override
  void setLineFeedMode(bool enabled) {
    _lineFeedMode = enabled;
  }

  @override
  void setUnknownMode(int mode, bool enabled) {
    // no-op
  }

  /* DEC Private modes */

  @override
  void setCursorKeysMode(bool enabled) {
    _cursorKeysMode = enabled;
  }

  @override
  void setReverseDisplayMode(bool enabled) {
    _reverseDisplayMode = enabled;
  }

  @override
  void setOriginMode(bool enabled) {
    _originMode = enabled;
    _buffer.setCursor(0, 0);
  }

  /// DECCOLM is ignored, as xterm ignores it unless mode 40 allows it: the
  /// view decides the width, and `reset` sends `CSI ? 3 l`, which left any
  /// terminal 80 columns wide and cleared.
  @override
  void setColumnMode(bool enabled) {}

  @override
  void setAutoWrapMode(bool enabled) {
    _autoWrapMode = enabled;
  }

  @override
  void setAnsiMode(bool enabled) {
    _ansiMode = enabled;
  }

  @override
  void setMouseMode(MouseMode mode) {
    _mouseMode = mode;
  }

  @override
  void setCursorBlinkMode(bool enabled) {
    _cursorBlinkMode = enabled;
  }

  @override
  void setCursorVisibleMode(bool enabled) {
    _cursorVisibleMode = enabled;
  }

  @override
  void setCursorShape(int shape) {
    switch (shape) {
      case 0:
        _cursorTypeOverride = null;
        _cursorBlinkMode = false;
        return;
      case 1:
      case 2:
        _cursorTypeOverride = TerminalCursorType.block;
        break;
      case 3:
      case 4:
        _cursorTypeOverride = TerminalCursorType.underline;
        break;
      case 5:
      case 6:
        _cursorTypeOverride = TerminalCursorType.verticalBar;
        break;
      default:
        return;
    }
    _cursorBlinkMode = shape.isOdd;
  }

  @override
  void useAltBuffer() {
    _buffer = _altBuffer;
  }

  @override
  void useMainBuffer() {
    _buffer = _mainBuffer;
  }

  @override
  void clearAltBuffer() {
    _altBuffer.reset();
  }

  @override
  void setAppKeypadMode(bool enabled) {
    _appKeypadMode = enabled;
  }

  @override
  void setReportFocusMode(bool enabled) {
    _reportFocusMode = enabled;
  }

  @override
  void setMouseReportMode(MouseReportMode mode) {
    _mouseReportMode = mode;
  }

  @override
  void setAltBufferMouseScrollMode(bool enabled) {
    _altBufferMouseScrollMode = enabled;
  }

  @override
  void setBracketedPasteMode(bool enabled) {
    _bracketedPasteMode = enabled;
  }

  @override
  void setColorSchemeUpdatesMode(bool enabled) {
    _colorSchemeUpdatesMode = enabled;
  }

  @override
  void setUnknownDecMode(int mode, bool enabled) {
    // no-op
  }

  /* Select Graphic Rendition (SGR) */

  @override
  void resetCursorStyle() {
    _cursorStyle.reset();
  }

  @override
  void setCursorBold() {
    _cursorStyle.setBold();
  }

  @override
  void setCursorFaint() {
    _cursorStyle.setFaint();
  }

  @override
  void setCursorItalic() {
    _cursorStyle.setItalic();
  }

  @override
  void setCursorUnderline() {
    _cursorStyle.setUnderline();
  }

  @override
  void setCursorBlink() {
    _cursorStyle.setBlink();
  }

  @override
  void setCursorInverse() {
    _cursorStyle.setInverse();
  }

  @override
  void setCursorInvisible() {
    _cursorStyle.setInvisible();
  }

  @override
  void setCursorStrikethrough() {
    _cursorStyle.setStrikethrough();
  }

  @override
  void setCursorOverline() {
    _cursorStyle.setOverline();
  }

  @override
  void unsetCursorBold() {
    _cursorStyle.unsetBold();
  }

  @override
  void unsetCursorFaint() {
    _cursorStyle.unsetFaint();
  }

  @override
  void unsetCursorItalic() {
    _cursorStyle.unsetItalic();
  }

  @override
  void unsetCursorUnderline() {
    _cursorStyle.unsetUnderline();
  }

  @override
  void unsetCursorBlink() {
    _cursorStyle.unsetBlink();
  }

  @override
  void unsetCursorInverse() {
    _cursorStyle.unsetInverse();
  }

  @override
  void unsetCursorInvisible() {
    _cursorStyle.unsetInvisible();
  }

  @override
  void unsetCursorStrikethrough() {
    _cursorStyle.unsetStrikethrough();
  }

  @override
  void unsetCursorOverline() {
    _cursorStyle.unsetOverline();
  }

  @override
  void setForegroundColor16(int color) {
    _cursorStyle.setForegroundColor16(color);
  }

  @override
  void setForegroundColor256(int index) {
    _cursorStyle.setForegroundColor256(index);
  }

  @override
  void setForegroundColorRgb(int r, int g, int b) {
    _cursorStyle.setForegroundColorRgb(r, g, b);
  }

  @override
  void resetForeground() {
    _cursorStyle.resetForegroundColor();
  }

  @override
  void setBackgroundColor16(int color) {
    _cursorStyle.setBackgroundColor16(color);
  }

  @override
  void setBackgroundColor256(int index) {
    _cursorStyle.setBackgroundColor256(index);
  }

  @override
  void setBackgroundColorRgb(int r, int g, int b) {
    _cursorStyle.setBackgroundColorRgb(r, g, b);
  }

  @override
  void resetBackground() {
    _cursorStyle.resetBackgroundColor();
  }

  @override
  void unsupportedStyle(int param) {
    // no-op
  }

  /* OSC */

  @override
  void setTitle(String name) {
    onTitleChange?.call(name);
  }

  @override
  void setIconName(String name) {
    onIconChange?.call(name);
  }

  @override
  void terminalStatus(TerminalStatusEvent event) {
    onStatus?.call(event);
  }

  @override
  void queryProgramStatus() {
    if (onStatus == null) return;
    onOutput?.call(ProgramStatusReport.queryReply);
  }

  @override
  void queryDynamicColor(int code, OscTerminator terminator) {
    final rgb = switch (code) {
      10 => _colorScheme.foreground,
      11 => _colorScheme.background,
      12 => _colorScheme.cursor,
      _ => null,
    };
    if (rgb == null) return;
    onOutput?.call(
      _emitter.dynamicColorReport(code, rgb, terminator: terminator),
    );
  }

  @override
  void queryPaletteColor(int index, OscTerminator terminator) {
    final rgb = _colorScheme.paletteColor(index);
    if (rgb == null) return;
    onOutput?.call(
      _emitter.paletteColorReport(index, rgb, terminator: terminator),
    );
  }

  @override
  void unknownOSC(String ps, List<String> pt) {
    onPrivateOSC?.call(ps, pt);
  }
}
