## xterm_plus

<p>
    <a href="https://pub.dev/packages/xterm_plus">
      <img alt="Package version" src="https://img.shields.io/pub/v/xterm_plus?color=blue&include_prereleases">
    </a>
    <img alt="GitHub repo size" src="https://img.shields.io/github/repo-size/lollipopkit/xterm.dart">
    <img alt="GitHub issues" src="https://img.shields.io/github/issues-raw/lollipopkit/xterm.dart">
    <img alt="GitHub pull requests" src="https://img.shields.io/github/issues-pr/lollipopkit/xterm.dart">
</p>

**xterm_plus** is a fast and fully-featured terminal emulator for Flutter applications, with support for mobile and desktop platforms. It is a maintained fork of `xterm.dart`.

> Requires Flutter `>=3.47.0` and `material_ui`.

## Features

- **Works out of the box** with mobile and desktop support.
- **Fast** rendering with glyph caching and speculative prediction overlay.
- **Wide character support** for CJK and emojis.
- **Terminal color & scheme queries**: `OSC 4/10/11/12`, `CSI ? 996 n`, `DEC Mode 2031`, and `DECRQM`.
- **Frontend independent**: the terminal core (`package:xterm_plus/core.dart`) runs in pure Dart without Flutter.

## Getting Started

**1.** Add `xterm_plus` to your `pubspec.yaml`:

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
