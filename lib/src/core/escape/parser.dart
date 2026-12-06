import 'dart:math' show min;

import 'package:xterm_plus/src/core/color.dart';
import 'package:xterm_plus/src/core/color_scheme.dart';
import 'package:xterm_plus/src/core/mouse/mode.dart';
import 'package:xterm_plus/src/core/escape/handler.dart';
import 'package:xterm_plus/src/core/program_status.dart';
import 'package:xterm_plus/src/utils/ascii.dart';
import 'package:xterm_plus/src/utils/byte_consumer.dart';
import 'package:xterm_plus/src/utils/char_code.dart';
import 'package:xterm_plus/src/utils/lookup_table.dart';

/// [EscapeParser] translates control characters and escape sequences into
/// function calls that the terminal can handle.
///
/// Design goals:
///  * Zero object allocation during processing.
///  * No internal state. Same input will always produce same output.
class EscapeParser {
  final EscapeHandler handler;

  EscapeParser(this.handler);

  final _queue = ByteConsumer();

  /// Start of sequence or character being processed. Useful for debugging.
  var tokenBegin = 0;

  /// End of sequence or character being processed. Useful for debugging.
  int get tokenEnd => _queue.totalConsumed;

  void write(String chunk) {
    _queue.unrefConsumedBlocks();
    _queue.add(chunk);
    _process();
  }

  void _process() {
    while (_queue.isNotEmpty) {
      if (_discarding != _Discard.none) {
        if (!_discard()) return;
        continue;
      }
      if (_oscInProgress) {
        if (!_escHandleOSC()) return;
        continue;
      }
      tokenBegin = _queue.totalConsumed;
      _c0Seen = 0;
      final char = _queue.consume();

      var processed = true;
      if (char == Ascii.ESC) {
        processed = _processEscape();
      } else if (char == _c1ControlSequenceIntroducer) {
        processed = _escHandleCSI();
      } else if (char == _c1OperatingSystemCommand) {
        processed = _escHandleOSC();
      } else if (_processC1Control(char)) {
        // Handled above.
      } else if (char == _c1SingleShift2) {
        handler.singleShift(2);
      } else if (char == _c1SingleShift3) {
        handler.singleShift(3);
      } else if (_isC1StringControl(char)) {
        processed = _consumeStringControl();
      } else {
        _processChar(char);
      }

      if (!processed) {
        // An OSC keeps what it has read so far. Anything else is short and
        // is read again whole once the rest of it arrives.
        if (!_oscInProgress) _queue.rollback(tokenEnd - tokenBegin);
        return;
      }
      _c0Executed = 0;
    }
  }

  /// How many C0 controls the sequence being read has met, and how many of
  /// those have been carried out. A control inside a sequence takes effect
  /// where it is, as in every terminal; a sequence cut off by the end of a
  /// [write] is read again from its start, and without this its controls
  /// ran again too, a line feed moving the cursor twice.
  var _c0Seen = 0;
  var _c0Executed = 0;

  void _processSequenceControl(int char) {
    if (_c0Seen++ < _c0Executed) return;
    _c0Executed = _c0Seen;
    _processChar(char);
  }

  bool _processC1Control(int char) {
    switch (char) {
      case _c1Index:
        handler.index();
        return true;
      case _c1NextLine:
        handler.nextLine();
        return true;
      case _c1HorizontalTabSet:
        handler.setTapStop();
        return true;
      case _c1ReverseIndex:
        handler.reverseIndex();
        return true;
      default:
        return false;
    }
  }

  void _processChar(int char) {
    if (char == Ascii.NULL || _isCancelControl(char) || char == Ascii.DEL) {
      return;
    }

    if (_isC1Control(char)) {
      handler.unknownSBC(char);
      return;
    }

    if (char > _sbcHandlers.maxIndex) {
      handler.writeChar(char);
      return;
    }

    final sbcHandler = _sbcHandlers[char];
    if (sbcHandler == null) {
      handler.unknownSBC(char);
      return;
    }

    sbcHandler();
  }

  /// Processes a sequence of characters that starts with an escape character.
  /// Returns [true] if the sequence was processed, [false] if it was not.
  bool _processEscape() {
    while (true) {
      if (_queue.isEmpty) return false;

      final escapeChar = _queue.consume();

      if (_isCancelControl(escapeChar)) {
        return true;
      }

      if (escapeChar == Ascii.NULL || escapeChar == Ascii.DEL) {
        continue;
      }

      if (escapeChar == Ascii.ESC) {
        continue;
      }

      if (escapeChar > Ascii.NULL && escapeChar < Ascii.space) {
        _processSequenceControl(escapeChar);
        continue;
      }

      final escapeHandler = _escHandlers[escapeChar];

      if (escapeHandler == null) {
        handler.unkownEscape(escapeChar);
        if (escapeChar >= Ascii.space && escapeChar <= Ascii.slash) {
          return _skipEscapeIntermediates();
        }
        return true;
      }

      return escapeHandler();
    }
  }

  /// The rest of an escape sequence with an intermediate byte nothing here
  /// knows: more intermediates and then the final byte, all dropped. Left
  /// alone, the final byte was printed as text.
  bool _skipEscapeIntermediates() {
    while (true) {
      if (_queue.isEmpty) return false;
      final char = _queue.consume();
      if (_isCancelControl(char)) return true;
      if (char == Ascii.ESC) {
        _queue.rollback();
        return true;
      }
      if (char > Ascii.NULL && char < Ascii.space) {
        _processSequenceControl(char);
        continue;
      }
      if (char >= Ascii.space && char <= Ascii.slash) continue;
      return true;
    }
  }

  late final _sbcHandlers = FastLookupTable<_SbcHandler>({
    0x07: handler.bell,
    0x08: handler.backspaceReturn,
    0x09: handler.tab,
    0x0a: handler.lineFeed,
    0x0b: handler.lineFeed,
    0x0c: handler.lineFeed,
    0x0d: handler.carriageReturn,
    0x0e: handler.shiftOut,
    0x0f: handler.shiftIn,
  });

  late final _escHandlers = FastLookupTable<_EscHandler>({
    '['.charCode: _escHandleCSI,
    ']'.charCode: _escHandleOSC,
    ' '.charCode: _escHandleSpace,
    '6'.charCode: _escHandleBackIndex,
    '7'.charCode: _escHandleSaveCursor,
    '8'.charCode: _escHandleRestoreCursor,
    '9'.charCode: _escHandleForwardIndex,
    'D'.charCode: _escHandleIndex,
    'E'.charCode: _escHandleNextLine,
    'H'.charCode: _escHandleTabSet,
    'M'.charCode: _escHandleReverseIndex,
    'N'.charCode: _escHandleSingleShift2,
    'O'.charCode: _escHandleSingleShift3,
    'P'.charCode: _escHandleStringControl, // DCS
    'X'.charCode: _escHandleStringControl, // SOS
    'Z'.charCode: _escHandleIdentifyTerminal,
    '^'.charCode: _escHandleStringControl, // PM
    '_'.charCode: _escHandleStringControl, // APC
    'c'.charCode: _escHandleResetTerminal,
    '#'.charCode: _escHandleHash,
    '%'.charCode: _escHandleDesignateCodingSystem,
    '('.charCode: _escHandleDesignateCharset0, //  SCS - G0
    ')'.charCode: _escHandleDesignateCharset1, //  SCS - G1
    '*'.charCode: _escHandleDesignateCharset2,
    '+'.charCode: _escHandleDesignateCharset3,
    '-'.charCode: _escHandleDesignateCharset1,
    '.'.charCode: _escHandleDesignateCharset2,
    '/'.charCode: _escHandleDesignateCharset3,
    '<'.charCode: _escHandleEnterAnsiMode,
    '='.charCode: _escHandleSetAppKeypadMode,
    '>'.charCode: _escHandleResetAppKeypadMode,
  });

  /// `ESC SP F`/`ESC SP G` select 7-bit/8-bit C1 controls (S7C1T/S8C1T).
  ///
  /// Both forms of C1 controls are accepted by this parser, so the sequence is
  /// consumed without changing runtime state.
  bool _escHandleSpace() {
    return _consumeEscapeFinalByte() != null;
  }

  /// `ESC 6` Back Index (DECBI)
  bool _escHandleBackIndex() {
    handler.backIndex();
    return true;
  }

  /// `ESC 9` Forward Index (DECFI)
  bool _escHandleForwardIndex() {
    handler.forwardIndex();
    return true;
  }

  /// `ESC 7` Save Cursor (DECSC)
  ///
  /// https://terminalguide.namepad.de/seq/a_esc_a7/
  bool _escHandleSaveCursor() {
    handler.saveCursor();
    return true;
  }

  /// `ESC 8` Restore Cursor (DECRC)
  ///
  /// https://terminalguide.namepad.de/seq/a_esc_a8/
  bool _escHandleRestoreCursor() {
    handler.restoreCursor();
    return true;
  }

  /// `ESC D` Index (IND)
  ///
  /// https://terminalguide.namepad.de/seq/a_esc_cd/
  bool _escHandleIndex() {
    handler.index();
    return true;
  }

  /// `ESC E` Next Line (NEL)
  ///
  /// https://terminalguide.namepad.de/seq/a_esc_ce/
  bool _escHandleNextLine() {
    handler.nextLine();
    return true;
  }

  /// `ESC H` Horizontal Tab Set (HTS)
  ///
  /// https://terminalguide.namepad.de/seq/a_esc_ch/
  bool _escHandleTabSet() {
    handler.setTapStop();
    return true;
  }

  /// `ESC M` Reverse Index (RI)
  ///
  /// https://terminalguide.namepad.de/seq/a_esc_cm/
  bool _escHandleReverseIndex() {
    handler.reverseIndex();
    return true;
  }

  bool _escHandleDesignateCodingSystem() {
    final code = _consumeEscapeFinalByte();
    if (code == null) return false;
    return true;
  }

  int? _consumeEscapeFinalByte() {
    while (true) {
      if (_queue.isEmpty) return null;
      final char = _queue.consume();

      if (_isCancelControl(char)) {
        return _escapeSequenceCanceled;
      }

      if (char == Ascii.ESC) {
        _queue.rollback();
        return _escapeSequenceCanceled;
      }

      if (char == Ascii.NULL || char == Ascii.DEL) {
        continue;
      }

      if (char > Ascii.NULL && char < Ascii.space) {
        _processSequenceControl(char);
        continue;
      }

      return char;
    }
  }

  bool _escHandleSingleShift2() {
    handler.singleShift(2);
    return true;
  }

  bool _escHandleSingleShift3() {
    handler.singleShift(3);
    return true;
  }

  bool _escHandleDesignateCharset0() {
    return _escHandleDesignateCharset(0);
  }

  bool _escHandleDesignateCharset1() {
    return _escHandleDesignateCharset(1);
  }

  bool _escHandleDesignateCharset2() {
    return _escHandleDesignateCharset(2);
  }

  bool _escHandleDesignateCharset3() {
    return _escHandleDesignateCharset(3);
  }

  bool _escHandleDesignateCharset(int charset) {
    final name = _consumeEscapeFinalByte();
    if (name == null) return false;
    if (name != _escapeSequenceCanceled) {
      handler.designateCharset(charset, name);
    }
    return true;
  }

  /// `ESC =` Set Application Keypad Mode (DECKPAM)
  ///
  /// https://terminalguide.namepad.de/seq/a_esc_x3d_equals/
  bool _escHandleStringControl() {
    return _consumeStringControl();
  }

  /// `ESC <` Exit VT52 mode and enter ANSI mode.
  bool _escHandleEnterAnsiMode() {
    handler.setAnsiMode(true);
    return true;
  }

  /// `ESC Z` Identify Terminal (DECID), obsolete alias for primary DA.
  bool _escHandleIdentifyTerminal() {
    handler.sendPrimaryDeviceAttributes();
    return true;
  }

  /// `ESC c` Reset to Initial State (RIS)
  bool _escHandleResetTerminal() {
    handler.resetTerminal();
    return true;
  }

  bool _escHandleHash() {
    final code = _consumeEscapeFinalByte();
    if (code == null) return false;
    if (code == Ascii.num8) {
      handler.screenAlignmentPattern();
    }
    return true;
  }

  bool _escHandleSetAppKeypadMode() {
    handler.setAppKeypadMode(true);
    return true;
  }

  /// `ESC >` Reset Application Keypad Mode (DECKPNM)
  ///
  /// https://terminalguide.namepad.de/seq/a_esc_x3c_greater_than/
  bool _escHandleResetAppKeypadMode() {
    handler.setAppKeypadMode(false);
    return true;
  }

  bool _escHandleCSI() {
    final consumed = _consumeCsi();
    if (!consumed) return false;

    if (_csi.finalByte == 0) {
      return true;
    }

    if (_csi.intermediates.isNotEmpty &&
        _csi.finalByte != Ascii.p &&
        _csi.finalByte != Ascii.q) {
      handler.unknownCSI(_csi.finalByte);
      return true;
    }

    if (_csi.prefix != null && !_isSupportedPrefixedCsi()) {
      handler.unknownCSI(_csi.finalByte);
      return true;
    }

    final csiHandler = _csiHandlers[_csi.finalByte];

    if (csiHandler == null) {
      handler.unknownCSI(_csi.finalByte);
    } else {
      csiHandler();
    }

    return true;
  }

  /// The last parsed [_Csi]. This is a mutable singletion by design to reduce
  /// object allocations.
  final _csi = _Csi(
    finalByte: 0,
    params: [],
    separators: [],
    intermediates: [],
  );

  /// The longest CSI read, in runes.
  static const maxCsiLength = 1024;

  /// The largest value a CSI parameter takes.
  static const maxParam = 65535;

  /// Parse a CSI from the head of the queue. Return false if the CSI isn't
  /// complete. After a CSI is successfully parsed, [_csi] is updated.
  bool _consumeCsi() {
    if (_queue.isEmpty) {
      return false;
    }

    _csi.params.clear();
    _csi.separators.clear();
    _csi.intermediates.clear();

    // test whether the csi is a `CSI ? Ps ...` or `CSI Ps ...`
    final prefix = _queue.peek();
    if (prefix >= Ascii.lessThan && prefix <= Ascii.questionMark) {
      _csi.prefix = prefix;
      _queue.consume();
    } else {
      _csi.prefix = null;
    }

    var param = 0;
    var hasParam = false;
    var length = 0;
    while (true) {
      // The sequence isn't completed, just ignore it.
      if (_queue.isEmpty) {
        return false;
      }

      final char = _queue.consume();

      // Longer than any real one. Read again from its start on every write
      // while it lasts, so the rest is dropped as it comes instead.
      if (++length > maxCsiLength) {
        _csi.finalByte = 0;
        _queue.rollback();
        _discarding = _Discard.csi;
        return true;
      }

      if (_isCancelControl(char)) {
        _csi.finalByte = 0;
        return true;
      }

      if (char == Ascii.ESC) {
        _queue.rollback();
        _csi.finalByte = 0;
        return true;
      }

      if (char > Ascii.NULL && char < Ascii.space) {
        _processSequenceControl(char);
        continue;
      }

      if (char == Ascii.semicolon || char == Ascii.colon) {
        _csi.separators.add(char);
        _csi.params.add(hasParam ? param : 0);
        param = 0;
        hasParam = false;
        continue;
      }

      if (char >= Ascii.num0 && char <= Ascii.num9) {
        hasParam = true;
        // Capped as xterm caps them: a count is looped over, and a larger
        // one only stalls the terminal or overflows.
        param = min(param * 10 + char - Ascii.num0, maxParam);
        continue;
      }

      if (char > Ascii.NULL && char < Ascii.num0) {
        _csi.intermediates.add(char);
        continue;
      }

      if (char >= Ascii.atSign && char <= Ascii.tilde) {
        if (hasParam || _csi.params.isNotEmpty) {
          _csi.params.add(hasParam ? param : 0);
        }

        _csi.finalByte = char;
        return true;
      }
    }
  }

  bool _isSupportedPrefixedCsi() {
    switch (_csi.finalByte) {
      case Ascii.c:
        return _csi.prefix == Ascii.greaterThan || _csi.prefix == Ascii.equal;
      case Ascii.h:
      case Ascii.l:
      case Ascii.n:
      case Ascii.p:
      case Ascii.r:
      case Ascii.s:
      case Ascii.J:
      case Ascii.K:
        return _csi.prefix == Ascii.questionMark;
      default:
        return false;
    }
  }

  late final _csiHandlers = FastLookupTable<_CsiHandler>({
    '`'.codeUnitAt(0): _csiHandleCursorHorizontalAbsolute,
    'a'.codeUnitAt(0): _csiHandleCursorForward,
    'b'.codeUnitAt(0): _csiHandleRepeatPreviousCharacter,
    'c'.codeUnitAt(0): _csiHandleSendDeviceAttributes,
    'd'.codeUnitAt(0): _csiHandleLinePositionAbsolute,
    'e'.codeUnitAt(0): _csiHandleCursorDown,
    'f'.codeUnitAt(0): _csiHandleCursorPosition,
    'g'.codeUnitAt(0): _csiHandelClearTabStop,
    'h'.codeUnitAt(0): _csiHandleMode,
    'l'.codeUnitAt(0): _csiHandleMode,
    'm'.codeUnitAt(0): _csiHandleSgr,
    'n'.codeUnitAt(0): _csiHandleDeviceStatusReport,
    'p'.codeUnitAt(0): _csiHandleSoftReset,
    'q'.codeUnitAt(0): _csiHandleSetCursorShape,
    'r'.codeUnitAt(0): _csiHandleSetMargins,
    's'.codeUnitAt(0): _csiHandleSaveCursor,
    't'.codeUnitAt(0): _csiWindowManipulation,
    'u'.codeUnitAt(0): _csiHandleRestoreCursor,
    'A'.codeUnitAt(0): _csiHandleCursorUp,
    'B'.codeUnitAt(0): _csiHandleCursorDown,
    'C'.codeUnitAt(0): _csiHandleCursorForward,
    'D'.codeUnitAt(0): _csiHandleCursorBackward,
    'E'.codeUnitAt(0): _csiHandleCursorNextLine,
    'F'.codeUnitAt(0): _csiHandleCursorPrecedingLine,
    'G'.codeUnitAt(0): _csiHandleCursorHorizontalAbsolute,
    'H'.codeUnitAt(0): _csiHandleCursorPosition,
    'I'.codeUnitAt(0): _csiHandleCursorForwardTab,
    'J'.codeUnitAt(0): _csiHandleEraseDisplay,
    'K'.codeUnitAt(0): _csiHandleEraseLine,
    'L'.codeUnitAt(0): _csiHandleInsertLines,
    'M'.codeUnitAt(0): _csiHandleDeleteLines,
    'P'.codeUnitAt(0): _csiHandleDelete,
    'S'.codeUnitAt(0): _csiHandleScrollUp,
    'T'.codeUnitAt(0): _csiHandleScrollDown,
    'X'.codeUnitAt(0): _csiHandleEraseCharacters,
    'Z'.codeUnitAt(0): _csiHandleCursorBackwardTab,
    '@'.codeUnitAt(0): _csiHandleInsertBlankCharacters,
  });

  /// `ESC [ Ps b` Repeat Previous Character (REP)
  ///
  /// https://terminalguide.namepad.de/seq/csi_sb/
  void _csiHandleRepeatPreviousCharacter() {
    var amount = 1;

    if (_csi.params.isNotEmpty) {
      amount = _csi.params[0];
      if (amount == 0) amount = 1;
    }

    handler.repeatPreviousCharacter(amount);
  }

  /// `ESC [ Ps c` Device Attributes (DA)
  ///
  /// https://terminalguide.namepad.de/seq/csi_sc/
  void _csiHandleSendDeviceAttributes() {
    final params = _csi.params;
    final isDefaultRequest =
        params.isEmpty || params.length == 1 && params[0] == 0;
    if (!isDefaultRequest) {
      return;
    }

    switch (_csi.prefix) {
      case null:
        return handler.sendPrimaryDeviceAttributes();
      case Ascii.greaterThan:
        return handler.sendSecondaryDeviceAttributes();
      case Ascii.equal:
        return handler.sendTertiaryDeviceAttributes();
    }
  }

  /// `ESC [ Ps d` Cursor Vertical Position Absolute (VPA)
  ///
  /// https://terminalguide.namepad.de/seq/csi_sd/
  void _csiHandleLinePositionAbsolute() {
    final y = _paramOrDefault(0, 1);

    handler.setCursorY(y - 1);
  }

  /// `ESC [ Ps ; Ps f` Alias: Set Cursor Position
  ///
  /// https://terminalguide.namepad.de/seq/csi_sf/
  void _csiHandleCursorPosition() {
    final row = _paramOrDefault(0, 1);
    final col = _paramOrDefault(1, 1);

    handler.setCursor(col - 1, row - 1);
  }

  /// `ESC [ Ps g` Tab Clear (TBC)
  ///
  /// https://terminalguide.namepad.de/seq/csi_sg/
  void _csiHandelClearTabStop() {
    var cmd = 0;

    if (_csi.params.isNotEmpty) {
      cmd = _csi.params[0];
    }

    switch (cmd) {
      case 0:
        return handler.clearTabStopUnderCursor();
      case 3:
        return handler.clearAllTabStops();
    }
  }

  /// - `ESC [ [ Pm ] h Set Mode (SM)` https://terminalguide.namepad.de/seq/csi_sm/
  /// - `ESC [ ? [ Pm ] h` Set Mode (?) (SM) https://terminalguide.namepad.de/seq/csi_sh__p/
  /// - `ESC [ [ Pm ] l` Reset Mode (RM) https://terminalguide.namepad.de/seq/csi_rm/
  /// - `ESC [ ? [ Pm ] l` Reset Mode (?) (RM) https://terminalguide.namepad.de/seq/csi_sl__p/
  void _csiHandleMode() {
    final isEnabled = _csi.finalByte == Ascii.h;

    final isDecModes = _csi.prefix == Ascii.questionMark;

    if (isDecModes) {
      for (var mode in _csi.params) {
        _setDecMode(mode, isEnabled);
      }
    } else {
      for (var mode in _csi.params) {
        _setMode(mode, isEnabled);
      }
    }
  }

  /// `ESC [ [ Ps ] m` Select Graphic Rendition (SGR)
  ///
  /// https://terminalguide.namepad.de/seq/csi_sm/
  void _csiHandleSgr() {
    final params = _csi.params;

    if (params.isEmpty) {
      return handler.resetCursorStyle();
    }

    for (var i = 0; i < params.length; i++) {
      final param = params[i];
      final nextIndex =
          _handleBasicStyles(param, i) ??
          _handleForegroundColor(params, i) ??
          _handleBackgroundColor(params, i) ??
          _skipExtendedColorIfNeeded(param, i);

      if (nextIndex != null) {
        i = nextIndex;
        continue;
      }

      handler.unsupportedStyle(param);
    }
  }

  int? _handleBasicStyles(int param, int index) {
    switch (param) {
      case 0:
        handler.resetCursorStyle();
      case 1:
        handler.setCursorBold();
      case 2:
        handler.setCursorFaint();
      case 3:
        handler.setCursorItalic();
      case 4:
        if (_isColonSubParam(index, 0)) {
          handler.unsetCursorUnderline();
        } else {
          handler.setCursorUnderline();
        }
        return _skipColonSubParams(index);
      case 5:
      case 6:
        handler.setCursorBlink();
      case 7:
        handler.setCursorInverse();
      case 8:
        handler.setCursorInvisible();
      case 9:
        handler.setCursorStrikethrough();
      case 21:
        handler.setCursorUnderline();
      case 22:
        handler.unsetCursorBold();
        handler.unsetCursorFaint();
      case 23:
        handler.unsetCursorItalic();
      case 24:
        handler.unsetCursorUnderline();
      case 25:
        handler.unsetCursorBlink();
      case 27:
        handler.unsetCursorInverse();
      case 28:
        handler.unsetCursorInvisible();
      case 29:
        handler.unsetCursorStrikethrough();
      case 53:
        handler.setCursorOverline();
      case 55:
        handler.unsetCursorOverline();
      default:
        return null;
    }
    return index;
  }

  int? _handleForegroundColor(List<int> params, int index) {
    switch (params[index]) {
      case 30:
        handler.setForegroundColor16(NamedColor.black);
      case 31:
        handler.setForegroundColor16(NamedColor.red);
      case 32:
        handler.setForegroundColor16(NamedColor.green);
      case 33:
        handler.setForegroundColor16(NamedColor.yellow);
      case 34:
        handler.setForegroundColor16(NamedColor.blue);
      case 35:
        handler.setForegroundColor16(NamedColor.magenta);
      case 36:
        handler.setForegroundColor16(NamedColor.cyan);
      case 37:
        handler.setForegroundColor16(NamedColor.white);
      case 38:
        return _handleForegroundExtendedColor(params, index);
      case 39:
        handler.resetForeground();
      case 90:
        handler.setForegroundColor16(NamedColor.brightBlack);
      case 91:
        handler.setForegroundColor16(NamedColor.brightRed);
      case 92:
        handler.setForegroundColor16(NamedColor.brightGreen);
      case 93:
        handler.setForegroundColor16(NamedColor.brightYellow);
      case 94:
        handler.setForegroundColor16(NamedColor.brightBlue);
      case 95:
        handler.setForegroundColor16(NamedColor.brightMagenta);
      case 96:
        handler.setForegroundColor16(NamedColor.brightCyan);
      case 97:
        handler.setForegroundColor16(NamedColor.brightWhite);
      default:
        return null;
    }
    return index;
  }

  int _handleForegroundExtendedColor(List<int> params, int index) {
    if (index + 1 >= params.length) return index;

    switch (params[index + 1]) {
      case 2:
        final nextIndex = _readRgbColor(
          params,
          index,
          handler.setForegroundColorRgb,
        );
        return nextIndex;
      case 5:
        if (index + 2 >= params.length) return index + 1;
        handler.setForegroundColor256(params[index + 2]);
        return index + 2;
      default:
        return index + 1;
    }
  }

  int? _handleBackgroundColor(List<int> params, int index) {
    switch (params[index]) {
      case 40:
        handler.setBackgroundColor16(NamedColor.black);
      case 41:
        handler.setBackgroundColor16(NamedColor.red);
      case 42:
        handler.setBackgroundColor16(NamedColor.green);
      case 43:
        handler.setBackgroundColor16(NamedColor.yellow);
      case 44:
        handler.setBackgroundColor16(NamedColor.blue);
      case 45:
        handler.setBackgroundColor16(NamedColor.magenta);
      case 46:
        handler.setBackgroundColor16(NamedColor.cyan);
      case 47:
        handler.setBackgroundColor16(NamedColor.white);
      case 48:
        return _handleBackgroundExtendedColor(params, index);
      case 49:
        handler.resetBackground();
      case 100:
        handler.setBackgroundColor16(NamedColor.brightBlack);
      case 101:
        handler.setBackgroundColor16(NamedColor.brightRed);
      case 102:
        handler.setBackgroundColor16(NamedColor.brightGreen);
      case 103:
        handler.setBackgroundColor16(NamedColor.brightYellow);
      case 104:
        handler.setBackgroundColor16(NamedColor.brightBlue);
      case 105:
        handler.setBackgroundColor16(NamedColor.brightMagenta);
      case 106:
        handler.setBackgroundColor16(NamedColor.brightCyan);
      case 107:
        handler.setBackgroundColor16(NamedColor.brightWhite);
      default:
        return null;
    }
    return index;
  }

  int _handleBackgroundExtendedColor(List<int> params, int index) {
    if (index + 1 >= params.length) return index;

    switch (params[index + 1]) {
      case 2:
        final nextIndex = _readRgbColor(
          params,
          index,
          handler.setBackgroundColorRgb,
        );
        return nextIndex;
      case 5:
        if (index + 2 >= params.length) return index + 1;
        handler.setBackgroundColor256(params[index + 2]);
        return index + 2;
      default:
        return index + 1;
    }
  }

  int _readRgbColor(
    List<int> params,
    int index,
    void Function(int r, int g, int b) setColor,
  ) {
    if (_hasColonColorSpace(index)) {
      setColor(params[index + 3], params[index + 4], params[index + 5]);
      return index + 5;
    }
    if (index + 4 >= params.length) return params.length;

    setColor(params[index + 2], params[index + 3], params[index + 4]);
    return index + 4;
  }

  int? _skipExtendedColorIfNeeded(int param, int index) {
    switch (param) {
      case 58:
        return _skipUnsupportedExtendedColor(index);
      case 59:
        return index;
      default:
        return null;
    }
  }

  /// `ESC [ Ps n` Device Status Report [Dispatch] (DSR)
  ///
  /// https://terminalguide.namepad.de/seq/csi_sn/
  void _csiHandleDeviceStatusReport() {
    if (_csi.params.length != 1) return;

    switch (_csi.params[0]) {
      case 5:
        if (_csi.prefix == null) {
          return handler.sendOperatingStatus();
        }
        return;
      case 6:
        if (_csi.prefix == Ascii.questionMark) {
          return handler.sendExtendedCursorPosition();
        }
        if (_csi.prefix == null) {
          return handler.sendCursorPosition();
        }
        return;
      case 996:
        if (_csi.prefix == Ascii.questionMark) {
          return handler.sendColorScheme();
        }
        return;
    }
  }

  /// `ESC [ Ps SP q` Set Cursor Style (DECSCUSR)
  void _csiHandleSetCursorShape() {
    if (_csi.intermediates.length == 1 &&
        _csi.intermediates[0] == Ascii.space) {
      handler.setCursorShape(_paramOrDefault(0, 0));
    } else {
      handler.unknownCSI(_csi.finalByte);
    }
  }

  /// `ESC [ ! p` Soft Terminal Reset (DECSTR) and
  /// `ESC [ [ ? ] Ps $ p` Request Mode (DECRQM).
  void _csiHandleSoftReset() {
    if (_csi.prefix == null &&
        _csi.intermediates.length == 1 &&
        _csi.intermediates[0] == Ascii.exclamationMark) {
      handler.softResetTerminal();
    } else if ((_csi.prefix == null || _csi.prefix == Ascii.questionMark) &&
        _csi.intermediates.length == 1 &&
        _csi.intermediates[0] == Ascii.dollarSign &&
        _csi.params.length <= 1) {
      final mode = _csi.params.isEmpty ? 0 : _csi.params[0];
      handler.requestMode(mode, isPrivate: _csi.prefix == Ascii.questionMark);
    } else {
      handler.unknownCSI(_csi.finalByte);
    }
  }

  /// `ESC [ Ps ; Ps r` Set Top and Bottom Margins (DECSTBM) and
  /// `ESC [ ? Pm r` Restore DEC Private Mode Values (XTRESTORE).
  ///
  /// https://terminalguide.namepad.de/seq/csi_sr/
  void _csiHandleSetMargins() {
    if (_csi.prefix == Ascii.questionMark) {
      if (_csi.intermediates.isNotEmpty) {
        handler.unknownCSI(_csi.finalByte);
        return;
      }
      if (handler case final ExtendedEscapeHandler ext) {
        for (final mode in List<int>.of(_csi.params)) {
          ext.restoreDecMode(mode);
        }
      } else {
        handler.unknownCSI(_csi.finalByte);
      }
      return;
    }

    var top = 1;
    int? bottom;

    if (_csi.params.length > 2) return;

    if (_csi.params.isNotEmpty) {
      top = _paramOrDefault(0, 1);

      if (_csi.params.length == 2 && _csi.params[1] != 0) {
        bottom = _csi.params[1] - 1;
      }
    }

    handler.setMargins(top - 1, bottom);
  }

  /// `ESC [ s` Save Cursor (SCOSC) and
  /// `ESC [ ? Pm s` Save DEC Private Mode Values (XTSAVE).
  void _csiHandleSaveCursor() {
    if (_csi.prefix == Ascii.questionMark) {
      if (_csi.intermediates.isNotEmpty) {
        handler.unknownCSI(_csi.finalByte);
        return;
      }
      if (handler case final ExtendedEscapeHandler ext) {
        for (final mode in List<int>.of(_csi.params)) {
          ext.saveDecMode(mode);
        }
      } else {
        handler.unknownCSI(_csi.finalByte);
      }
      return;
    }
    handler.saveCursor();
  }

  /// `ESC [ u` Restore Cursor (SCORC)
  void _csiHandleRestoreCursor() {
    handler.restoreCursor();
  }

  /// `ESC [ Ps t` Window operations [DISPATCH]
  ///
  /// https://terminalguide.namepad.de/seq/csi_st/
  void _csiWindowManipulation() {
    // The sequence needs at least one parameter.
    if (_csi.params.isEmpty) {
      return;
    }
    // Most the commands in this group are either of the scope of this package,
    // or should be disabled for security risks.
    switch (_csi.params.first) {
      // Window handling is currently not in the scope of the package.
      case 1: // Restore Terminal Window (show window if minimized)
      case 2: // Minimize Terminal Window
      case 3: // Set Terminal Window Position
      case 4: // Set Terminal Window Size in Pixels
      case 5: // Raise Terminal Window
      case 6: // Lower Terminal Window
      case 7: // Refresh/Redraw Terminal Window
        return;
      // Not taken from the remote end: the view decides the size, and a
      // program could otherwise make the terminal any size at all. xterm
      // also refuses it unless `allowWindowOps` is set.
      case 8: // Set Terminal Window Size (in characters)
        return;
      // Window handling is currently no in the scope of the package.
      case 9: // Maximize Terminal Window
      case 10: // Alias: Maximize Terminal Window
      case 11: // Report Terminal Window State
      case 13: // Report Terminal Window Position
      case 14: // Report Terminal Window Size in Pixels
      case 15: // Report Screen Size in Pixels
      case 16: // Report Cell Size in Pixels
        return;
      case 18: // Report Terminal Size (in characters)
        handler.sendSize();
        return;
      // Screen handling is currently no in the scope of the package.
      case 19: // Report Screen Size (in characters)
      // Disabled as these can a security risk.
      case 20: // Get Icon Title
      case 21: // Get Terminal Title
      // Not implemented.
      case 22: // Push Terminal Title
      case 23: // Pop Terminal Title
        return;
      // Unknown CSI.
      default:
        return;
    }
  }

  /// `ESC [ Ps A` Cursor Up (CUU)
  ///
  /// https://terminalguide.namepad.de/seq/csi_ca/
  void _csiHandleCursorUp() {
    var amount = 1;

    if (_csi.params.isNotEmpty) {
      amount = _csi.params[0];
      if (amount == 0) amount = 1;
    }

    handler.moveCursorY(-amount);
  }

  /// `ESC [ Ps B` Cursor Down (CUD)
  ///
  /// https://terminalguide.namepad.de/seq/csi_cb/
  void _csiHandleCursorDown() {
    var amount = 1;

    if (_csi.params.isNotEmpty) {
      amount = _csi.params[0];
      if (amount == 0) amount = 1;
    }

    handler.moveCursorY(amount);
  }

  /// `ESC [ Ps C` Cursor Right (CUF)
  ///
  /// Cursor Right (CUF)
  void _csiHandleCursorForward() {
    var amount = 1;

    if (_csi.params.isNotEmpty) {
      amount = _csi.params[0];
      if (amount == 0) amount = 1;
    }

    handler.moveCursorX(amount);
  }

  /// `ESC [ Ps D` Cursor Left (CUB)
  ///
  /// https://terminalguide.namepad.de/seq/csi_cd/
  void _csiHandleCursorBackward() {
    var amount = 1;

    if (_csi.params.isNotEmpty) {
      amount = _csi.params[0];
      if (amount == 0) amount = 1;
    }

    handler.moveCursorX(-amount);
  }

  /// `ESC [ Ps E` Cursor Next Line (CNL)
  ///
  /// https://terminalguide.namepad.de/seq/csi_ce/
  void _csiHandleCursorNextLine() {
    var amount = 1;

    if (_csi.params.isNotEmpty) {
      amount = _csi.params[0];
      if (amount == 0) amount = 1;
    }

    handler.cursorNextLine(amount);
  }

  /// `ESC [ Ps F` Cursor Previous Line (CPL)
  ///
  /// https://terminalguide.namepad.de/seq/csi_cf/
  void _csiHandleCursorPrecedingLine() {
    var amount = 1;

    if (_csi.params.isNotEmpty) {
      amount = _csi.params[0];
      if (amount == 0) amount = 1;
    }

    handler.cursorPrecedingLine(amount);
  }

  void _csiHandleCursorHorizontalAbsolute() {
    var x = 1;

    if (_csi.params.isNotEmpty) {
      x = _csi.params[0];
      if (x == 0) x = 1;
    }

    handler.setCursorX(x - 1);
  }

  /// `ESC [ Ps I` Cursor Forward Tabulation (CHT)
  ///
  /// Moves the cursor to the next tab stop [amount] times.
  void _csiHandleCursorForwardTab() {
    final amount = _paramOrDefault(0, 1);
    for (var i = 0; i < amount; i++) {
      handler.tab();
    }
  }

  /// `ESC [ Ps Z` Cursor Backward Tabulation (CBT)
  ///
  /// Moves the cursor to the previous tab stop [amount] times.
  void _csiHandleCursorBackwardTab() {
    handler.backTab(_paramOrDefault(0, 1));
  }

  /// ESC [ Ps J Erase Display [Dispatch] (ED)
  ///
  /// https://terminalguide.namepad.de/seq/csi_cj/
  void _csiHandleEraseDisplay() {
    var cmd = 0;

    if (_csi.params.isNotEmpty) {
      cmd = _csi.params[0];
    }

    switch (cmd) {
      case 0:
        return handler.eraseDisplayBelow();
      case 1:
        return handler.eraseDisplayAbove();
      case 2:
        return handler.eraseDisplay();
      case 3:
        return handler.eraseScrollbackOnly();
    }
  }

  /// `ESC [ Ps K` Erase Line [Dispatch] (EL)
  ///
  /// https://terminalguide.namepad.de/seq/csi_ck/
  void _csiHandleEraseLine() {
    var cmd = 0;

    if (_csi.params.isNotEmpty) {
      cmd = _csi.params[0];
    }

    switch (cmd) {
      case 0:
        return handler.eraseLineRight();
      case 1:
        return handler.eraseLineLeft();
      case 2:
        return handler.eraseLine();
    }
  }

  /// `ESC [ Ps L` Insert Line (IL)
  ///
  /// https://terminalguide.namepad.de/seq/csi_cl/
  void _csiHandleInsertLines() {
    var amount = 1;

    amount = _paramOrDefault(0, amount);

    handler.insertLines(amount);
  }

  /// ESC [ Ps M Delete Line (DL)
  ///
  /// https://terminalguide.namepad.de/seq/csi_cm/
  void _csiHandleDeleteLines() {
    var amount = 1;

    amount = _paramOrDefault(0, amount);

    handler.deleteLines(amount);
  }

  /// ESC [ Ps P Delete Character (DCH)
  ///
  /// https://terminalguide.namepad.de/seq/csi_cp/
  void _csiHandleDelete() {
    var amount = 1;

    amount = _paramOrDefault(0, amount);

    handler.deleteChars(amount);
  }

  /// `ESC [ Ps S` Scroll Up (SU)
  ///
  /// https://terminalguide.namepad.de/seq/csi_cs/
  void _csiHandleScrollUp() {
    var amount = 1;

    amount = _paramOrDefault(0, amount);

    handler.scrollUp(amount);
  }

  /// `ESC [ Ps T `Scroll Down (SD)
  ///
  /// https://terminalguide.namepad.de/seq/csi_ct_1param/
  void _csiHandleScrollDown() {
    if (_csi.params.length > 1) {
      handler.unknownCSI(_csi.finalByte);
      return;
    }

    var amount = 1;

    amount = _paramOrDefault(0, amount);

    handler.scrollDown(amount);
  }

  /// `ESC [ Ps X` Erase Character (ECH)
  ///
  /// https://terminalguide.namepad.de/seq/csi_cx/
  void _csiHandleEraseCharacters() {
    var amount = 1;

    amount = _paramOrDefault(0, amount);

    handler.eraseChars(amount);
  }

  /// `ESC [ Ps @` Insert Blanks (ICH)
  ///
  /// https://terminalguide.namepad.de/seq/csi_x40_at/
  ///
  /// Inserts amount spaces at current cursor position moving existing cell
  /// contents to the right. The contents of the amount right-most columns in
  /// the scroll region are lost. The cursor position is not changed.
  void _csiHandleInsertBlankCharacters() {
    var amount = 1;

    amount = _paramOrDefault(0, amount);

    handler.insertBlankChars(amount);
  }

  bool _hasColonColorSpace(int index) {
    return index + 5 < _csi.params.length &&
        index + 4 < _csi.separators.length &&
        _csi.separators[index] == Ascii.colon &&
        _csi.separators[index + 1] == Ascii.colon &&
        _csi.separators[index + 2] == Ascii.colon &&
        _csi.separators[index + 3] == Ascii.colon &&
        _csi.separators[index + 4] == Ascii.colon;
  }

  int _skipUnsupportedExtendedColor(int index) {
    if (index + 1 >= _csi.params.length) {
      return index;
    }

    switch (_csi.params[index + 1]) {
      case 2:
        if (_hasColonColorSpace(index)) {
          return index + 5;
        }
        if (index + 4 < _csi.params.length) {
          return index + 4;
        }
        return _csi.params.length;
      case 5:
        final end = index + 2;
        return end < _csi.params.length ? end : _csi.params.length;
      default:
        return index + 1;
    }
  }

  int _skipColonSubParams(int index) {
    while (index < _csi.separators.length &&
        _csi.separators[index] == Ascii.colon) {
      index++;
    }
    return index;
  }

  bool _isColonSubParam(int index, int value) {
    return index < _csi.separators.length &&
        _csi.separators[index] == Ascii.colon &&
        index + 1 < _csi.params.length &&
        _csi.params[index + 1] == value;
  }

  int _paramOrDefault(int index, int defaultValue) {
    if (index >= _csi.params.length || _csi.params[index] == 0) {
      return defaultValue;
    }
    return _csi.params[index];
  }

  void _setMode(int mode, bool enabled) {
    switch (mode) {
      case 4:
        return handler.setInsertMode(enabled);
      case 20:
        return handler.setLineFeedMode(enabled);
      default:
        return handler.setUnknownMode(mode, enabled);
    }
  }

  void _setDecMode(int mode, bool enabled) {
    switch (mode) {
      case 1:
        return handler.setCursorKeysMode(enabled);
      case 2:
        return handler.setAnsiMode(enabled);
      case 3:
        return handler.setColumnMode(enabled);
      case 5:
        return handler.setReverseDisplayMode(enabled);
      case 6:
        return handler.setOriginMode(enabled);
      case 7:
        return handler.setAutoWrapMode(enabled);
      case 9:
        return enabled
            ? handler.setMouseMode(MouseMode.clickOnly)
            : handler.setMouseMode(MouseMode.none);
      case 12:
      case 13:
        return handler.setCursorBlinkMode(enabled);
      case 25:
        return handler.setCursorVisibleMode(enabled);
      case 47:
        if (enabled) {
          return handler.useAltBuffer();
        } else {
          return handler.useMainBuffer();
        }
      case 66:
        return handler.setAppKeypadMode(enabled);
      case 1000:
        return enabled
            ? handler.setMouseMode(MouseMode.upDownScroll)
            : handler.setMouseMode(MouseMode.none);
      case 1001:
        return enabled
            ? handler.setMouseMode(MouseMode.upDownScroll)
            : handler.setMouseMode(MouseMode.none);
      case 1002:
        return enabled
            ? handler.setMouseMode(MouseMode.upDownScrollDrag)
            : handler.setMouseMode(MouseMode.none);
      case 1003:
        return enabled
            ? handler.setMouseMode(MouseMode.upDownScrollMove)
            : handler.setMouseMode(MouseMode.none);
      case 1004:
        return handler.setReportFocusMode(enabled);
      case 1005:
        return enabled
            ? handler.setMouseReportMode(MouseReportMode.utf)
            : handler.setMouseReportMode(MouseReportMode.normal);
      case 1006:
        return enabled
            ? handler.setMouseReportMode(MouseReportMode.sgr)
            : handler.setMouseReportMode(MouseReportMode.normal);
      case 1007:
        return handler.setAltBufferMouseScrollMode(enabled);
      case 1015:
        return enabled
            ? handler.setMouseReportMode(MouseReportMode.urxvt)
            : handler.setMouseReportMode(MouseReportMode.normal);
      case 1047:
        if (enabled) {
          handler.useAltBuffer();
        } else {
          handler.clearAltBuffer();
          handler.useMainBuffer();
        }
        return;
      case 1048:
        if (enabled) {
          return handler.saveCursor();
        } else {
          return handler.restoreCursor();
        }
      case 1049:
        if (enabled) {
          handler.saveCursor();
          handler.clearAltBuffer();
          handler.useAltBuffer();
        } else {
          handler.useMainBuffer();
          handler.restoreCursor();
        }
        return;
      case 2004:
        return handler.setBracketedPasteMode(enabled);
      case 2031:
        return handler.setColorSchemeUpdatesMode(enabled);
      default:
        return handler.setUnknownDecMode(mode, enabled);
    }
  }

  /// Parse a OSC sequence from the queue. Returns true if a sequence was
  /// found and handled.
  bool _escHandleOSC() {
    final consumed = _consumeOsc();
    if (!consumed) {
      return false;
    }
    // Read before any handler runs: a reply can write to the terminal
    // synchronously and parse a sequence of its own into this state.
    final osc = List<String>.of(_osc);
    final terminator = _oscTerminator;

    if (osc.isEmpty || (osc.length == 1 && osc[0].isEmpty)) {
      return true;
    }

    final ps0 = osc[0];
    if (_handleOscColorReset(ps0, osc.sublist(1))) {
      return true;
    }

    // Common OSCs
    if (osc.length >= 2) {
      final ps = osc[0];
      final pt = osc.sublist(1).join(';');

      switch (ps) {
        case '0':
          handler.setTitle(pt);
          handler.setIconName(pt);
          return true;
        case '1':
          handler.setIconName(pt);
          return true;
        case '2':
          handler.setTitle(pt);
          return true;
      }

      final args = osc.sublist(1);
      if (ps == ProgramStatusReport.oscCode) {
        if (ProgramStatusReport.isQuery(args)) {
          handler.queryProgramStatus();
        } else if (ProgramStatusReport.parse(args) case final report?) {
          handler.terminalStatus(report);
        }
        // A refused report is dropped whole, as the spec requires.
        return true;
      }
      if (TerminalStatusEvent.fromOsc(ps, args) case final event?) {
        handler.terminalStatus(event);
        return true;
      }
      if ((ps == '10' || ps == '11' || ps == '12') &&
          _handleOscDynamicColor(int.parse(ps), args, terminator)) {
        return true;
      }
      if (ps == '4' && _handleOscPaletteColor(args, terminator)) {
        return true;
      }
    }

    // Private extensions
    handler.unknownOSC(osc[0], osc.sublist(1));

    return true;
  }

  bool _handleOscColorReset(String ps, List<String> args) {
    final ext = handler is ExtendedEscapeHandler
        ? handler as ExtendedEscapeHandler
        : null;
    if (ext == null) return false;
    if (ps == '110' || ps == '111' || ps == '112') {
      ext.resetDynamicColor(int.parse(ps) - 100);
      return true;
    }
    if (ps != '104') return false;
    if (args.isEmpty || (args.length == 1 && args[0].isEmpty)) {
      ext.resetAllPaletteColors();
      return true;
    }
    var handled = false;
    for (final arg in args) {
      if (arg.isEmpty) continue;
      final index = int.tryParse(arg);
      if (index == null || index < 0 || index > 255) continue;
      handled = true;
      ext.resetPaletteColor(index);
    }
    return handled;
  }

  bool _handleOscDynamicColor(
    int baseCode,
    List<String> args,
    OscTerminator terminator,
  ) {
    final ext = handler is ExtendedEscapeHandler
        ? handler as ExtendedEscapeHandler
        : null;
    var handled = false;
    var unknown = false;
    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      if (arg.isEmpty) continue;
      final code = baseCode + i;
      if (code > 12) {
        // Past 12 are colors this terminal does not have; skip their queries.
        if (arg != '?') unknown = true;
        continue;
      }
      if (arg == '?') {
        handled = true;
        handler.queryDynamicColor(code, terminator);
      } else if (ext != null) {
        final rgb = TerminalColorScheme.parseX11Color(arg);
        if (rgb != null) {
          handled = true;
          ext.setDynamicColor(code, rgb);
        } else {
          unknown = true;
        }
      } else {
        unknown = true;
      }
    }
    return handled && !unknown;
  }

  bool _handleOscPaletteColor(List<String> args, OscTerminator terminator) {
    final ext = handler is ExtendedEscapeHandler
        ? handler as ExtendedEscapeHandler
        : null;
    var handled = false;
    var unknown = false;
    var count = 0;
    for (var i = 0; i + 1 < args.length; i += 2) {
      final index = int.tryParse(args[i]);
      final spec = args[i + 1];
      if (spec.isEmpty) continue;
      if (index == null || index < 0 || index > 255) {
        if (spec != '?') unknown = true;
        continue;
      }
      if (spec == '?') {
        handled = true;
        if (count < _maxOsc4QueriesPerSequence) {
          count++;
          handler.queryPaletteColor(index, terminator);
        }
      } else if (ext != null) {
        final rgb = TerminalColorScheme.parseX11Color(spec);
        if (rgb != null) {
          handled = true;
          ext.setPaletteColor(index, rgb);
        } else {
          unknown = true;
        }
      } else {
        unknown = true;
      }
    }
    return handled && !unknown;
  }

  final _osc = <String>[];

  /// The longest OSC kept, in runes. Past this it is discarded up to its
  /// terminator.
  static const maxOscLength = 2 * 1024 * 1024;

  /// Caps replies generated from a single `OSC 4` sequence so repeated
  /// queries cannot amplify terminal output.
  static const _maxOsc4QueriesPerSequence = 256;

  /// What of a sequence is being dropped as it arrives.
  var _discarding = _Discard.none;

  /// Drops the rest of a sequence that is not kept. Returns false while its
  /// end has not arrived.
  bool _discard() {
    while (_queue.isNotEmpty) {
      final char = _queue.consume();
      if (_isCancelControl(char)) {
        _discarding = _Discard.none;
        return true;
      }
      if (char == Ascii.ESC) {
        if (_discarding != _Discard.csi) {
          if (_queue.isEmpty) {
            // Kept for the next write, which may complete ST.
            _queue.rollback();
            return false;
          }
          if (_queue.peek() == Ascii.backslash) {
            _queue.consume();
            _discarding = _Discard.none;
            return true;
          }
        }
        // Any other escape begins a sequence of its own, ending this one.
        _queue.rollback();
        _discarding = _Discard.none;
        return true;
      }
      switch (_discarding) {
        case _Discard.osc:
          if (char == Ascii.BEL || char == _c1StringTerminator) {
            _discarding = _Discard.none;
            return true;
          }
        case _Discard.string:
          if (char == _c1StringTerminator) {
            _discarding = _Discard.none;
            return true;
          }
        case _Discard.csi:
          if (char > Ascii.NULL && char < Ascii.space) {
            _processChar(char);
          } else if (char >= Ascii.atSign && char <= Ascii.tilde) {
            _discarding = _Discard.none;
            return true;
          }
        case _Discard.none:
          assert(false);
      }
    }
    return false;
  }

  /// DCS, SOS, PM and APC: none is acted on, so each is dropped as it
  /// arrives, up to its terminator.
  bool _consumeStringControl() {
    _discarding = _Discard.string;
    return true;
  }

  /// An OSC is read as it arrives, across writes: a large one, a clipboard
  /// write, was read again from its start on every write until it ended.
  var _oscInProgress = false;
  final _oscParam = StringBuffer();
  var _oscLength = 0;
  var _oscTerminator = OscTerminator.st;

  bool _consumeOsc() {
    if (!_oscInProgress) {
      _osc.clear();
      _oscParam.clear();
      _oscLength = 0;
      _oscInProgress = true;
    }

    while (true) {
      if (_queue.isEmpty) {
        return false;
      }

      final char = _queue.consume();
      if (++_oscLength > maxOscLength) {
        _endOsc(complete: false);
        _discarding = _Discard.osc;
        return true;
      }

      if (_isCancelControl(char)) {
        _endOsc(complete: false);
        return true;
      }

      // OSC terminates with BEL or 8-bit ST.
      if (char == Ascii.BEL) {
        _endOsc(complete: true, terminator: OscTerminator.bel);
        return true;
      }
      if (char == _c1StringTerminator) {
        _endOsc(complete: true, terminator: OscTerminator.st);
        return true;
      }

      /// OSC terminates with ST
      if (char == Ascii.ESC) {
        if (_queue.isEmpty) {
          // Left in the queue for the next write, which may complete ST.
          _queue.rollback();
          _oscLength--;
          return false;
        }

        if (_queue.consume() == Ascii.backslash) {
          _endOsc(complete: true, terminator: OscTerminator.st);
          return true;
        }

        // Any other escape ends the OSC, which is acted on with what it has,
        // and begins a sequence of its own: the DEC parser's `osc_end` on
        // leaving the string, as xterm.js has it.
        _queue.rollback(2);
        _endOsc(complete: true, terminator: OscTerminator.st);
        return true;
      }

      /// Parse next parameter
      if (char == Ascii.semicolon) {
        _osc.add(_oscParam.toString());
        _oscParam.clear();
        continue;
      }

      _oscParam.writeCharCode(char);
    }
  }

  void _endOsc({
    required bool complete,
    OscTerminator terminator = OscTerminator.st,
  }) {
    if (complete) {
      _osc.add(_oscParam.toString());
      _oscTerminator = terminator;
    } else {
      _osc.clear();
      _oscTerminator = OscTerminator.st;
    }
    _oscParam.clear();
    _oscInProgress = false;
  }
}

enum _Discard { none, osc, string, csi }

class _Csi {
  _Csi({
    required this.params,
    required this.separators,
    required this.intermediates,
    required this.finalByte,
  });

  int? prefix;

  List<int> params;

  /// Separators between adjacent [params]. Each entry is either `;` or `:`.
  List<int> separators;

  final List<int> intermediates;

  int finalByte;

  @override
  String toString() {
    return params.join(';') + String.fromCharCode(finalByte);
  }
}

/// Function that handles a sequence of characters that starts with an escape.
/// Returns [true] if the sequence was processed, [false] if it was not.
const _escapeSequenceCanceled = -1;

const _c1Index = 0x84;
const _c1SingleShift2 = 0x8e;
const _c1SingleShift3 = 0x8f;
const _c1NextLine = 0x85;
const _c1HorizontalTabSet = 0x88;
const _c1ReverseIndex = 0x8d;
const _c1DeviceControlString = 0x90;
const _c1StartOfString = 0x98;
const _c1ControlSequenceIntroducer = 0x9b;
const _c1StringTerminator = 0x9c;
const _c1OperatingSystemCommand = 0x9d;
const _c1PrivacyMessage = 0x9e;
const _c1ApplicationProgramCommand = 0x9f;

bool _isCancelControl(int char) {
  return char == Ascii.CAN || char == Ascii.SUB;
}

bool _isC1Control(int char) {
  return char >= 0x80 && char <= 0x9f;
}

bool _isC1StringControl(int char) {
  return char == _c1DeviceControlString ||
      char == _c1StartOfString ||
      char == _c1PrivacyMessage ||
      char == _c1ApplicationProgramCommand;
}

typedef _EscHandler = bool Function();

typedef _SbcHandler = void Function();

typedef _CsiHandler = void Function();
