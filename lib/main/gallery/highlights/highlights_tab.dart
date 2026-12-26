import 'package:dba2/core.dart';
import 'package:dba2/main/controllers/bible_controller.dart';
import 'package:dba2/main/gallery/common.dart';
import 'package:dba2/main/gallery/models.dart' show abbreviate;
import 'package:dba2/main/models/bible_book.dart';
import 'package:dba2/main/models/chapter_view.dart' show HighlightTarget;
import 'package:dba2/main/ui/book_abbreviations.dart';
import 'package:dba2/storage/shared_state.dart';
import 'package:dba2/ui/controlbox/verse_selection.dart';
import 'package:dba2/ui/translations/services/translation_store.dart';
import 'package:dba2/ui/controlbox/control_box.dart' show kHighlightColors;
import 'package:dba2/ui/controlbox/text_highlight_store.dart';

import 'dart:async';

import 'package:sqlite3/sqlite3.dart' as sqlite3;

// ---------------------------------------------------------------------------
// Search: "john 3", "jhn 3,5", "jn 3-5", "1 jn", "ps 23"
// ---------------------------------------------------------------------------

class _Query {
  const _Query({this.books, this.chapters});
  final Set<String>? books; // null = any book
  final Set<int>? chapters; // null = any chapter
  static const none = _Query(books: {}); // matches nothing
}

String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[ .]'), '');

bool _subseq(String q, String s) {
  if (q.isEmpty || !s.startsWith(q[0])) return false;
  var i = 0;
  for (final c in s.codeUnits) {
    if (i < q.length && q.codeUnitAt(i) == c) i++;
  }
  return i == q.length;
}

Set<String> _matchBooks(String key, List<BibleBook> books) {
  final tier1 = <String>{};
  final tier2 = <String>{};
  for (final b in books) {
    final name = _norm(b.englishName);
    final abbr = _norm(kBookAbbr[b.englishName] ?? '');
    if (b.id.toLowerCase() == key || abbr == key || name.startsWith(key)) {
      tier1.add(b.id);
    } else if (_subseq(key, name)) {
      tier2.add(b.id); // "jn" -> John, Jonah
    }
  }
  return tier1.isNotEmpty ? tier1 : tier2;
}

Set<int>? _parseChapters(String s) {
  s = s.replaceAll(RegExp(r'\s'), '');
  if (s.isEmpty) return null;
  final out = <int>{};
  for (final part in s.split(',')) {
    final r = part.split(RegExp(r'[-–]'));
    final a = int.tryParse(r.first);
    if (a == null) continue;
    final b = r.length > 1 ? (int.tryParse(r.last) ?? a) : a;
    for (var c = a; c <= b && c - a < 200; c++) {
      out.add(c);
    }
  }
  return out.isEmpty ? null : out;
}

_Query _parse(String raw, List<BibleBook> books) {
  final q = raw.trim().toLowerCase();
  if (q.isEmpty) return const _Query();
  final m = RegExp(r'^([1-3]?)\s*([a-z][a-z .]*?)\s*([\d,\-–\s]*)$')
      .firstMatch(q);
  if (m == null) return _Query.none;
  final found = _matchBooks('${m[1]}${_norm(m[2]!)}', books);
  if (found.isEmpty) return _Query.none;
  return _Query(books: found, chapters: _parseChapters(m[3]!));
}

// ---------------------------------------------------------------------------
// Grouping: consecutive verses with the same translation + colour = one row
// ---------------------------------------------------------------------------

enum _View { refs, verses, words }

/// color == null: the verse has coloured words but no whole-verse colour.
typedef _Item = ({String tr, String bk, int ch, int vs, Color? color});

class _Group {
  _Group(this.tr, this.bk, this.ch, this.start, this.color) : end = start;
  final String tr, bk;
  final int ch, start;
  int end;
  final Color? color;
}

String _verseKey(String tr, String bk, int ch, int vs) => '$tr|$bk|$ch|$vs';

/// Whole-verse highlights, plus (Words view) verses that only have word colours.
List<_Item> _items(
  HighlightStore hl,
  List<WordEntry> words,
  String currentTr,
) {
  final items = <_Item>[
    for (final e in hl.entries())
      (tr: e.tr, bk: e.bk, ch: e.ch, vs: e.vs, color: e.color),
  ];
  final colors = {
    for (final i in items) _verseKey(i.tr, i.bk, i.ch, i.vs): i.color,
  };
  final seen = <String>{};
  for (final w in words) {
    if (!seen.add(_verseKey(w.tr, w.bk, w.ch, w.vs))) continue;
    // In shared-highlight mode the whole-verse entries have tr == ''.
    final color = colors[_verseKey(hl.common ? '' : w.tr, w.bk, w.ch, w.vs)];
    final alreadyShown = color != null && (!hl.common || w.tr == currentTr);
    if (!alreadyShown) {
      items.add((tr: w.tr, bk: w.bk, ch: w.ch, vs: w.vs, color: color));
    }
  }
  return items;
}

List<_Group> _group(
  List<_Item> items,
  BibleController bible,
  _Query q,
  Color? only,
) {
  final order = {for (final b in bible.books) b.id: b.order};
  int ord(String id) => order[id] ?? 9999;

  final list =
      items.where((e) {
        if (only != null && e.color != only) return false;
        if (q.books != null && !q.books!.contains(e.bk)) return false;
        if (q.chapters != null && !q.chapters!.contains(e.ch)) return false;
        return true;
      }).toList()..sort((a, b) {
        var c = a.tr.compareTo(b.tr);
        if (c == 0) c = ord(a.bk).compareTo(ord(b.bk));
        if (c == 0) c = a.bk.compareTo(b.bk);
        if (c == 0) c = a.ch.compareTo(b.ch);
        if (c == 0) c = a.vs.compareTo(b.vs);
        return c;
      });

  final out = <_Group>[];
  for (final e in list) {
    final last = out.isEmpty ? null : out.last;
    if (last != null &&
        last.tr == e.tr &&
        last.bk == e.bk &&
        last.ch == e.ch &&
        last.color == e.color &&
        last.end + 1 == e.vs) {
      last.end = e.vs;
    } else {
      out.add(_Group(e.tr, e.bk, e.ch, e.vs, e.color));
    }
  }
  return out;
}

String _clean(String s) =>
    s.replaceAll('\u00A0', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

/// Finds where each coloured word sits in [text]. The saved offsets come from
/// the reader's layout, which can differ a little from the plain database text,
/// so we search for the saved words and take the match nearest the offset.
List<TextHl> _place(String text, List<WordEntry> words, int base) {
  final found = <TextHl>[];
  for (final w in words) {
    final snippet = _clean(w.snippet);
    var at = -1;
    if (snippet.isNotEmpty) {
      var i = text.indexOf(snippet);
      while (i >= 0) {
        if (at < 0 || (i - w.start).abs() < (at - w.start).abs()) at = i;
        i = text.indexOf(snippet, i + 1);
      }
    }
    // Old highlights without saved words fall back to the offsets.
    final a = at >= 0 ? at : w.start.clamp(0, text.length);
    final b = at >= 0 ? at + snippet.length : w.end.clamp(a, text.length);
    if (b > a) {
      found.add((start: base + a, end: base + b, color: w.color, snippet: ''));
    }
  }
  return found..sort((x, y) => x.start.compareTo(y.start));
}

/// Reads verse text, keeping each translation file open while the tab lives.
class _VerseTexts {
  _VerseTexts(this._store);
  final TranslationStore _store;
  final _dbs = <String, sqlite3.Database>{};

  bool isOpen(String tr) => _dbs.containsKey(tr);

  Future<void> open(String tr) async {
    if (_dbs.containsKey(tr)) return;
    try {
      final f = await _store.fileFor(tr);
      if (!f.existsSync()) return;
      _dbs[tr] ??= sqlite3.sqlite3.open(
        f.path,
        mode: sqlite3.OpenMode.readOnly,
      );
    } catch (_) {}
  }

  /// Instant read; only valid once [open] has finished for [tr].
  List<String> textsSync(String tr, String bk, int ch, int from, int to) {
    final db = _dbs[tr];
    if (db == null) return List<String>.filled(to - from + 1, '');
    final rows = db.select(
      'SELECT number, text FROM ChapterVerse '
      'WHERE bookId = ? AND chapterNumber = ? AND number BETWEEN ? AND ?',
      [bk, ch, from, to],
    );
    final m = {
      for (final r in rows) r['number'] as int: (r['text'] ?? '').toString(),
    };
    return [for (var v = from; v <= to; v++) m[v] ?? ''];
  }

  void dispose() {
    for (final d in _dbs.values) {
      d.close();
    }
    _dbs.clear();
  }
}

// ---------------------------------------------------------------------------
// THE TAB
// ---------------------------------------------------------------------------

class HighlightsTab extends StatefulWidget {
  const HighlightsTab({super.key, this.onJump});

  /// Called after "Go to verse" (use it to close the sidebar, like the
  /// Topics tab does).
  final VoidCallback? onJump;

  @override
  State<HighlightsTab> createState() => _HighlightsTabState();
}

class _HighlightsTabState extends State<HighlightsTab> {
  final _search = TextEditingController();
  late final _reader = _VerseTexts(context.read<TranslationStore>());
  final _textCache = <String, List<String>>{};
  final _opening = <String>{};

  List<String>? _textFor(_Group g, String tr) {
    if (!_reader.isOpen(tr)) {
      if (_opening.add(tr)) {
        _reader.open(tr).then((_) {
          if (mounted) setState(() {});
        });
      }
      return null; // only for the very first moments
    }
    return _textCache.putIfAbsent(
      '$tr|${g.bk}|${g.ch}|${g.start}-${g.end}',
      () => _reader.textsSync(tr, g.bk, g.ch, g.start, g.end),
    );
  }

  late final HighlightStore _hl = context.read<HighlightStore>();
  late final TextHighlightStore _tw = context.read<TextHighlightStore>();

  _View _view = _View.refs;
  Color? _only;

  String _q = ''; // the search text actually applied (debounced)
  Timer? _debounce;
  String? _lastTr;

  // Cached results; null = needs recomputing.
  List<_Group>? _groups;
  Set<Color> _colors = {};
  Map<String, List<WordEntry>> _wordMap = {};

  @override
  void initState() {
    super.initState();
    _hl.addListener(_invalidate);
    _tw.addListener(_invalidate);
    _search.addListener(() {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 250), () {
        if (!mounted || _q == _search.text) return;
        _q = _search.text;
        _invalidate();
      });
    });
  }

  void _invalidate() {
    if (!mounted) return;
    setState(() => _groups = null);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _hl.removeListener(_invalidate);
    _tw.removeListener(_invalidate);
    _search.dispose();
    _reader.dispose();
    super.dispose();
  }

  void _ensure(BibleController bible) {
    if (_groups != null) return;
    // Chips come from whole-verse colours only, in every view.
    _colors = {for (final e in _hl.entries()) e.color};
    final words = _view == _View.words ? _tw.entries() : <WordEntry>[];
    _wordMap = {};
    for (final w in words) {
      (_wordMap[_verseKey(w.tr, w.bk, w.ch, w.vs)] ??= []).add(w);
    }
    _groups = _group(
      _items(_hl, words, bible.translationId),
      bible,
      _parse(_q, bible.books),
      _colors.contains(_only) ? _only : null,
    );
  }

  Widget _viewToggle() {
    return LayoutBuilder(
      builder: (context, c) {
        final narrow = c.maxWidth < 300; // drop the icons on slim sidebars
        final cs = Theme.of(context).colorScheme;
        ButtonSegment<_View> seg(_View v, IconData icon, String label) =>
            ButtonSegment(
              value: v,
              icon: narrow ? null : Icon(icon, size: 18),
              label: Text(label, maxLines: 1),
            );
        return SizedBox(
          width: double.infinity,
          child: SegmentedButton<_View>(
            showSelectedIcon: false,
            style: ButtonStyle(
              visualDensity: VisualDensity.compact,
              padding: const WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 8),
              ),
              backgroundColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.selected)
                    ? cs.tertiary
                    : cs.secondaryContainer,
              ),
            ),
            segments: [
              seg(_View.refs, Icons.list, 'Refs'),
              seg(_View.verses, Icons.format_quote, '& Verses'),
              seg(_View.words, Icons.text_fields, '& Words'),
            ],
            selected: {_view},
            onSelectionChanged: (s) {
              _view = s.first;
              _invalidate();
            },
          ),
        );
      },
    );
  }

  Future<void> _go(
    BibleController bible,
    String tr,
    String bk,
    int ch,
    int vs,
  ) async {
    final id = tr.isEmpty ? bible.translationId : tr;
    if (id != bible.translationId) await bible.setTranslation(id);
    bible.goTo(bk, ch, verse: vs, log: true);
    widget.onJump?.call();
  }

  @override
  Widget build(BuildContext context) {
    final bible = context.read<BibleController>();
    final tr = context.select<BibleController, String>((b) => b.translationId);
    final wordStyle = context.select<AppSettings, TextHlStyle>(
      (s) => s.textHlStyle,
    );
    if (_lastTr != tr) {
      _lastTr = tr;
      _groups = null;
    }
    _ensure(bible);
    final groups = _groups!;

    return Column(
      children: [
        GallerySearchField(
          controller: _search,
          hint: 'Book and chapter: John 3, jn 3-5, ps 23',
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
          child: _viewToggle(),
        ),
        _chips(_colors),
        Expanded(
          child: groups.isEmpty
              ? Center(
                  child: Text(
                    _q.trim().isEmpty
                        ? 'No highlights yet'
                        : 'No highlights match',
                  ),
                )
              : ListView.builder(
                  // build ~1200px beyond the screen, up and down
                  scrollCacheExtent: const ScrollCacheExtent.pixels(1200),
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 24),
                  itemCount: groups.length,
                  itemBuilder: (_, i) => _card(bible, groups[i], wordStyle),
                ),
        ),
      ],
    );
  }

  /// The verse text of one card. In the Words view, words are painted too.
  Widget _body(_Group g, String tr, TextHlStyle wordStyle) {
    final texts = _textFor(g, tr);
    if (texts == null) {
      // Roughly the right height, so the first paint is close.
      return SizedBox(height: 22.0 * (g.end - g.start + 1) + 20);
    }
    final words = _view == _View.words;
    final spans = <TextSpan>[];
    final ranges = <TextHl>[];
    var pos = 0;
    void add(String s, [TextStyle? style]) {
      spans.add(TextSpan(text: s, style: style));
      pos += s.length;
    }

    for (var i = 0; i < texts.length; i++) {
      final vs = g.start + i;
      if (texts.length > 1) {
        add('$vs. ', const TextStyle(fontWeight: FontWeight.bold));
      }
      final text = words ? _clean(texts[i]) : texts[i].trim();
      if (words) {
        final mine = _wordMap[_verseKey(tr, g.bk, g.ch, vs)] ?? const [];
        ranges.addAll(_place(text, mine, pos));
      }
      add('$text ');
    }

    return Padding(
      padding: const EdgeInsets.only(right: 8),
      // HighlightTarget must sit directly above the RichText.
      child: HighlightTarget(
        ranges: ranges,
        style: wordStyle,
        child: RichText(
          textScaler: MediaQuery.textScalerOf(context),
          text: TextSpan(
            style: DefaultTextStyle.of(context).style,
            children: spans,
          ),
        ),
      ),
    );
  }

  Widget _card(BibleController bible, _Group g, TextHlStyle wordStyle) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final tr = g.tr.isEmpty ? bible.translationId : g.tr;
    final full = _view != _View.refs;

    final book = bible.books.where((b) => b.id == g.bk).firstOrNull;
    final name = book?.englishName ?? g.bk;
    final range = g.start == g.end ? '${g.start}' : '${g.start}-${g.end}';
    final label = '$name ${g.ch}:$range';
    final abbr = g.tr.isEmpty ? '' : '  (${abbreviate(g.tr)})';

    final header = Row(
      children: [
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: label,
                  style: tt.titleSmall?.copyWith(fontWeight: FontWeight.bold),
                ),
                TextSpan(text: abbr, style: tt.bodySmall),
              ],
            ),
          ),
        ),
        TextButton(
          onPressed: () => _go(bible, g.tr, g.bk, g.ch, g.start),
          child: const Text('Go to verse ↣'),
        ),
      ],
    );

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Container(
        padding: EdgeInsets.fromLTRB(12, 6, 6, full ? 10 : 6),
        decoration: BoxDecoration(
          color: full
              ? g.color?.withValues(alpha: 0.22) ?? cs.secondaryContainer
              : cs.tertiary,
          borderRadius: BorderRadius.circular(12),
          border: Border(
            left: BorderSide(color: g.color ?? Colors.transparent, width: 5),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [header, if (full) _body(g, tr, wordStyle)],
        ),
      ),
    );
  }

  Widget _chips(Iterable<Color> colors) {
    final used = colors.toSet().toList()
      ..sort(
        (a, b) =>
            kHighlightColors.indexOf(a).compareTo(kHighlightColors.indexOf(b)),
      );
    if (used.length < 2) return const SizedBox.shrink();
    final ring = Theme.of(context).colorScheme.onSurface;
    return SizedBox(
      height: 44,
      child: LayoutBuilder(
        builder: (context, c) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: (c.maxWidth - 20).clamp(0.0, double.infinity),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (final col in used)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    child: GestureDetector(
                      onTap: () {
                        _only = _only == col ? null : col;
                        _invalidate();
                      },
                      child: Container(
                        width: 34, // pill width: change to taste
                        height: 18,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(4),
                          color: col,
                          border: _only == col
                              ? Border.all(color: ring, width: 1.5)
                              : null,
                        ),
                        child: _only == col
                            ? const Icon(
                                Icons.check,
                                size: 10,
                                color: Colors.white,
                              )
                            : null,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
