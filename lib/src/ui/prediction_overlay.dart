import 'package:flutter/foundation.dart' show listEquals;

/// A single speculative cell painted over the terminal grid (for example Mosh
/// local echo prediction) without mutating the authoritative terminal buffer.
class TerminalPredictionCell {
  const TerminalPredictionCell({
    required this.row,
    required this.col,
    required this.char,
    this.underline = false,
  });

  /// 0-based viewport row.
  final int row;

  /// 0-based viewport column.
  final int col;

  /// Predicted text to paint at ([row], [col]), or `' '` to mask an erased cell.
  final String char;

  /// Whether to underline this cell to indicate tentative/unacknowledged status.
  final bool underline;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is TerminalPredictionCell &&
            row == other.row &&
            col == other.col &&
            char == other.char &&
            underline == other.underline;
  }

  @override
  int get hashCode => Object.hash(row, col, char, underline);
}

/// Immutable snapshot of predicted cells and optional speculative cursor
/// position rendered on top of the main terminal screen.
class TerminalPredictionOverlay {
  const TerminalPredictionOverlay({
    this.cells = const [],
    this.cursorRow,
    this.cursorCol,
  });

  static const empty = TerminalPredictionOverlay();

  /// Predicted cells to paint over the viewport.
  final List<TerminalPredictionCell> cells;

  /// Optional 0-based viewport row for the speculative cursor.
  final int? cursorRow;

  /// Optional 0-based viewport column for the speculative cursor.
  final int? cursorCol;

  bool get isEmpty => cells.isEmpty && cursorRow == null && cursorCol == null;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is TerminalPredictionOverlay &&
            cursorRow == other.cursorRow &&
            cursorCol == other.cursorCol &&
            listEquals(cells, other.cells);
  }

  @override
  int get hashCode => Object.hash(Object.hashAll(cells), cursorRow, cursorCol);
}
