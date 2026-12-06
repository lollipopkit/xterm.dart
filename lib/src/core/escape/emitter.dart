import 'package:xterm_plus/src/core/color_scheme.dart';

class EscapeEmitter {
  const EscapeEmitter();

  String primaryDeviceAttributes() {
    return '\x1b[?1;2c';
  }

  String secondaryDeviceAttributes() {
    const model = 0;
    const version = 0;
    return '\x1b[>$model;$version;0c';
  }

  String tertiaryDeviceAttributes() {
    return '\x1bP!|00000000\x1b\\';
  }

  String operatingStatus() {
    return '\x1b[0n';
  }

  String cursorPosition(int x, int y) {
    return '\x1b[${y + 1};${x + 1}R';
  }

  String extendedCursorPosition(int x, int y) {
    return '\x1b[?${y + 1};${x + 1}R';
  }

  /// [text] between the paste markers, with ESC and the 8-bit CSI dropped:
  /// a pasted `ESC [201~` would end the paste early and run the rest as
  /// typed.
  String bracketedPaste(String text) {
    final safe = text.replaceAll(_pasteEscapes, '');
    return '\x1b[200~$safe\x1b[201~';
  }

  static final _pasteEscapes = RegExp('[\x1b\x9b]');

  String size(int rows, int cols) {
    return '\x1b[8;$rows;${cols}t';
  }

  /// Formats a 24-bit `0xRRGGBB` color as X11 `rgb:RRRR/GGGG/BBBB`, expanding
  /// each 8-bit channel to 16 bits (`c * 0x0101`).
  String formatX11Rgb(int rgb) {
    String channel(int byte) =>
        (byte * 0x0101).toRadixString(16).padLeft(4, '0');
    final r = channel((rgb >> 16) & 0xFF);
    final g = channel((rgb >> 8) & 0xFF);
    final b = channel(rgb & 0xFF);
    return 'rgb:$r/$g/$b';
  }

  /// Reply to `OSC 10 / 11 / 12 ; ?`.
  String dynamicColorReport(
    int code,
    int rgb, {
    OscTerminator terminator = OscTerminator.st,
  }) {
    return '\x1b]$code;${formatX11Rgb(rgb)}${terminator.sequence}';
  }

  /// Reply to `OSC 4 ; index ; ?`.
  String paletteColorReport(
    int index,
    int rgb, {
    OscTerminator terminator = OscTerminator.st,
  }) {
    return '\x1b]4;$index;${formatX11Rgb(rgb)}${terminator.sequence}';
  }

  /// Reply to `CSI ? 996 n` and unsolicited DEC Mode 2031 updates.
  /// `1` reports dark mode, `2` reports light mode.
  String colorSchemeReport({required bool isDark}) {
    return '\x1b[?997;${isDark ? 1 : 2}n';
  }

  /// Reply to DECRQM (`CSI Pm $ p` or `CSI ? Pm $ p`).
  /// [status]: `0` not recognized, `1` set, `2` reset, `3` permanently set,
  /// `4` permanently reset.
  String modeReport(int mode, int status, {required bool isPrivate}) {
    final prefix = isPrivate ? '?' : '';
    return '\x1b[$prefix$mode;$status\$y';
  }
}
