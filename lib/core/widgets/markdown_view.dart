import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// Renders the Markdown WorkPulse needs (headings, bold/italic, inline and
/// fenced code, bullet/numbered lists, task lists, links, quotes) with the
/// app's theme. `#58`-style task references can be turned into chips via
/// [taskRefBuilder]. Images (`![alt](src)`) show through [imageBuilder];
/// without one they show as their alt text.
class MarkdownView extends StatelessWidget {
  const MarkdownView(this.source, {super.key, this.taskRefBuilder, this.onLink, this.imageBuilder});

  final String source;
  final InlineSpan Function(int number)? taskRefBuilder;
  final ValueChanged<String>? onLink;
  final Widget Function(String src, String alt)? imageBuilder;

  @override
  Widget build(BuildContext context) {
    final doc = md.Document(extensionSet: md.ExtensionSet.gitHubFlavored, encodeHtml: false);
    final nodes = doc.parse(source);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [for (final n in nodes) ..._block(n, 0)],
    );
  }

  static const _base = TextStyle(fontSize: 14, height: 1.5, color: AppColors.text);

  List<Widget> _block(md.Node node, int depth) {
    if (node is md.Text) {
      return [
        _para(_inline([node], _base)),
      ];
    }
    if (node is! md.Element) return const [];
    final children = node.children ?? const <md.Node>[];
    switch (node.tag) {
      case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
        final size = switch (node.tag) {
          'h1' => 22.0,
          'h2' => 18.0,
          'h3' => 16.0,
          _ => 14.0,
        };
        return [
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 6),
            child: Text.rich(_inline(children, _base.copyWith(fontSize: size, fontWeight: FontWeight.w700))),
          ),
        ];
      case 'p':
        return [_para(_inline(children, _base))];
      case 'pre':
        final code = node.textContent.replaceAll(RegExp(r'\n$'), '');
        return [
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.input,
              borderRadius: BorderRadius.circular(AppRadii.md),
              border: Border.all(color: AppColors.borderStrong),
            ),
            child: SelectableText(
              code,
              style: AppText.mono.copyWith(fontSize: 12.5, color: AppColors.textBody),
            ),
          ),
        ];
      case 'blockquote':
        return [
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.only(left: 12),
            decoration: const BoxDecoration(
              border: Border(left: BorderSide(color: AppColors.borderInput, width: 3)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final c in children) ..._block(c, depth)],
            ),
          ),
        ];
      case 'ul' || 'ol':
        final ordered = node.tag == 'ol';
        var i = int.tryParse(node.attributes['start'] ?? '') ?? 1;
        return [
          Padding(
            padding: EdgeInsets.only(left: depth * 18.0, bottom: depth == 0 ? 10 : 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final li in children.whereType<md.Element>())
                  _listItem(li, ordered ? '${i++}.' : '•', depth),
              ],
            ),
          ),
        ];
      case 'hr':
        return [const Divider(height: 20)];
      case 'table':
        return [_para(TextSpan(text: node.textContent, style: _base))];
      default:
        return [_para(_inline(children, _base))];
    }
  }

  Widget _listItem(md.Element li, String bullet, int depth) {
    final kids = li.children ?? const <md.Node>[];
    bool? checked;
    final inline = <md.Node>[];
    final nested = <md.Node>[];
    for (final k in kids) {
      if (k is md.Element && k.tag == 'input') {
        checked = k.attributes['checked'] != null;
      } else if (k is md.Element && (k.tag == 'ul' || k.tag == 'ol')) {
        nested.add(k);
      } else if (k is md.Element && k.tag == 'p') {
        inline.addAll(k.children ?? const []);
      } else {
        inline.add(k);
      }
    }
    final marker = checked == null
        ? SizedBox(
            width: 18,
            child: Text(bullet, style: _base.copyWith(color: AppColors.textMuted)),
          )
        : Padding(
            padding: const EdgeInsets.only(top: 3, right: 6),
            child: Icon(
              checked ? Icons.check_box : Icons.check_box_outline_blank,
              size: 16,
              color: checked ? AppColors.accent : AppColors.textMuted,
            ),
          );
    final style = checked ?? false
        ? _base.copyWith(color: AppColors.textMuted, decoration: TextDecoration.lineThrough)
        : _base;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            marker,
            Expanded(child: Text.rich(_inline(inline, style))),
          ],
        ),
        for (final n in nested) ..._block(n, depth + 1),
      ],
    );
  }

  Widget _para(InlineSpan span) =>
      Padding(padding: const EdgeInsets.only(bottom: 10), child: Text.rich(span));

  InlineSpan _inline(List<md.Node> nodes, TextStyle style) =>
      TextSpan(style: style, children: [for (final n in nodes) ..._inlineNode(n, style)]);

  List<InlineSpan> _inlineNode(md.Node n, TextStyle style) {
    if (n is md.Text) return _withTaskRefs(n.text, style);
    if (n is! md.Element) return const [];
    final kids = n.children ?? const <md.Node>[];
    TextStyle s = style;
    switch (n.tag) {
      case 'strong':
        s = style.copyWith(fontWeight: FontWeight.w700);
      case 'em':
        s = style.copyWith(fontStyle: FontStyle.italic);
      case 'del':
        s = style.copyWith(decoration: TextDecoration.lineThrough);
      case 'code':
        return [
          TextSpan(
            text: n.textContent,
            style: AppText.mono.copyWith(
              fontSize: (style.fontSize ?? 14) - 1,
              color: AppColors.textBody,
              backgroundColor: AppColors.input,
            ),
          ),
        ];
      case 'a':
        s = style.copyWith(color: AppColors.accentSoft, decoration: TextDecoration.underline);
      case 'br':
        return [const TextSpan(text: '\n')];
      case 'img':
        final src = n.attributes['src'] ?? '';
        final alt = n.attributes['alt'] ?? '';
        if (imageBuilder == null) return [TextSpan(text: alt.isEmpty ? '[image]' : '[$alt]', style: style)];
        return [WidgetSpan(child: imageBuilder!(src, alt))];
    }
    return [for (final k in kids) ..._inlineNode(k, s)];
  }

  List<InlineSpan> _withTaskRefs(String text, TextStyle style) {
    if (taskRefBuilder == null) return [TextSpan(text: text, style: style)];
    final spans = <InlineSpan>[];
    var last = 0;
    for (final m in RegExp(r'(?<![\w&])#(\d+)\b').allMatches(text)) {
      if (m.start > last) spans.add(TextSpan(text: text.substring(last, m.start), style: style));
      spans.add(taskRefBuilder!(int.parse(m.group(1)!)));
      last = m.end;
    }
    if (last < text.length) spans.add(TextSpan(text: text.substring(last), style: style));
    return spans;
  }
}
