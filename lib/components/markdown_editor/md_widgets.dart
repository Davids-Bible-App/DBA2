import 'dart:io';

import 'package:dba2/components/markdown_editor/markdown_editor.dart';
import 'package:dba2/components/markdown_editor/md_thumbs.dart';
import 'package:dba2/ui/widgets/toast.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:url_launcher/url_launcher.dart';
import 'package:path/path.dart' as pth;

import 'md_controller.dart';

// ================================================================ toolbar ===
class MdToolbar extends StatelessWidget {
  const MdToolbar({super.key, required this.controller});
  final MarkdownEditorController controller;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = controller;

    Widget btn(IconData icon, String tip, VoidCallback? onTap) => IconButton(
      icon: Icon(icon, size: 20),
      tooltip: tip,
      onPressed: onTap,
      visualDensity: VisualDensity.compact,
    );
    Widget sep() => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: SizedBox(
        height: 22,
        child: VerticalDivider(width: 1, color: cs.outline),
      ),
    );

    return Container(
      decoration: BoxDecoration(
        color: cs.surface,
        border: Border(bottom: BorderSide(color: cs.outline)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      child: ScrollConfiguration(
        // lets you drag-scroll the toolbar with a mouse too
        behavior: ScrollConfiguration.of(context)
            .copyWith(dragDevices: PointerDeviceKind.values.toSet()),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ListenableBuilder(
            listenable: c,
            builder: (context, _) => Row(
              children: [
                btn(Icons.undo, 'Undo (Ctrl+Z)', c.canUndo ? c.undo : null),
                btn(Icons.redo, 'Redo (Ctrl+Y)', c.canRedo ? c.redo : null),
                sep(),
                PopupMenuButton<int>(
                  tooltip: 'Heading',
                  icon: const Icon(Icons.title, size: 22),
                  onSelected: c.setHeader,
                  itemBuilder: (_) => [
                    for (var i = 1; i <= 6; i++)
                      PopupMenuItem(
                        value: i,
                        child: Text(
                          'Heading $i',
                          style: TextStyle(
                            fontSize: 24 - i * 2.0,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    const PopupMenuItem(value: 0, child: Text('Normal text')),
                  ],
                ),
                sep(),
                btn(Icons.format_bold, 'Bold (Ctrl+B)', c.bold),
                btn(Icons.format_italic, 'Italic (Ctrl+I)', c.italic),
                btn(Icons.strikethrough_s, 'Strikethrough', c.strike),
                btn(Icons.code, 'Inline code', c.inlineCode),
                sep(),
                btn(Icons.format_quote, 'Quote', c.quote),
                btn(Icons.format_list_bulleted, 'Bullet list', c.bulletList),
                btn(
                  Icons.format_list_numbered,
                  'Numbered list',
                  c.numberedList,
                ),
                btn(Icons.checklist, 'Task list', c.taskList),
                btn(
                  Icons.format_indent_decrease,
                  'Outdent (Shift+Tab)',
                  c.outdent,
                ),
                btn(Icons.format_indent_increase, 'Indent (Tab)', c.indent),
                sep(),
                btn(Icons.link, 'Link (Ctrl+K)', c.insertLink),
                btn(Icons.image_outlined, 'Image', c.insertImageTemplate),
                btn(
                  Icons.add_photo_alternate_outlined,
                  'Image from file',
                  c.insertImageFromFile,
                ),
                btn(Icons.content_paste, 'Paste image (clipboard)', () async {
                  final ok = await c.pasteImageFromClipboard();
                  if (!ok) showToast('No image on the clipboard');
                }),
                btn(Icons.table_chart_outlined, 'Table', c.insertTable),
                btn(Icons.data_object, 'Code block', c.insertCodeBlock),
                btn(Icons.horizontal_rule, 'Horizontal rule', c.insertRule),
                sep(),
                btn(
                  Icons.emoji_emotions_outlined,
                  'Emoji',
                  () => showMdEmojiPicker(context, c),
                ),
                btn(Icons.tag, 'Copy link to this header (#id)', () async {
                  final link = c.headerLinkAtCursor();
                  final msg = link == null
                      ? 'Put the cursor on a # header line first'
                      : 'Copied: $link';
                  if (link != null) {
                    await Clipboard.setData(ClipboardData(text: link));
                  }
                  {
                    showToast(msg);
                  }
                }),
                btn(Icons.toc, 'Insert table of contents', c.insertToc),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Appears only when verses are waiting (Manual insertion mode).
class MdPasteButton extends StatelessWidget {
  const MdPasteButton({super.key, required this.controller});
  final MarkdownEditorController controller;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: controller.pendingVerses,
      builder: (_, n, _) => n == 0
          ? const SizedBox.shrink()
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Badge(
                label: Text('$n'),
                child: IconButton(
                  tooltip: '$n verses to paste at the cursor',
                  icon: const Icon(Icons.content_paste_go),
                  onPressed: () {
                    final atCursor = controller.pastePending();
                    if (!atCursor) {
                      showToast(
                        'No cursor set, appending to end. ',
                      );
                    }
                  },
                ),
              ),
            ),
    );
  }
}

// ============================================================== status bar ===
class MdStatusBar extends StatelessWidget {
  const MdStatusBar({super.key, required this.controller});
  final MarkdownEditorController controller;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final style = TextStyle(fontSize: 12, color: cs.onSurfaceVariant);
    return Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: cs.surface,
        border: Border(top: BorderSide(color: cs.outline)),
      ),
      child: Row(
        children: [
          ValueListenableBuilder<MdSaveState>(
            valueListenable: controller.saveState,
            builder: (_, s, _) => Row(
              children: [
                Icon(
                  s == MdSaveState.saved
                      ? Icons.cloud_done_outlined
                      : Icons.sync,
                  size: 14,
                  color: cs.onSurfaceVariant,
                ),
                const SizedBox(width: 4),
                Text(switch (s) {
                  MdSaveState.saved => 'Saved',
                  MdSaveState.saving => 'Saving…',
                  MdSaveState.unsaved => 'Unsaved',
                }, style: style),
              ],
            ),
          ),
          const SizedBox(width: 16),
          // Cursor position: cheap loop, no allocations.
          ValueListenableBuilder<({int line, int col})>(
            valueListenable: controller.cursor,
            builder: (_, p, _) =>
                Text('Ln ${p.line}, Col ${p.col}', style: style),
          ),
          const Spacer(),
          ListenableBuilder(
            listenable: Listenable.merge([
              controller.wordCount,
              controller.charCount,
            ]),
            builder: (_, _) => Text(
              '${controller.wordCount.value} words · ${controller.charCount.value} chars',
              style: style,
            ),
          ),
        ],
      ),
    );
  }
}

// ================================================================= viewer ===
class MdViewer extends StatefulWidget {
  const MdViewer({
    super.key,
    required this.data,
    required this.theme,
    this.scrollController, // 1. Added optional scrollController parameter
    this.baseDir,
  });

  final String data;
  final MdTheme theme;
  final ScrollController? scrollController;
  final String? baseDir;

  @override
  State<MdViewer> createState() => _MdViewerState();
}

class _MdViewerState extends State<MdViewer> {
  // 2. Local fallback controller used only when widget.scrollController is null
  ScrollController? _internalScroll;
  final _keys = <String, GlobalKey>{}; // header slug -> key (for #links)

  ScrollController get _activeScroll =>
      widget.scrollController ?? (_internalScroll ??= ScrollController());

  @override
  void dispose() {
    _internalScroll?.dispose(); // Only dispose if we created the internal one
    super.dispose();
  }

  GlobalKey _keyFor(String slug) => _keys.putIfAbsent(slug, GlobalKey.new);

  void _jumpTo(String anchor) {
    String slug;
    try {
      slug = Uri.decodeComponent(anchor).toLowerCase();
    } catch (_) {
      slug = anchor.toLowerCase();
    }
    final ctx = _keys[slug]?.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
        alignment: 0.05,
      );
    }
  }

  Future<void> _openLink(String? href) async {
    if (href == null) return;
    if (href.startsWith('#')) {
      _jumpTo(href.substring(1));
      return;
    }
    final uri = Uri.tryParse(href);
    if (uri != null) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final th = widget.theme;
    final sheet = th.toStyleSheet();

    // GitHub-style de-duplication: "intro", "intro-1", "intro-2" ...
    final seen = <String, int>{};
    final headers = _MdHeaderBuilder(th, (title) {
      var slug = MarkdownEditorController.slugify(title);
      final n = seen[slug] ?? 0;
      seen[slug] = n + 1;
      if (n > 0) slug = '$slug-$n';
      return _keyFor(slug);
    });

    Widget body(String data) => MarkdownBody(
      data: data,
      selectable: false,
      softLineBreak: true,
      styleSheet: sheet,
      extensionSet: md.ExtensionSet.gitHubFlavored,
      builders: {
        for (final t in const ['h1', 'h2', 'h3', 'h4', 'h5', 'h6']) t: headers,
      },
      bulletBuilder: (p) {
        if (p.style == BulletStyle.orderedList) {
          return Text(
            '${p.index + 1}.',
            textAlign: TextAlign.right,
            style: sheet.listBullet,
          );
        }
        const glyphs = ['•', '◦', '▪'];
        return Text(
          glyphs[p.nestLevel % glyphs.length],
          textAlign: TextAlign.center,
          style: sheet.listBullet,
        );
      },
      onTapLink: (text, href, title) => _openLink(href),
      imageBuilder: (uri, title, alt) =>
          _MdImage(uri: uri, baseDir: widget.baseDir, theme: th),
    );

    return Container(
      color: th.c(MdColor.background),
      child: SelectionArea(
        child: SingleChildScrollView(
          controller: _activeScroll,
          padding: EdgeInsets.all(th.contentPadding),
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 900),
              child: SizedBox(
                width: double.infinity,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final seg in splitMdTables(widget.data))
                      seg.table
                          ? _MdTable(
                              markdown: seg.text,
                              theme: th,
                              sheet: sheet,
                              onLink: _openLink,
                              baseDir: widget.baseDir,
                            )
                          : body(seg.text),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Renders h1-h6 ourselves so each header gets a GlobalKey to scroll to.
/// Keeps bold / italic / code / strike / link formatting inside headers.
class _MdHeaderBuilder extends MarkdownElementBuilder {
  _MdHeaderBuilder(this.theme, this.keyFor);
  final MdTheme theme;
  final GlobalKey Function(String title) keyFor;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final style = preferredStyle ?? parentStyle ?? const TextStyle();
    return Padding(
      key: keyFor(element.textContent),
      padding: const EdgeInsets.only(top: 4),
      child: Text.rich(
        TextSpan(
          style: style,
          children: _spans(element.children ?? const <md.Node>[], style),
        ),
      ),
    );
  }

  List<InlineSpan> _spans(List<md.Node> nodes, TextStyle base) => [
    for (final n in nodes) _span(n, base),
  ];

  InlineSpan _span(md.Node n, TextStyle base) {
    if (n is md.Text) return TextSpan(text: n.text);
    if (n is md.Element) {
      final TextStyle? s = switch (n.tag) {
        'strong' => const TextStyle(fontWeight: FontWeight.w800),
        'em' => const TextStyle(fontStyle: FontStyle.italic),
        'del' => const TextStyle(decoration: TextDecoration.lineThrough),
        'code' =>
          theme
              .codeStyle((base.fontSize ?? 16) * 0.9)
              .copyWith(backgroundColor: theme.c(MdColor.codeBackground)),
        'a' => TextStyle(
          color: theme.c(MdColor.link),
          decoration: TextDecoration.underline,
        ),
        _ => null,
      };
      return TextSpan(
        style: s,
        children: _spans(n.children ?? const <md.Node>[], base),
      );
    }
    return const TextSpan();
  }
}

// ============================================================ emoji picker ===
const _emoji = [
  '😀',
  '😃',
  '😄',
  '😁',
  '😆',
  '😅',
  '😂',
  '🤣',
  '🙂',
  '😉',
  '😊',
  '😍',
  '😘',
  '😎',
  '🤔',
  '😐',
  '😴',
  '😢',
  '😭',
  '😡',
  '🤯',
  '😱',
  '🥳',
  '🤗',
  '🙄',
  '😬',
  '🤝',
  '👍',
  '👎',
  '👏',
  '🙌',
  '🙏',
  '💪',
  '👀',
  '❤️',
  '💔',
  '🔥',
  '✨',
  '⭐',
  '🎉',
  '🚀',
  '💡',
  '✅',
  '❌',
  '⚠️',
  '❓',
  '❗',
  '📌',
  '📎',
  '📝',
  '📚',
  '💻',
  '🐛',
  '🔧',
  '🔒',
  '🔑',
  '📦',
  '🌍',
  '☕',
  '🍕',
];

Future<void> showMdEmojiPicker(
  BuildContext context,
  MarkdownEditorController c,
) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Emoji'),
      content: SizedBox(
        width: 360,
        height: 320,
        child: Column(
          children: [
            Expanded(
              child: GridView.extent(
                maxCrossAxisExtent: 46,
                children: [
                  for (final e in _emoji)
                    InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () {
                        c.insertEmoji(e);
                        Navigator.pop(ctx);
                      },
                      child: Center(
                        child: Text(e, style: const TextStyle(fontSize: 24)),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Tip: typing :smile: or :rocket: also renders in the preview.',
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(ctx).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}

/// Inline markdown nodes -> spans (bold, italic, strike, code, links).
/// Link taps need [onLink] and a [recognizers] list the caller disposes.
List<InlineSpan> mdInlineSpans(
  List<md.Node> nodes,
  MdTheme theme,
  TextStyle base, {
  void Function(String href)? onLink,
  List<TapGestureRecognizer>? recognizers,
  Widget Function(Uri uri)? imageBuilder,
}) {
  final out = <InlineSpan>[];
  for (final n in nodes) {
    if (n is md.Text) {
      out.add(TextSpan(text: n.text));
    } else if (n is md.Element) {
      if (n.tag == 'br') {
        out.add(const TextSpan(text: '\n'));
        continue;
      }
      if (n.tag == 'img' && imageBuilder != null) {
        final uri = Uri.tryParse(n.attributes['src'] ?? '');
        if (uri != null) {
          out.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: imageBuilder(uri),
            ),
          );
          continue;
        }
      }
      TapGestureRecognizer? rec;
      final href = n.attributes['href'];
      if (n.tag == 'a' &&
          href != null &&
          onLink != null &&
          recognizers != null) {
        rec = TapGestureRecognizer()..onTap = () => onLink(href);
        recognizers.add(rec);
      }
      out.add(
        TextSpan(
          recognizer: rec,
          style: switch (n.tag) {
            'strong' => const TextStyle(fontWeight: FontWeight.w800),
            'em' => const TextStyle(fontStyle: FontStyle.italic),
            'del' => const TextStyle(decoration: TextDecoration.lineThrough),
            'code' =>
              theme
                  .codeStyle((base.fontSize ?? 16) * 0.9)
                  .copyWith(backgroundColor: theme.c(MdColor.codeBackground)),
            'a' => TextStyle(
              color: theme.c(MdColor.link),
              decoration: TextDecoration.underline,
            ),
            _ => null,
          },
          children: mdInlineSpans(
            n.children ?? const <md.Node>[],
            theme,
            base,
            onLink: onLink,
            recognizers: recognizers,
            imageBuilder: imageBuilder,
          ),
        ),
      );
    }
  }
  return out;
}

/// Horizontal scroll with a scrollbar (touch drag on phones, bar on desktop).
class _MdHScroll extends StatefulWidget {
  const _MdHScroll({required this.child});
  final Widget child;
  @override
  State<_MdHScroll> createState() => _MdHScrollState();
}

class _MdHScrollState extends State<_MdHScroll> {
  final _c = ScrollController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Scrollbar(
      controller: _c,
      child: SingleChildScrollView(
        controller: _c,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.only(bottom: 10), // room for the bar
        child: widget.child,
      ),
    ),
  );
}

/// Cuts markdown into plain chunks and table chunks (ignoring code fences).
List<({bool table, String text})> splitMdTables(String data) {
  // "| --- | :-: |", "--- | ---", "|---|"
  final sep = RegExp(r'^\s{0,3}\|?(\s*:?-+:?\s*\|)+(\s*:?-+:?\s*)?$');
  final lines = data
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .split('\n');
  final out = <({bool table, String text})>[];
  final buf = <String>[];

  void flush(bool table) {
    if (buf.isEmpty) return;
    out.add((table: table, text: buf.join('\n')));
    buf.clear();
  }

  var inCode = false;
  var i = 0;
  while (i < lines.length) {
    final l = lines[i];
    final t = l.trimLeft();
    if (t.startsWith('```') || t.startsWith('~~~')) {
      inCode = !inCode;
      buf.add(l);
      i++;
      continue;
    }
    if (!inCode &&
        l.contains('|') &&
        i + 1 < lines.length &&
        sep.hasMatch(lines[i + 1].trim())) {
      flush(false);
      buf
        ..add(l)
        ..add(lines[i + 1]);
      i += 2;
      while (i < lines.length &&
          lines[i].trim().isNotEmpty &&
          lines[i].contains('|')) {
        buf.add(lines[i]);
        i++;
      }
      flush(true);
      continue;
    }
    buf.add(l);
    i++;
  }
  flush(false);
  return out;
}

/// A table drawn by us: striped rows (optional) + horizontal scrolling.
class _MdTable extends StatefulWidget {
  const _MdTable({
    required this.markdown,
    required this.theme,
    required this.sheet,
    required this.onLink,
    required this.baseDir,
  });
  final String markdown;
  final MdTheme theme;
  final MarkdownStyleSheet sheet;
  final void Function(String? href) onLink;
  final String? baseDir;

  @override
  State<_MdTable> createState() => _MdTableState();
}

class _MdTableState extends State<_MdTable> {
  static const _maxCellWidth = 260.0; // wider text wraps inside the cell
  final _recs = <TapGestureRecognizer>[];

  void _disposeRecs() {
    for (final r in _recs) {
      r.dispose();
    }
    _recs.clear();
  }

  @override
  void dispose() {
    _disposeRecs();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecs();
    final theme = widget.theme;
    final sheet = widget.sheet;

    final doc = md.Document(extensionSet: md.ExtensionSet.gitHubFlavored);
    final nodes = doc.parseLines(widget.markdown.split('\n'));
    final table = nodes
        .whereType<md.Element>()
        .where((e) => e.tag == 'table')
        .firstOrNull;
    if (table == null) return Text(widget.markdown, style: sheet.p);

    // Collect <tr> rows from <thead>/<tbody>.
    final rows = <md.Element>[];
    for (final part
        in table.children?.whereType<md.Element>() ?? const <md.Element>[]) {
      if (part.tag == 'tr') {
        rows.add(part);
      } else {
        rows.addAll(
          part.children?.whereType<md.Element>().where((e) => e.tag == 'tr') ??
              const <md.Element>[],
        );
      }
    }
    if (rows.isEmpty) return const SizedBox.shrink();

    final cols = rows
        .map((r) => r.children?.whereType<md.Element>().length ?? 0)
        .reduce((a, b) => a > b ? a : b);

    final headStyle = sheet.tableHead ?? const TextStyle();
    final bodyStyle = sheet.tableBody ?? const TextStyle();

    var bodyIndex = 0;
    final tableRows = <TableRow>[];
    for (final tr in rows) {
      final cells =
          tr.children?.whereType<md.Element>().toList() ?? const <md.Element>[];
      final isHead = cells.isNotEmpty && cells.first.tag == 'th';

      Color? bg;
      if (isHead) {
        bg = theme.c(MdColor.surface);
      } else {
        if (theme.zebraTables) {
          bg = theme.c(
            bodyIndex.isEven ? MdColor.tableRowA : MdColor.tableRowB,
          );
        }
        bodyIndex++;
      }

      tableRows.add(
        TableRow(
          decoration: bg == null ? null : BoxDecoration(color: bg),
          children: [
            for (final cell in cells)
              _cell(cell, isHead ? headStyle : bodyStyle),
            for (var i = cells.length; i < cols; i++) const SizedBox.shrink(),
          ],
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.only(bottom: theme.paragraphSpacing),
      child: _MdHScroll(
        child: Table(
          defaultColumnWidth: const IntrinsicColumnWidth(),
          border: TableBorder.all(color: theme.c(MdColor.border)),
          children: tableRows,
        ),
      ),
    );
  }

  Widget _cell(md.Element cell, TextStyle style) {
    final css = cell.attributes['style'] ?? '';
    final align = css.contains('center')
        ? TextAlign.center
        : css.contains('right')
        ? TextAlign.right
        : TextAlign.left;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: _maxCellWidth),
      child: Padding(
        padding: widget.sheet.tableCellsPadding ?? const EdgeInsets.all(8),
        child: Text.rich(
          TextSpan(
            style: style,
            children: mdInlineSpans(
              cell.children ?? const <md.Node>[],
              widget.theme,
              style,
              onLink: widget.onLink,
              recognizers: _recs,
              imageBuilder: (uri) => _MdImage(
                uri: uri,
                baseDir: widget.baseDir,
                theme: widget.theme,
                compact: true,
              ),
            ),
          ),
          textAlign: align,
        ),
      ),
    );
  }
}

/// Image that shrinks to the available width and opens a zoom/pan view
/// when tapped. It shows a small thumbnail (made once, kept in the cache
/// folder); the zoom view loads the original.
class _MdImage extends StatefulWidget {
  const _MdImage({
    required this.uri,
    required this.baseDir,
    required this.theme,
    this.compact = false,
  });
  final Uri uri;
  final String? baseDir;
  final MdTheme theme;
  final bool compact;

  @override
  State<_MdImage> createState() => _MdImageState();
}

class _MdImageState extends State<_MdImage> {
  // Only used when there is no thumbnail (web images, GIFs, failures).
  static const _tableThumb = 160.0;
  static const _bodyThumb = 700.0;

  String? _path; // local file path, or null for web / unresolvable
  File? _thumb; // generated thumbnail, once ready
  bool _resolved = false; // false = still working on the thumbnail
  int _job = 0; // ignores answers that arrive after a change

  bool get _isWeb =>
      widget.uri.scheme == 'http' || widget.uri.scheme == 'https';

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  @override
  void didUpdateWidget(_MdImage old) {
    super.didUpdateWidget(old);
    if (old.uri != widget.uri ||
        old.baseDir != widget.baseDir ||
        old.compact != widget.compact) {
      _prepare();
    }
  }

  String? _localPath() {
    final uri = widget.uri;
    if (uri.scheme == 'file') return uri.toFilePath();
    if (uri.scheme.isEmpty) {
      String rel;
      try {
        rel = Uri.decodeComponent(uri.path);
      } catch (_) {
        rel = uri.path;
      }
      return pth.isAbsolute(rel)
          ? rel
          : (widget.baseDir == null ? null : pth.join(widget.baseDir!, rel));
    }
    return null;
  }

  void _prepare() {
    final job = ++_job;
    final path = _isWeb ? null : _localPath();
    _path = path;
    _thumb = null;
    _resolved = true;
    if (path == null) return;

    final width = widget.compact ? MdThumbs.small : MdThumbs.large;
    final hit = MdThumbs.instance.peek(path, width);
    if (hit != null) {
      _thumb = hit.file; // known already: no placeholder flicker
      return;
    }
    _resolved = false;
    MdThumbs.instance.get(path, width).then((f) {
      if (!mounted || job != _job) return;
      setState(() {
        _thumb = f;
        _resolved = true;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final compact = widget.compact;
    final muted = widget.theme.c(MdColor.mutedText);
    final broken = Icon(Icons.broken_image_outlined, color: muted);

    final path = _path;
    final ImageProvider? full = _isWeb
        ? NetworkImage(widget.uri.toString())
        : (path == null ? null : FileImage(File(path)));
    if (full == null) return broken;

    // Thumbnail still being made: a cheap placeholder, no big file loaded.
    if (path != null && !_resolved) {
      return SizedBox(
        width: compact ? 160 : null,
        height: compact ? 100 : 160,
        child: Center(child: Icon(Icons.image_outlined, color: muted)),
      );
    }

    final ImageProvider shown;
    if (_thumb != null) {
      shown = FileImage(_thumb!);
    } else {
      // No thumbnail: decode the original at a reduced size instead.
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final w = ((compact ? _tableThumb : _bodyThumb) * dpr).round();
      shown = ResizeImage.resizeIfNeeded(w, null, full);
    }

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: compact ? 160 : double.infinity,
        maxHeight: compact ? 160 : 600,
      ),
      child: MouseRegion(
        cursor: SystemMouseCursors.zoomIn,
        child: GestureDetector(
          onTap: () => showMdImageZoom(context, full),
          child: Image(
            image: shown,
            fit: BoxFit.scaleDown,
            errorBuilder: (_, _, _) => broken,
          ),
        ),
      ),
    );
  }
}

/// Full-screen pinch / pan / mouse-wheel zoom.
void showMdImageZoom(BuildContext context, ImageProvider provider) {
  // Safety cap: a huge photo is decoded at most 4096 px wide.
  final capped = ResizeImage.resizeIfNeeded(4096, null, provider);
  showDialog<void>(
    context: context,
    barrierColor: Colors.black87,
    builder: (ctx) => Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: Stack(
        children: [
          Positioned.fill(
            child: InteractiveViewer(
              minScale: 0.5,
              maxScale: 8,
              child: Center(
                child: Image(image: capped, fit: BoxFit.contain),
              ),
            ),
          ),
          Positioned(
            top: 8,
            right: 8,
            child: SafeArea(
              child: IconButton(
                icon: const Icon(Icons.close, color: Colors.white),
                onPressed: () => Navigator.pop(ctx),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
