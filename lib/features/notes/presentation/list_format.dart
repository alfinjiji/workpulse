import 'package:flutter/services.dart';

enum ListKind { bullet, numbered }

/// Any Markdown list marker (with its indent): `- `, `* `, `+ `, `1. `,
/// `2) ` and checklists `- [ ] ` / `- [x] `.
final _marker = RegExp(r'^(\s*)(?:[-*+](?: \[[ xX]\])?|\d+[.)])\s+');
final _bullet = RegExp(r'^\s*[-*+]\s+(?!\[[ xX]\])');
final _number = RegExp(r'^\s*\d+[.)]\s+');

/// Turns the lines the selection touches into a [kind] list, or back into
/// plain lines when they already all are one. Another list type (or a
/// checklist) is converted; indentation is kept; blank lines are skipped
/// when more than one line is selected.
TextEditingValue toggleList(TextEditingValue v, ListKind kind) {
  final text = v.text;
  final sel = v.selection.isValid ? v.selection : TextSelection.collapsed(offset: text.length);
  final start = sel.start == 0 ? 0 : text.lastIndexOf('\n', sel.start - 1) + 1;
  // A selection ending right after a newline does not include the next line.
  final endAt = sel.end > sel.start && text[sel.end - 1] == '\n' ? sel.end - 1 : sel.end;
  var end = text.indexOf('\n', endAt);
  if (end < 0) end = text.length;
  final lines = text.substring(start, end).split('\n');
  final multi = lines.length > 1;
  bool skip(String l) => multi && l.trim().isEmpty;
  final isKind = kind == ListKind.bullet ? _bullet : _number;
  final already = lines.where((l) => !skip(l)).every(isKind.hasMatch);

  var n = 0;
  final out = [
    for (final l in lines)
      if (skip(l))
        l
      else if (already)
        l.replaceFirstMapped(_marker, (m) => m[1]!)
      else
        l
            .replaceFirstMapped(_marker, (m) => m[1]!)
            .replaceFirstMapped(
              RegExp(r'^\s*'),
              (m) => '${m[0]}${kind == ListKind.bullet ? '- ' : '${++n}. '}',
            ),
  ].join('\n');

  final next = text.substring(0, start) + out + text.substring(end);
  final delta = out.length - (end - start);
  return TextEditingValue(
    text: next,
    selection: sel.isCollapsed
        ? TextSelection.collapsed(offset: (sel.start + delta).clamp(start, start + out.length))
        : TextSelection(baseOffset: start, extentOffset: start + out.length),
  );
}

/// A list item's marker: indent, then `- `, `* `, `+ `, `- [ ] ` or `3. `.
final _item = RegExp(r'^(\s*)(?:([-*+])( \[[ xX]\])?|(\d+)([.)]))(\s+)');

/// What Enter does in a Markdown list item, or null when the cursor is not
/// in one (a plain newline then). Inside an item the new line gets the next
/// marker (`- `, `- [ ] `, `4. `); on an empty item Enter ends the list (the
/// marker is removed), as in most editors.
///
/// Called from the key handler, before the text input sees Enter: a
/// formatter on the platform's own newline races with fast typing on Linux.
TextEditingValue? continueListOnEnter(TextEditingValue v) {
  final sel = v.selection;
  if (!sel.isValid || !sel.isCollapsed) return null;
  final text = v.text;
  final at = sel.start;
  final lineStart = at == 0 ? 0 : text.lastIndexOf('\n', at - 1) + 1;
  final line = text.substring(lineStart, at);
  final m = _item.firstMatch(line);
  if (m == null) return null;

  final rest = text.substring(at).split('\n').first;
  if (line.substring(m.end).trim().isEmpty && rest.trim().isEmpty) {
    return TextEditingValue(
      text: text.substring(0, lineStart) + text.substring(at),
      selection: TextSelection.collapsed(offset: lineStart),
    );
  }

  final String marker;
  if (m[4] case final n?) {
    marker = '${int.parse(n) + 1}${m[5]}${m[6]}';
  } else {
    marker = '${m[2]}${m[3] == null ? '' : ' [ ]'}${m[6]}';
  }
  final insert = '\n${m[1]}$marker';
  return TextEditingValue(
    text: text.substring(0, at) + insert + text.substring(at),
    selection: TextSelection.collapsed(offset: at + insert.length),
  );
}
