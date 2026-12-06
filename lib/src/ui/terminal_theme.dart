import 'package:flutter/widgets.dart';
import 'package:xterm_plus/src/core/color_scheme.dart';

class TerminalTheme {
  const TerminalTheme({
    required this.cursor,
    required this.selectionCursor,
    required this.selection,
    required this.foreground,
    required this.background,
    required this.black,
    required this.white,
    required this.red,
    required this.green,
    required this.yellow,
    required this.blue,
    required this.magenta,
    required this.cyan,
    required this.brightBlack,
    required this.brightRed,
    required this.brightGreen,
    required this.brightYellow,
    required this.brightBlue,
    required this.brightMagenta,
    required this.brightCyan,
    required this.brightWhite,
    required this.searchHitBackground,
    required this.searchHitBackgroundCurrent,
    required this.searchHitForeground,
  });

  final Color cursor;
  final Color selectionCursor;
  final Color selection;

  final Color foreground;
  final Color background;

  final Color black;
  final Color red;
  final Color green;
  final Color yellow;
  final Color blue;
  final Color magenta;
  final Color cyan;
  final Color white;

  final Color brightBlack;
  final Color brightRed;
  final Color brightGreen;
  final Color brightYellow;
  final Color brightBlue;
  final Color brightMagenta;
  final Color brightCyan;
  final Color brightWhite;

  final Color searchHitBackground;
  final Color searchHitBackgroundCurrent;
  final Color searchHitForeground;

  /// Converts this theme into the [TerminalColorScheme] reported to programs
  /// via `OSC 4 / 10 / 11 / 12`, `CSI ? 996 n`, and DEC Mode 2031.
  ///
  /// When [background] is fully transparent (e.g. a view over a background
  /// image that passes `Colors.transparent`), dark/light and fallback
  /// background are inferred from [foreground] luminance rather than treating
  /// `0x00000000` as black.
  TerminalColorScheme toColorScheme() {
    final fgRgb = foreground.toARGB32() & 0xFFFFFF;
    final bgOpaque = background.a > 0;
    final bool dark;
    final int bgRgb;
    if (bgOpaque) {
      bgRgb = background.toARGB32() & 0xFFFFFF;
      dark = TerminalColorScheme.isDarkRgb(bgRgb);
    } else {
      dark = !TerminalColorScheme.isDarkRgb(fgRgb);
      bgRgb = dark ? 0x000000 : 0xFFFFFF;
    }
    return TerminalColorScheme(
      foreground: fgRgb,
      background: bgRgb,
      cursor: cursor.toARGB32() & 0xFFFFFF,
      palette: [
        black.toARGB32() & 0xFFFFFF,
        red.toARGB32() & 0xFFFFFF,
        green.toARGB32() & 0xFFFFFF,
        yellow.toARGB32() & 0xFFFFFF,
        blue.toARGB32() & 0xFFFFFF,
        magenta.toARGB32() & 0xFFFFFF,
        cyan.toARGB32() & 0xFFFFFF,
        white.toARGB32() & 0xFFFFFF,
        brightBlack.toARGB32() & 0xFFFFFF,
        brightRed.toARGB32() & 0xFFFFFF,
        brightGreen.toARGB32() & 0xFFFFFF,
        brightYellow.toARGB32() & 0xFFFFFF,
        brightBlue.toARGB32() & 0xFFFFFF,
        brightMagenta.toARGB32() & 0xFFFFFF,
        brightCyan.toARGB32() & 0xFFFFFF,
        brightWhite.toARGB32() & 0xFFFFFF,
      ],
      isDark: dark,
    );
  }

  // By value, for the same reason as `TerminalStyle`: a theme copied into a
  // new instance with nothing changed must not empty the paint caches.
  @override
  bool operator ==(Object other) =>
      other is TerminalTheme &&
      other.cursor == cursor &&
      other.selectionCursor == selectionCursor &&
      other.selection == selection &&
      other.foreground == foreground &&
      other.background == background &&
      other.black == black &&
      other.red == red &&
      other.green == green &&
      other.yellow == yellow &&
      other.blue == blue &&
      other.magenta == magenta &&
      other.cyan == cyan &&
      other.white == white &&
      other.brightBlack == brightBlack &&
      other.brightRed == brightRed &&
      other.brightGreen == brightGreen &&
      other.brightYellow == brightYellow &&
      other.brightBlue == brightBlue &&
      other.brightMagenta == brightMagenta &&
      other.brightCyan == brightCyan &&
      other.brightWhite == brightWhite &&
      other.searchHitBackground == searchHitBackground &&
      other.searchHitBackgroundCurrent == searchHitBackgroundCurrent &&
      other.searchHitForeground == searchHitForeground;

  @override
  int get hashCode => Object.hashAll([
    cursor,
    selectionCursor,
    selection,
    foreground,
    background,
    black,
    red,
    green,
    yellow,
    blue,
    magenta,
    cyan,
    white,
    brightBlack,
    brightRed,
    brightGreen,
    brightYellow,
    brightBlue,
    brightMagenta,
    brightCyan,
    brightWhite,
    searchHitBackground,
    searchHitBackgroundCurrent,
    searchHitForeground,
  ]);
}
