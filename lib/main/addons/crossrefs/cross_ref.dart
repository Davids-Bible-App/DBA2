import 'package:dba2/main/controllers/split_controller.dart';
import 'package:dba2/ui/widgets/toast.dart';
import 'package:dba2/ui/widgets/draggable_snap_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3lib;

import 'package:dba2/main/addons/addon_controller.dart';
import 'package:dba2/main/addons/addon_store.dart';
import 'package:dba2/main/controllers/bible_controller.dart';
import 'package:dba2/ui/translations/services/translation_catalog.dart';

import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

// ---------------------------------------------------------------------------
// MODEL: "GEN.4.1" or "GEN.4.25-GEN.4.26"
// ---------------------------------------------------------------------------

class CrossRefTarget {
  const CrossRefTarget({
    required this.bookId,
    required this.chapter,
    required this.startVerse,
    required this.endVerse,
  });

  final String bookId;
  final int chapter;
  final int startVerse;
  final int endVerse;

  bool get isRange => endVerse != startVerse;

  static CrossRefTarget? parse(String raw) {
    try {
      final parts = raw.split('-');
      final s = parts.first.split('.');
      final e = parts.length > 1 ? parts[1].split('.') : s;
      return CrossRefTarget(
        bookId: s[0],
        chapter: int.parse(s[1]),
        startVerse: int.parse(s[2]),
        endVerse: int.parse(e[2]), // like your Rust: same chapter assumed
      );
    } catch (_) {
      return null; // malformed row: skip it
    }
  }
}

// ---------------------------------------------------------------------------
// REPOSITORY: read-only access to cross_refs.db.
// Opens and closes per call (cheap), so install/remove just works.
// ---------------------------------------------------------------------------

class CrossRefRepository {
  CrossRefRepository(this._store);
  static final instance = CrossRefRepository(AddonStore.instance);

  final AddonStore _store;

  Future<T?> _withDb<T>(T Function(sqlite3lib.Database db) action) async {
    final file = await _store.fileFor(kCrossRefsDb);
    if (!file.existsSync()) return null; // graceful exit, like your Rust
    sqlite3lib.Database? db;
    try {
      db = sqlite3lib.sqlite3.open(
        file.path,
        mode: sqlite3lib.OpenMode.readOnly,
      );
      return action(db);
    } catch (e) {
      debugPrint('cross_refs.db error: $e');
      return null;
    } finally {
      db?.close();
    }
  }

  /// Verse numbers in this chapter that have cross references.
  Future<Set<int>> versesWithRefs(String bookId, int chapter) async {
    final result = await _withDb((db) {
      final rows = db.select(
        'SELECT DISTINCT source_verse FROM cross_refs '
        'WHERE source_verse LIKE ?',
        ['${bookId.toUpperCase()}.$chapter.%'],
      );
      final out = <int>{};
      for (final r in rows) {
        final n = int.tryParse((r['source_verse'] as String).split('.').last);
        if (n != null) out.add(n);
      }
      return out;
    });
    return result ?? <int>{};
  }

  Future<List<CrossRefTarget>> refsFor(
    String bookId,
    int chapter,
    int verse,
  ) async {
    final key = '${bookId.toUpperCase()}.$chapter.$verse';
    final result = await _withDb((db) {
      final rows = db.select(
        'SELECT target_verse FROM cross_refs WHERE source_verse = ?',
        [key],
      );
      return [
        for (final r in rows)
          ?CrossRefTarget.parse(r['target_verse'] as String),
      ];
    });
    return result ?? <CrossRefTarget>[];
  }
}

/// Reopens the last cross reference lookup. Safe to call from any button.
/// Reopens the last cross reference lookup. Safe to call from any button.
Future<void> reopenLastCrossRefSheet(BuildContext context) async {
  final memory = CrossRefMemory.instance;
  await memory.ensureLoaded(); // reads the saved history on first use
  final last = memory.last;
  if (last == null) {
    showToast('No cross reference lookup yet');
    return;
  }
  if (!context.mounted) return; // we awaited, so check the context is alive
  return showCrossRefSheet(
    context,
    bible: context.read<BibleController>(),
    bookId: last.bookId,
    chapter: last.chapter,
    verse: last.verse,
    translationId: last.translationId,
  );
}

// ---------------------------------------------------------------------------
// LOADER: finds which verses of a chapter have refs, and hands them to
// [builder]. Reloads when the chapter changes or the addon is installed.
// ---------------------------------------------------------------------------

class ChapterCrossRefs extends StatefulWidget {
  const ChapterCrossRefs({
    super.key,
    required this.bookId,
    required this.chapter,
    required this.builder,
  });

  final String bookId;
  final int chapter;
  final Widget Function(BuildContext context, Set<int> verses) builder;

  @override
  State<ChapterCrossRefs> createState() => _ChapterCrossRefsState();
}

class _ChapterCrossRefsState extends State<ChapterCrossRefs> {
  Set<int> _verses = const {};
  bool? _has;
  int _token = 0; // ignores answers from an older chapter

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final has = Provider.of<AddonController>(context).hasCrossRefs;
    if (has != _has) {
      _has = has;
      _refresh();
    }
  }

  @override
  void didUpdateWidget(ChapterCrossRefs old) {
    super.didUpdateWidget(old);
    if (old.bookId != widget.bookId || old.chapter != widget.chapter) {
      _refresh();
    }
  }

  void _refresh() {
    final token = ++_token;
    _verses = const {}; // no stale symbols (build runs right after this)
    if (_has != true) return;
    CrossRefRepository.instance
        .versesWithRefs(widget.bookId, widget.chapter)
        .then((v) {
          if (!mounted || token != _token) return;
          setState(() => _verses = v);
        });
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _verses);
}

// ---------------------------------------------------------------------------
// LOOKUP HISTORY (remembered between app launches)
// ---------------------------------------------------------------------------
class CrossRefLookup {
  const CrossRefLookup({
    required this.bookId,
    required this.chapter,
    required this.verse,
    required this.translationId,
  });
  final String bookId;
  final int chapter;
  final int verse;
  final String translationId; // which pane/translation it came from

  bool sameAs(CrossRefLookup o) =>
      bookId == o.bookId &&
      chapter == o.chapter &&
      verse == o.verse &&
      translationId == o.translationId;

  Map<String, dynamic> toJson() => {
    'b': bookId,
    'c': chapter,
    'v': verse,
    't': translationId,
  };

  /// Returns null for anything malformed, so bad saved data is just skipped.
  static CrossRefLookup? fromJson(Object? j) {
    if (j is! Map) return null;
    final b = j['b'], c = j['c'], v = j['v'], t = j['t'];
    if (b is String && c is int && v is int && t is String) {
      return CrossRefLookup(
        bookId: b,
        chapter: c,
        verse: v,
        translationId: t,
      );
    }
    return null;
  }
}

class CrossRefMemory {
  CrossRefMemory._();
  static final instance = CrossRefMemory._();

  static const int maxItems = 20;
  static const _kKey = 'crossRefHistory';

  final List<CrossRefLookup> _items = [];
  int _index = -1; // which item is "current"; -1 = no history yet
  Future<void>? _loading;

  /// The current lookup (what "reopen last" shows).
  CrossRefLookup? get last => _index >= 0 ? _items[_index] : null;

  bool get canGoPrev => _index > 0;
  bool get canGoNext => _index >= 0 && _index < _items.length - 1;
  int get length => _items.length;
  int get position => _index + 1; // 1-based, for "3 of 7"

  /// Loads the saved history once. Safe to call many times.
  Future<void> ensureLoaded() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kKey);
      if (raw == null) return;
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final list = (data['items'] as List?) ?? const [];
      _items
        ..clear()
        ..addAll(list.map(CrossRefLookup.fromJson).whereType<CrossRefLookup>());
      final saved = (data['index'] as int?) ?? _items.length - 1;
      _index = _items.isEmpty ? -1 : saved.clamp(0, _items.length - 1);
    } catch (e) {
      debugPrint('Unable to load cross ref history: $e');
    }
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _kKey,
        jsonEncode({
          'index': _index,
          'items': [for (final i in _items) i.toJson()],
        }),
      );
    } catch (e) {
      debugPrint('Unable to save cross ref history: $e');
    }
  }

  /// Adds a new lookup at the end (oldest dropped beyond [maxItems]).
  void push(CrossRefLookup l) {
    final cur = last;
    if (cur != null && cur.sameAs(l)) return; // already the current one
    _items.add(l);
    while (_items.length > maxItems) {
      _items.removeAt(0);
    }
    _index = _items.length - 1;
    unawaited(_save());
  }

  CrossRefLookup? prev() {
    if (!canGoPrev) return null;
    _index--;
    unawaited(_save());
    return last;
  }

  CrossRefLookup? next() {
    if (!canGoNext) return null;
    _index++;
    unawaited(_save());
    return last;
  }
}

// ---------------------------------------------------------------------------
// SHEET
// ---------------------------------------------------------------------------
Future<void> showCrossRefSheet(
  BuildContext context, {
  required BibleController bible,
  required String bookId,
  required int chapter,
  required int verse,
  String? translationId,
  // Kept only so any older callers still compile. The sheet now works out
  // the text and abbreviation itself from the translationId.
  String Function(String bk, int ch, int start, int end)? textOf,
  String? abbr,
}) async {
  final memory = CrossRefMemory.instance;
  await memory.ensureLoaded();

  final lookup = CrossRefLookup(
    bookId: bookId,
    chapter: chapter,
    verse: verse,
    translationId: translationId ?? bible.translationId,
  );
  memory.push(lookup);

  if (!context.mounted) return;
  final split = context.read<SplitController>();

  return showModalSnapSheet<void>(
    context: context,
    positions: .two(min: 0.5, max: 0.9, starting: 0.5),
    sheetKey: 'crossRef',
    resizeContent: true, // list viewport matches the visible sheet
    builder: (_) => CrossRefSheet(bible: bible, split: split, initial: lookup),
  );
}

class CrossRefSheet extends StatefulWidget {
  const CrossRefSheet({
    super.key,
    required this.bible,
    required this.split,
    required this.initial,
  });

  final BibleController bible;
  final SplitController split;
  final CrossRefLookup initial;

  @override
  State<CrossRefSheet> createState() => _CrossRefSheetState();
}

/// Keeps a fixed-height header pinned at the top of a CustomScrollView.
class _PinnedHeader extends SliverPersistentHeaderDelegate {
  _PinnedHeader({required this.height, required this.child});

  final double height;
  final Widget child;

  @override
  double get minExtent => height;
  @override
  double get maxExtent => height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) => child;

  // The child changes when you press Prev/Next, so always rebuild.
  @override
  bool shouldRebuild(covariant _PinnedHeader old) => true;
}

class _CrossRefSheetState extends State<CrossRefSheet> {
  late CrossRefLookup _look = widget.initial;
  // Replaced only when the lookup changes, so rebuilds don't re-query the db.
  late Future<List<CrossRefTarget>> _refs = _load(_look);

  Future<List<CrossRefTarget>> _load(CrossRefLookup l) =>
      CrossRefRepository.instance.refsFor(l.bookId, l.chapter, l.verse);

  /// Switch the sheet to another lookup (used by Prev/Next).
  void _show(CrossRefLookup? l) {
    if (l == null) return;
    setState(() {
      _look = l;
      _refs = _load(l);
    });
  }

  String _bookName(String id) {
    for (final b in widget.bible.books) {
      if (b.id.toUpperCase() == id.toUpperCase()) return b.englishName;
    }
    return id;
  }

  /// Text + abbreviation for the current lookup: the pane it came from if
  /// that pane is still open, otherwise the primary translation.
  ({String Function(String, int, int, int) textOf, String abbr}) _source() {
    for (final p in widget.split.panes) {
      if (p.id == _look.translationId) {
        return (textOf: p.passageText, abbr: p.info.abbr);
      }
    }
    final bible = widget.bible;
    return (
      textOf: bible.passageText,
      abbr: bible.hasTranslation
          ? translationFor(bible.translationId).abbr
          : '',
    );
  }

  /// Closes the sheet and takes the reader to a verse.
  void _openVerse(String bookId, int chapter, int verse) {
    final book = widget.bible.books.where(
      (b) => b.id.toUpperCase() == bookId.toUpperCase(),
    );
    if (book.isEmpty) return;
    Navigator.of(context).pop(); // close the sheet first
    widget.bible.goTo(book.first.id, chapter, verse: verse, log: true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mem = CrossRefMemory.instance;
    final src = _source();

    return FutureBuilder<List<CrossRefTarget>>(
      future: _refs,
      builder: (context, snap) {
        final done = snap.connectionState == ConnectionState.done;
        final refs = snap.data ?? const <CrossRefTarget>[];
        final n = refs.length;

        return CustomScrollView(
          slivers: [
            SliverPersistentHeader(
              pinned: true,
              delegate: _PinnedHeader(
                height: 68,
                child: Material(
                  // Opaque, so the list doesn't show through when it scrolls under.
                  color:
                      theme.bottomSheetTheme.backgroundColor ??
                      theme.colorScheme.surface,
                  child: Column(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            IconButton(
                              tooltip: 'Previous lookup',
                              icon: const Icon(Icons.chevron_left),
                              onPressed: mem.canGoPrev
                                  ? () => _show(mem.prev())
                                  : null,
                            ),
                            Expanded(
                              child: InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onTap: () => _openVerse(
                                  _look.bookId,
                                  _look.chapter,
                                  _look.verse,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text.rich(
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        TextSpan(
                                          style: theme.textTheme.titleMedium,
                                          children: [
                                            TextSpan(
                                              text:
                                                  '($n) ${n == 1 ? 'Cross Reference' : 'Cross References'} · ',
                                            ),
                                            TextSpan(
                                              text:
                                                  '${_bookName(_look.bookId)} ${_look.chapter}:${_look.verse}',
                                              style: TextStyle(
                                                color:
                                                    theme.colorScheme.primary,
                                                decoration:
                                                    TextDecoration.underline,
                                                decorationColor:
                                                    theme.colorScheme.primary,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      if (mem.length > 1)
                                        Text(
                                          'Lookup ${mem.position} of ${mem.length}',
                                          style: theme.textTheme.bodySmall,
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Next lookup',
                              icon: const Icon(Icons.chevron_right),
                              onPressed: mem.canGoNext
                                  ? () => _show(mem.next())
                                  : null,
                            ),
                          ],
                        ),
                      ),
                      Divider(height: 1, color: Colors.grey.shade500),
                    ],
                  ),
                ),
              ),
            ),
            if (!done)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                ),
              )
            else if (refs.isEmpty)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: Text('No cross references.')),
                ),
              )
            else
              SliverList.separated(
                itemCount: refs.length,
                separatorBuilder: (_, _) => const SizedBox(height: 4),
                itemBuilder: (context, i) {
                  final t = refs[i];
                  final range = t.isRange ? '–${t.endVerse}' : '';
                  final label =
                      '${_bookName(t.bookId)} '
                      '${t.chapter}:${t.startVerse}$range'
                      '${src.abbr.isEmpty ? '' : ' (${src.abbr})'}';
                  final text = src.textOf(
                    t.bookId,
                    t.chapter,
                    t.startVerse,
                    t.endVerse,
                  );
                  return InkWell(
                    onTap: () => _openVerse(t.bookId, t.chapter, t.startVerse),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 8,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            label,
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: theme.colorScheme.primary,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            text.isEmpty ? 'Text not available.' : text,
                            style: theme.textTheme.bodyMedium,
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            SliverToBoxAdapter(
              child: SizedBox(
                height:
                    View.of(context).viewPadding.bottom /
                    View.of(context).devicePixelRatio,
              ),
            ),
          ],
        );
      },
    );
  }
}
