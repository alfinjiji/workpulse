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
