# xterm_plus

<p>
    <a href="https://pub.dev/packages/xterm_plus">
      <img alt="Package version" src="https://img.shields.io/pub/v/xterm_plus?color=blue&include_prereleases">
    </a>
    <a href="https://pub.dev/packages/xterm_plus/score">
      <img alt="Pub points" src="https://img.shields.io/pub/points/xterm_plus">
    </a>
    <img alt="GitHub repo size" src="https://img.shields.io/github/repo-size/lollipopkit/xterm.dart">
    <img alt="GitHub issues" src="https://img.shields.io/github/issues-raw/lollipopkit/xterm.dart">
    <img alt="GitHub pull requests" src="https://img.shields.io/github/issues-pr/lollipopkit/xterm.dart">
</p>

**xterm_plus** is a fast, actively maintained terminal emulator for Flutter applications on mobile and desktop platforms. It is a modernized fork of [xterm.dart](https://github.com/TerminalStudio/xterm.dart), published on [pub.dev](https://pub.dev/packages/xterm_plus).

> Requires Flutter `>=3.47.0` and `material_ui`.

## Features

- **Cross-platform out of the box**: mobile (iOS, Android) and desktop (macOS, Linux, Windows) with touch/trackpad gestures, IME, and hardware keyboard support.
- **High-performance rendering**: glyph atlas caching, speculative prediction overlay (e.g. Mosh), smooth resize tracking, and padded viewport clipping.
- **Wide character support**: full CJK and color emoji rendering.
- **Modern VT / xterm sequences**:
  - Dynamic color queries, setters, and resets: `OSC 4/10/11/12` and `OSC 104/110/111/112`
  - Color-scheme reporting & mode queries: `CSI ? 996 n`, `DEC Mode 2031`, and `DECRQM` (`CSI ? Pm $ p`)
  - DEC private mode save/restore: `XTSAVE` / `XTRESTORE` (`CSI ? Pm s / r`)
- **Extensible escape handling**: `EscapeHandler` provides default no-op methods, with opt-in `ExtendedEscapeHandler` for extended callbacks.
- **Frontend independent**: the terminal core (`package:xterm_plus/core.dart`) runs in pure Dart without Flutter.

## Getting Started

**1.** Add `xterm_plus` to your project:

```bash
flutter pub add xterm_plus
```

Or add it to `pubspec.yaml`:

```yaml
dependencies:
  xterm_plus: ^4.1.0
```

**2.** Create the terminal and listen to output:

```dart
import 'package:xterm_plus/xterm_plus.dart';

final terminal = Terminal();
terminal.onOutput = (output) {
  print('output: $output');
};
```

**3.** Attach the terminal to `TerminalView`:

```dart
TerminalView(terminal)
```

**4.** Write data to the terminal:

```dart
terminal.write('Hello, world!');
```

## Examples

- Local terminal example:
  https://github.com/lollipopkit/xterm.dart/blob/master/example/lib/main.dart
- SSH client example with [dartssh2]:
  https://github.com/lollipopkit/xterm.dart/blob/master/example/lib/ssh.dart

## Issues & Contributions

Please file feature requests and bugs at the [issue tracker](https://github.com/lollipopkit/xterm.dart/issues).

## License

This project is licensed under the MIT License.

[dartssh2]: https://pub.dev/packages/dartssh2
