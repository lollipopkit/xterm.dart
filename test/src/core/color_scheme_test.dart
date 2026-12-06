import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xterm_plus/src/ui/palette_builder.dart';
import 'package:xterm_plus/xterm_plus.dart';

final _lightScheme = TerminalColorScheme(
  foreground: 0x000000,
  background: 0xFFF8F8,
  cursor: 0xAEAFAD,
  palette: const [
    0x1A1A1A,
    0xB42318,
    0x1A7F37,
    0x8A6D00,
    0x1E40AF,
    0xA21CAF,
    0x0E7490,
    0x4B5563,
    0x4B4B4B,
    0x9B1C1C,
    0x166534,
    0x7A5C00,
    0x1E3A8A,
    0x9D174D,
    0x155E75,
    0x334155,
  ],
);

final _otherLightScheme = TerminalColorScheme(
  foreground: 0x4C4F69,
  background: 0xEFF1F5,
  cursor: 0xDC8A78,
  palette: _lightScheme.palette,
);

void main() {
  group('TerminalColorScheme', () {
    test('matches PaletteBuilder across all 256 palette entries', () {
      const theme = TerminalThemes.defaultTheme;
      final expected = PaletteBuilder(theme).build();
      final scheme = theme.toColorScheme();

      for (var i = 0; i < 256; i++) {
        expect(
          scheme.paletteColor(i),
          expected[i].toARGB32() & 0xFFFFFF,
          reason: 'palette index $i',
        );
      }
      expect(scheme.paletteColor(-1), isNull);
      expect(scheme.paletteColor(256), isNull);
    });

    test('classifies dark and light backgrounds accurately', () {
      expect(TerminalColorScheme.isDarkRgb(0x000000), isTrue);
      expect(TerminalColorScheme.isDarkRgb(0x1E1E2E), isTrue);
      expect(TerminalColorScheme.isDarkRgb(0x002B36), isTrue);

      expect(TerminalColorScheme.isDarkRgb(0xFFFFFF), isFalse);
      expect(TerminalColorScheme.isDarkRgb(0xFFF8F8), isFalse);
      expect(TerminalColorScheme.isDarkRgb(0xEFF1F5), isFalse);
      expect(TerminalColorScheme.isDarkRgb(0xFDF6E3), isFalse);
    });

    test('infers brightness from foreground when background is transparent', () {
      final lightOnImage = TerminalThemes.defaultTheme;
      final transparentLight = TerminalTheme(
        cursor: lightOnImage.cursor,
        selectionCursor: lightOnImage.selectionCursor,
        selection: lightOnImage.selection,
        foreground: const Color(0xFF000000),
        background: Colors.transparent,
        black: lightOnImage.black,
        red: lightOnImage.red,
        green: lightOnImage.green,
        yellow: lightOnImage.yellow,
        blue: lightOnImage.blue,
        magenta: lightOnImage.magenta,
        cyan: lightOnImage.cyan,
        white: lightOnImage.white,
        brightBlack: lightOnImage.brightBlack,
        brightRed: lightOnImage.brightRed,
        brightGreen: lightOnImage.brightGreen,
        brightYellow: lightOnImage.brightYellow,
        brightBlue: lightOnImage.brightBlue,
        brightMagenta: lightOnImage.brightMagenta,
        brightCyan: lightOnImage.brightCyan,
        brightWhite: lightOnImage.brightWhite,
        searchHitBackground: lightOnImage.searchHitBackground,
        searchHitBackgroundCurrent: lightOnImage.searchHitBackgroundCurrent,
        searchHitForeground: lightOnImage.searchHitForeground,
      );
      final scheme = transparentLight.toColorScheme();
      expect(scheme.isDark, isFalse);
      expect(scheme.background, 0xFFFFFF);

      final transparentDark = TerminalTheme(
        cursor: lightOnImage.cursor,
        selectionCursor: lightOnImage.selectionCursor,
        selection: lightOnImage.selection,
        foreground: const Color(0xFFCCCCCC),
        background: Colors.transparent,
        black: lightOnImage.black,
        red: lightOnImage.red,
        green: lightOnImage.green,
        yellow: lightOnImage.yellow,
        blue: lightOnImage.blue,
        magenta: lightOnImage.magenta,
        cyan: lightOnImage.cyan,
        white: lightOnImage.white,
        brightBlack: lightOnImage.brightBlack,
        brightRed: lightOnImage.brightRed,
        brightGreen: lightOnImage.brightGreen,
        brightYellow: lightOnImage.brightYellow,
        brightBlue: lightOnImage.brightBlue,
        brightMagenta: lightOnImage.brightMagenta,
        brightCyan: lightOnImage.brightCyan,
        brightWhite: lightOnImage.brightWhite,
        searchHitBackground: lightOnImage.searchHitBackground,
        searchHitBackgroundCurrent: lightOnImage.searchHitBackgroundCurrent,
        searchHitForeground: lightOnImage.searchHitForeground,
      );
      final darkScheme = transparentDark.toColorScheme();
      expect(darkScheme.isDark, isTrue);
      expect(darkScheme.background, 0x000000);
    });
  });

  group('Terminal color & scheme queries', () {
    test('answers OSC 10, 11, and 12 matching BEL and ST terminators', () {
      final outputs = <String>[];
      final terminal = Terminal(
        colorScheme: _lightScheme,
        onOutput: outputs.add,
      );

      terminal.write('\x1b]10;?\x07\x1b]11;?\x1b\\\x1b]12;?\u009c');

      expect(outputs, [
        '\x1b]10;rgb:0000/0000/0000\x07',
        '\x1b]11;rgb:ffff/f8f8/f8f8\x1b\\',
        '\x1b]12;rgb:aeae/afaf/adad\x1b\\',
      ]);
    });

    test('answers chained OSC 10 queries synchronously before DA1 sentinel', () {
      final outputs = <String>[];
      final terminal = Terminal(
        colorScheme: _lightScheme,
        onOutput: outputs.add,
      );

      terminal.write('\x1b]10;?;?;?\x1b\\\x1b[c');

      expect(outputs, [
        '\x1b]10;rgb:0000/0000/0000\x1b\\',
        '\x1b]11;rgb:ffff/f8f8/f8f8\x1b\\',
        '\x1b]12;rgb:aeae/afaf/adad\x1b\\',
        '\x1b[?1;2c',
      ]);
    });

    test('answers OSC 4 palette queries for ANSI and 256-color entries', () {
      final outputs = <String>[];
      final terminal = Terminal(
        colorScheme: _lightScheme,
        onOutput: outputs.add,
      );

      terminal.write('\x1b]4;0;?;1;?;232;?\x07\x1b]4;15;?\x1b\\');

      expect(outputs, [
        '\x1b]4;0;rgb:1a1a/1a1a/1a1a\x07',
        '\x1b]4;1;rgb:b4b4/2323/1818\x07',
        '\x1b]4;232;rgb:0808/0808/0808\x07',
        '\x1b]4;15;rgb:3333/4141/5555\x1b\\',
      ]);
    });

    test('answers CSI ? 996 n for dark and light schemes', () {
      final outputs = <String>[];
      final terminal = Terminal(onOutput: outputs.add);

      terminal.write('\x1b[?996n');
      terminal.updateColorScheme(_lightScheme);
      terminal.write('\x1b[?996n');

      expect(outputs, ['\x1b[?997;1n', '\x1b[?997;2n']);
    });

    test('answers DECRQM for DEC private and ANSI modes', () {
      final outputs = <String>[];
      final terminal = Terminal(onOutput: outputs.add);

      terminal.write('\x1b[?2031\$p\x1b[?2031h\x1b[?2031\$p\x1b[?9999\$p');
      terminal.write('\x1b[4\$p\x1b[4h\x1b[4\$p');

      expect(outputs, [
        '\x1b[?2031;2\$y',
        '\x1b[?2031;1\$y',
        '\x1b[?9999;0\$y',
        '\x1b[4;2\$y',
        '\x1b[4;1\$y',
      ]);
    });

    test('answers DECRQM for every DEC mode it sets', () {
      final outputs = <String>[];
      final terminal = Terminal(onOutput: outputs.add);

      terminal.write('\x1b[?9h\x1b[?13l');
      terminal.write('\x1b[?3\$p\x1b[?9\$p\x1b[?13\$p\x1b[?1001\$p');
      terminal.write('\x1b[?1001h\x1b[?1001\$p\x1b[?1000\$p');

      expect(outputs, [
        '\x1b[?3;4\$y',
        '\x1b[?9;1\$y',
        '\x1b[?13;2\$y',
        '\x1b[?1001;4\$y',
        '\x1b[?1001;4\$y',
        '\x1b[?1000;1\$y',
      ]);
    });

    test('answers DECRQM without a mode and ignores more than one', () {
      final outputs = <String>[];
      final terminal = Terminal(onOutput: outputs.add);

      terminal.write('\x1b[\$p\x1b[?1;2\$p\x1b[>4\$p');

      expect(outputs, ['\x1b[0;0\$y']);
    });

    test('answers an OSC query whose ST arrives in the next write', () {
      final outputs = <String>[];
      final terminal = Terminal(
        colorScheme: _lightScheme,
        onOutput: outputs.add,
      );

      terminal.write('\x1b]10;?\x1b');
      expect(outputs, isEmpty);
      terminal.write('\\');

      expect(outputs, ['\x1b]10;rgb:0000/0000/0000\x1b\\']);
    });

    test('answers an OSC query ended by another escape with ST', () {
      final outputs = <String>[];
      final terminal = Terminal(
        colorScheme: _lightScheme,
        onOutput: outputs.add,
      );

      terminal.write('\x1b]11;?\x1b[c');

      expect(outputs, [
        '\x1b]11;rgb:ffff/f8f8/f8f8\x1b\\',
        '\x1b[?1;2c',
      ]);
    });

    test('answers at most 256 palette entries per OSC 4', () {
      final outputs = <String>[];
      final terminal = Terminal(onOutput: outputs.add);

      terminal.write('\x1b]4;${List.filled(300, '1;?').join(';')}\x07');

      expect(outputs, hasLength(256));
    });

    test('emits Mode 2031 updates only when enabled and brightness flips', () {
      final outputs = <String>[];
      final terminal = Terminal(onOutput: outputs.add);

      // Disabled: switching does not emit.
      terminal.updateColorScheme(_lightScheme);
      expect(outputs, isEmpty);

      // Enable Mode 2031.
      terminal.write('\x1b[?2031h');
      expect(terminal.colorSchemeUpdatesMode, isTrue);

      // Same brightness (light -> light): no notification.
      terminal.updateColorScheme(_otherLightScheme);
      expect(outputs, isEmpty);

      // Flip light -> dark -> light.
      terminal.updateColorScheme(TerminalColorScheme.defaultDark);
      terminal.updateColorScheme(_lightScheme);
      expect(outputs, ['\x1b[?997;1n', '\x1b[?997;2n']);

      // Disable Mode 2031: no more notifications.
      terminal.write('\x1b[?2031l');
      expect(terminal.colorSchemeUpdatesMode, isFalse);
      terminal.updateColorScheme(TerminalColorScheme.defaultDark);
      expect(outputs, ['\x1b[?997;1n', '\x1b[?997;2n']);
    });

    test('RIS and DECSTR reset Mode 2031', () {
      final outputs = <String>[];
      final terminal = Terminal(onOutput: outputs.add);

      terminal.write('\x1b[?2031h\x1bc');
      expect(terminal.colorSchemeUpdatesMode, isFalse);
      terminal.updateColorScheme(_lightScheme);
      expect(outputs, isEmpty);

      terminal.write('\x1b[?2031h\x1b[!p');
      expect(terminal.colorSchemeUpdatesMode, isFalse);
      terminal.updateColorScheme(TerminalColorScheme.defaultDark);
      expect(outputs, isEmpty);
    });
  });
}
