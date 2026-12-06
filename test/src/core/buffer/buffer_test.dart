import 'package:test/test.dart';
import 'package:xterm_plus/xterm_plus.dart';

void main() {
  _anchorFromStaleOffset();
  _scrollKeepsLinesAttached();

  group('Buffer.getText()', () {
    test('should return the text', () {
      final terminal = Terminal();
      terminal.write('Hello World');
      expect(terminal.buffer.getText(), startsWith('Hello World'));
    });

    test('can handle line wrap', () {
      final terminal = Terminal();
      terminal.resize(10, 10);

      final line1 = 'This is a long line that should wrap';
      final line2 = 'This is a short line';
      final line3 = 'This is a long long long long line that should wrap';
      final line4 = 'Short';

      terminal.write('$line1\r\n');
      terminal.write('$line2\r\n');
      terminal.write('$line3\r\n');
      terminal.write('$line4\r\n');

      final lines = terminal.buffer.getText().split('\n');
      expect(lines[0], line1);
      expect(lines[1], line2);
      expect(lines[2], line3);
      expect(lines[3], line4);
    });

    test('can handle negative start', () {
      final terminal = Terminal();

      terminal.write('Hello World');

      expect(
        terminal.buffer.getText(
          BufferRangeLine(CellOffset(-100, -100), CellOffset(100, 100)),
        ),
        startsWith('Hello World'),
      );
    });

    test('can handle invalid end', () {
      final terminal = Terminal();

      terminal.write('Hello World');

      expect(
        terminal.buffer.getText(
          BufferRangeLine(CellOffset(0, 0), CellOffset(100, 100)),
        ),
        startsWith('Hello World'),
      );
    });

    test('can handle reversed range', () {
      final terminal = Terminal();

      terminal.write('Hello World');

      expect(
        terminal.buffer.getText(
          BufferRangeLine(CellOffset(5, 5), CellOffset(0, 0)),
        ),
        startsWith('Hello World'),
      );
    });

    test('can handle block range', () {
      final terminal = Terminal();

      terminal.write('Hello World\r\n');
      terminal.write('Nice to meet you\r\n');

      expect(
        terminal.buffer.getText(
          BufferRangeBlock(CellOffset(2, 0), CellOffset(5, 1)),
        ),
        startsWith('llo\nce '),
      );
    });
  });

  group('Buffer.resize()', () {
    test('should resize the buffer', () {
      final terminal = Terminal();
      terminal.resize(10, 10);

      expect(terminal.viewWidth, 10);
      expect(terminal.viewHeight, 10);

      for (var i = 0; i < terminal.lines.length; i++) {
        final line = terminal.lines[i];
        expect(line.length, 10);
      }

      terminal.resize(20, 20);

      expect(terminal.viewWidth, 20);
      expect(terminal.viewHeight, 20);

      for (var i = 0; i < terminal.lines.length; i++) {
        final line = terminal.lines[i];
        expect(line.length, 20);
      }
    });
  });

  group('Buffer.deleteLines()', () {
    test('works', () {
      final terminal = Terminal();
      terminal.resize(10, 10);

      for (var i = 1; i <= 10; i++) {
        terminal.write('line$i');

        if (i < 10) {
          terminal.write('\r\n');
        }
      }

      terminal.setMargins(3, 7);
      terminal.setCursor(0, 5);

      terminal.buffer.deleteLines(1);

      expect(terminal.buffer.lines[2].toString(), 'line3');
      expect(terminal.buffer.lines[3].toString(), 'line4');
      expect(terminal.buffer.lines[4].toString(), 'line5');
      expect(terminal.buffer.lines[5].toString(), 'line7');
      expect(terminal.buffer.lines[6].toString(), 'line8');
      expect(terminal.buffer.lines[7].toString(), '');
      expect(terminal.buffer.lines[8].toString(), 'line9');
      expect(terminal.buffer.lines[9].toString(), 'line10');
    });
  });

  group('Buffer.insertLines()', () {
    test('works', () {
      final terminal = Terminal();

      for (var i = 0; i < 10; i++) {
        terminal.write('line$i\r\n');
      }

      terminal.setMargins(2, 6);
      terminal.setCursor(0, 4);

      terminal.buffer.insertLines(1);

      expect(terminal.buffer.lines[3].toString(), 'line3');
      expect(terminal.buffer.lines[4].toString(), ''); // inserted
      expect(terminal.buffer.lines[5].toString(), 'line4'); // moved
      expect(terminal.buffer.lines[6].toString(), 'line5'); // moved
      expect(terminal.buffer.lines[7].toString(), 'line7');
    });

    test('has no effect if cursor is out of scroll region', () {
      final terminal = Terminal();

      for (var i = 0; i < 10; i++) {
        terminal.write('line$i\r\n');
      }

      terminal.setMargins(2, 6);
      terminal.setCursor(0, 1);

      terminal.buffer.insertLines(1);

      expect(terminal.buffer.lines[2].toString(), 'line2');
      expect(terminal.buffer.lines[3].toString(), 'line3');
      expect(terminal.buffer.lines[4].toString(), 'line4');
      expect(terminal.buffer.lines[5].toString(), 'line5');
      expect(terminal.buffer.lines[6].toString(), 'line6');
      expect(terminal.buffer.lines[7].toString(), 'line7');
    });
  });

  group('Buffer.getWordBoundary supports custom word separators', () {
    test('can set word separators', () {
      final terminal = Terminal(wordSeparators: {'o'.codeUnitAt(0)});

      terminal.write('Hello World');

      expect(
        terminal.mainBuffer.getWordBoundary(CellOffset(0, 0)),
        BufferRangeLine(CellOffset(0, 0), CellOffset(4, 0)),
      );

      expect(
        terminal.mainBuffer.getWordBoundary(CellOffset(5, 0)),
        BufferRangeLine(CellOffset(5, 0), CellOffset(7, 0)),
      );
    });
  });

  test('does not delete lines beyond the scroll region', () {
    final terminal = Terminal();
    terminal.resize(10, 10);

    for (var i = 1; i <= 10; i++) {
      terminal.write('line$i');

      if (i < 10) {
        terminal.write('\r\n');
      }
    }

    terminal.setMargins(3, 7);
    terminal.setCursor(0, 5);

    terminal.buffer.deleteLines(20);

    expect(terminal.buffer.lines[2].toString(), 'line3');
    expect(terminal.buffer.lines[3].toString(), 'line4');
    expect(terminal.buffer.lines[4].toString(), 'line5');
    expect(terminal.buffer.lines[5].toString(), '');
    expect(terminal.buffer.lines[6].toString(), '');
    expect(terminal.buffer.lines[7].toString(), '');
    expect(terminal.buffer.lines[8].toString(), 'line9');
    expect(terminal.buffer.lines[9].toString(), 'line10');
  });

  group('Buffer.eraseLineToCursor()', () {
    test('erases the cursor cell', () {
      final terminal = Terminal();
      terminal.resize(3, 3);
      terminal.write('abc');

      terminal.setCursor(1, 0);
      terminal.buffer.eraseLineToCursor();

      final line = terminal.buffer.lines[0];
      expect(line.getCodePoint(0), 0);
      expect(line.getCodePoint(1), 0);
      expect(line.getCodePoint(2), 'c'.codeUnitAt(0));
    });
  });

  group('Buffer.eraseDisplayToCursor()', () {
    test('erases the cursor cell', () {
      final terminal = Terminal();
      terminal.resize(3, 3);
      terminal.write('abc\r\ndef');

      terminal.setCursor(1, 1);
      terminal.buffer.eraseDisplayToCursor();

      final firstLine = terminal.buffer.lines[0];
      expect(firstLine.getCodePoint(0), 0);
      expect(firstLine.getCodePoint(1), 0);
      expect(firstLine.getCodePoint(2), 0);

      final secondLine = terminal.buffer.lines[1];
      expect(secondLine.getCodePoint(0), 0);
      expect(secondLine.getCodePoint(1), 0);
      expect(secondLine.getCodePoint(2), 'f'.codeUnitAt(0));
    });
  });

  group('Buffer.eraseDisplayFromCursor()', () {
    test('works', () {
      final terminal = Terminal();
      terminal.resize(3, 3);
      terminal.write('123\r\n456\r\n789');

      terminal.setCursor(1, 1);
      terminal.buffer.eraseDisplayFromCursor();

      expect(terminal.buffer.lines[0].toString(), '123');
      expect(terminal.buffer.lines[1].toString(), '4');
      expect(terminal.buffer.lines[2].toString(), '');
    });
  });
}

/// Every line in the buffer is attached and knows where it is. Moving a line
/// by assigning it to another slot left it in both until the second slot was
/// overwritten, which detached it from the first too (SERVERBOX-28).
void _expectLinesIndexed(Terminal terminal) {
  final lines = terminal.buffer.lines;
  for (var i = 0; i < lines.length; i++) {
    expect(lines[i].attached, isTrue, reason: 'line $i detached');
    expect(lines[i].index, i, reason: 'line $i misplaced');
  }
}

void _scrollKeepsLinesAttached() {
  group('moving lines keeps them attached', () {
    Terminal setUp() {
      final terminal = Terminal(maxLines: 50);
      terminal.resize(10, 10);
      for (var i = 0; i < 9; i++) {
        terminal.write('line $i\r\n');
      }
      terminal.setMargins(0, 7);
      return terminal;
    }

    test('scrollUp', () {
      final terminal = setUp();
      terminal.buffer.scrollUp(2);
      _expectLinesIndexed(terminal);
    });

    test('scrollDown', () {
      final terminal = setUp();
      terminal.buffer.scrollDown(2);
      _expectLinesIndexed(terminal);
    });

    test('deleteLines', () {
      final terminal = setUp();
      terminal.setCursor(0, 2);
      terminal.buffer.deleteLines(2);
      _expectLinesIndexed(terminal);
    });

    test('a line feed at the bottom margin after a scroll', () {
      // The reported crash: a scrolled region, then an index at its bottom
      // inserts into the buffer and moves the lines the scroll detached.
      // The region then shrinks (a split, a status line), so the lines the
      // scroll moved sit below its new bottom, where the insert moves them.
      final terminal = setUp();
      terminal.buffer.scrollDown(2);
      terminal.setMargins(0, 4);
      terminal.setCursor(0, 4);
      terminal.buffer.lineFeed();
      _expectLinesIndexed(terminal);
    });

    test('more lines than the region holds', () {
      final terminal = setUp();
      terminal.buffer.scrollUp(20);
      terminal.buffer.scrollDown(20);
      _expectLinesIndexed(terminal);
      expect(terminal.buffer.lines[0].toString(), isEmpty);
    });
  });
}

void _anchorFromStaleOffset() {
  test('an anchor from an offset past the buffer lands on its last cell', () {
    // A selection's offsets outlive the rows they were taken on.
    final terminal = Terminal();
    terminal.resize(10, 5);
    final lines = terminal.buffer.lines;

    final anchor = terminal.buffer.createAnchorFromOffset(
      CellOffset(40, lines.length + 20),
    );

    expect(anchor.y, lines.length - 1);
    expect(anchor.x, lines[lines.length - 1].length);
  });
}
