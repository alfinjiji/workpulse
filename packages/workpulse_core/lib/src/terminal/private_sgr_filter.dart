/// Drops private `CSI … m` sequences (`ESC[>4;2m`, `ESC[?4m`) from terminal
/// output. They set keyboard options, but xterm 4.0.0 reads them as text
/// attributes and underlines everything that follows.
///
/// One instance per stream: a sequence split across chunks is held back until
/// it is complete.
class PrivateSgrFilter {
  String _held = '';

  /// Longer than any real sequence: stop waiting for the end of one.
  static const _maxHeld = 64;

  static final _sequence = RegExp(r'\x1b\[[<=>?][0-9;:]*[ -/]*m');
  static final _partial = RegExp(r'\x1b(\[([<=>?][0-9;:]*[ -/]*)?)?$');

  String add(String chunk) {
    var text = (_held + chunk).replaceAll(_sequence, '');
    _held = '';
    final tail = _partial.firstMatch(text);
    if (tail != null && text.length - tail.start <= _maxHeld) {
      _held = text.substring(tail.start);
      text = text.substring(0, tail.start);
    }
    return text;
  }
}
