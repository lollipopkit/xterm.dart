import 'dart:math' as math;

/// How an OSC sequence was terminated, so query replies can echo the same
/// terminator that the querying program used.
enum OscTerminator {
  /// Terminated with BEL (`\x07`).
  bel('\x07'),

  /// Terminated with ST (`\x1b\\` or 8-bit `0x9c`).
  st('\x1b\\');

  const OscTerminator(this.sequence);

  final String sequence;
}

/// The terminal's reported colors and dark/light appearance, used to answer
/// OSC 4 / 10 / 11 / 12 queries, CSI ? 996 n color-scheme DSR queries, and
/// DEC Mode 2031 change notifications.
///
/// Colors are stored as 24-bit `0xRRGGBB` integers so `xterm/core.dart` stays
/// pure Dart without depending on `dart:ui`.
class TerminalColorScheme {
  /// Default foreground color (`0xRRGGBB`), reported for OSC 10.
  final int foreground;

  /// Default background color (`0xRRGGBB`), reported for OSC 11.
  final int background;

  /// Cursor color (`0xRRGGBB`), reported for OSC 12.
  final int cursor;

  /// The 16 standard ANSI palette colors (`0xRRGGBB`, indices 0..15), reported
  /// for OSC 4. Indices 16..255 are computed from the standard xterm 256-color
  /// cube and grayscale ramp.
  final List<int> palette;

  /// Whether the terminal is currently dark (`CSI ? 997 ; 1 n`) rather than
  /// light (`CSI ? 997 ; 2 n`).
  final bool isDark;

  TerminalColorScheme({
    required int foreground,
    required int background,
    required int cursor,
    required List<int> palette,
    bool? isDark,
  }) : assert(palette.length == 16, 'palette must have 16 ANSI colors'),
       foreground = foreground & 0xFFFFFF,
       background = background & 0xFFFFFF,
       cursor = cursor & 0xFFFFFF,
       palette = List<int>.unmodifiable(palette.map((c) => c & 0xFFFFFF)),
       isDark = isDark ?? isDarkRgb(background);

  /// The default dark scheme matching `TerminalThemes.defaultTheme`.
  static final defaultDark = TerminalColorScheme(
    foreground: 0xCCCCCC,
    background: 0x1E1E1E,
    cursor: 0xAEAFAD,
    palette: const [
      0x000000, // black
      0xCD3131, // red
      0x0DBC79, // green
      0xE5E510, // yellow
      0x2472C8, // blue
      0xBC3FBC, // magenta
      0x11A8CD, // cyan
      0xE5E5E5, // white
      0x666666, // brightBlack
      0xF14C4C, // brightRed
      0x23D18B, // brightGreen
      0xF5F543, // brightYellow
      0x3B8EEA, // brightBlue
      0xD670D6, // brightMagenta
      0x29B8DB, // brightCyan
      0xFFFFFF, // brightWhite
    ],
    isDark: true,
  );

  /// Resolves an xterm 256-color palette index (`0..255`) to `0xRRGGBB`, or
  /// `null` if [index] is out of range.
  int? paletteColor(int index) {
    if (index < 0 || index > 255) return null;
    if (index < 16) return palette[index];
    if (index < 232) {
      final cube = index - 16;
      final rIdx = cube ~/ 36;
      final gIdx = (cube % 36) ~/ 6;
      final bIdx = cube % 6;
      final r = rIdx == 0 ? 0 : 55 + rIdx * 40;
      final g = gIdx == 0 ? 0 : 55 + gIdx * 40;
      final b = bIdx == 0 ? 0 : 55 + bIdx * 40;
      return (r << 16) | (g << 8) | b;
    }
    final gray = 8 + (index - 232) * 10;
    return (gray << 16) | (gray << 8) | gray;
  }

  /// Relative luminance per WCAG 2.x (matching Flutter's
  /// `Color.computeLuminance()`).
  static double relativeLuminance(int rgb) {
    double linearize(int channel) {
      final s = channel / 255.0;
      return s <= 0.03928
          ? s / 12.92
          : math.pow((s + 0.055) / 1.055, 2.4).toDouble();
    }

    final r = linearize((rgb >> 16) & 0xFF);
    final g = linearize((rgb >> 8) & 0xFF);
    final b = linearize(rgb & 0xFF);
    return 0.2126 * r + 0.7152 * g + 0.0722 * b;
  }

  /// Whether [rgb] is perceptually dark, matching Flutter's
  /// `ThemeData.estimateBrightnessForColor` threshold.
  static bool isDarkRgb(int rgb) {
    final l = relativeLuminance(rgb);
    return ((l + 0.05) * (l + 0.05)) <= 0.15;
  }

  /// Parses an X11 / xterm color specification (`rgb:R/G/B` with 1..4 hex
  /// digits per channel, or `#RGB`, `#RRGGBB`, `#RRRGGGBBB`, `#RRRRGGGGBBBB`)
  /// into a 24-bit `0xRRGGBB` integer, or returns `null` if invalid.
  static int? parseX11Color(String spec) {
    final trimmed = spec.trim();
    if (trimmed.isEmpty) return null;

    int? scaleHexChannel(String hex, {required bool scaleShort}) {
      if (hex.isEmpty || hex.length > 4) return null;
      for (var i = 0; i < hex.length; i++) {
        final cu = hex.codeUnitAt(i);
        final isDigit = cu >= 0x30 && cu <= 0x39;
        final isUpper = cu >= 0x41 && cu <= 0x46;
        final isLower = cu >= 0x61 && cu <= 0x66;
        if (!isDigit && !isUpper && !isLower) return null;
      }
      final value = int.parse(hex, radix: 16);
      return switch (hex.length) {
        1 => scaleShort ? value * 0x11 : value << 4,
        2 => value,
        3 => value >> 4,
        4 => value >> 8,
        _ => null,
      };
    }

    if (trimmed.length > 4 &&
        trimmed.substring(0, 4).toLowerCase() == 'rgb:') {
      final parts = trimmed.substring(4).split('/');
      if (parts.length != 3) return null;
      final r = scaleHexChannel(parts[0], scaleShort: true);
      final g = scaleHexChannel(parts[1], scaleShort: true);
      final b = scaleHexChannel(parts[2], scaleShort: true);
      if (r == null || g == null || b == null) return null;
      return (r << 16) | (g << 8) | b;
    }

    if (trimmed.startsWith('#')) {
      final hex = trimmed.substring(1);
      if (hex.length != 3 &&
          hex.length != 6 &&
          hex.length != 9 &&
          hex.length != 12) {
        return null;
      }
      final width = hex.length ~/ 3;
      final r = scaleHexChannel(hex.substring(0, width), scaleShort: false);
      final g = scaleHexChannel(
        hex.substring(width, width * 2),
        scaleShort: false,
      );
      final b = scaleHexChannel(hex.substring(width * 2), scaleShort: false);
      if (r == null || g == null || b == null) return null;
      return (r << 16) | (g << 8) | b;
    }

    return null;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! TerminalColorScheme) return false;
    if (other.foreground != foreground ||
        other.background != background ||
        other.cursor != cursor ||
        other.isDark != isDark) {
      return false;
    }
    for (var i = 0; i < 16; i++) {
      if (other.palette[i] != palette[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    foreground,
    background,
    cursor,
    isDark,
    Object.hashAll(palette),
  );
}
