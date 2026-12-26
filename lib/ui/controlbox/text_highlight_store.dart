import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:dba2/storage/profile/profile.dart';

import 'verse_selection.dart';

/// A colored range, in offsets inside the verse's own text.
typedef TextHl = ({int start, int end, Color color, String snippet});

/// "In this verse, the user selected [start, end)".
typedef TextPick = ({VerseRef ref, int start, int end, String snippet});

typedef _Key = ({String tr, String bk, int ch, int vs});

/// One word colour, for the Highlights tab.
typedef WordEntry = ({
  String tr,
  String bk,
  int ch,
  int vs,
  int start,
  int end,
  Color color,
  String snippet,
});

class TextHighlightStore extends ChangeNotifier {
  TextHighlightStore({required this.repo});
  final ProfileRepository repo;

  final Map<_Key, List<TextHl>> _byVerse = {};

  static final _dba = RegExp(r'\.dba$', caseSensitive: false);
  static String _appTr(String id) => id.replaceFirst(_dba, '');
  _Key _keyOf(VerseRef r) => (tr: _appTr(r.tr), bk: r.bk, ch: r.ch, vs: r.vs);

  List<TextHl> forVerse(VerseRef r) => _byVerse[_keyOf(r)] ?? const <TextHl>[];

  /// Every word colour (for the Highlights tab).
  List<WordEntry> entries() => [
    for (final e in _byVerse.entries)
      for (final h in e.value)
        (
          tr: e.key.tr,
          bk: e.key.bk,
          ch: e.key.ch,
          vs: e.key.vs,
          start: h.start,
          end: h.end,
          color: h.color,
          snippet: h.snippet,
        ),
  ];

  // ---- paragraphs register here -------------------------------------------

  /// Every on-screen verse paragraph registers a "what is selected in me?"
  /// function here, so a swatch tap can ask all of them.
  final Map<
    Object,
    ({
      VerseRef ref,
      List<(int, int, String)> Function() read,
      VoidCallback clear,
    })
  >
  _readers = {};

  void registerReader(
    Object owner,
    VerseRef ref,
    List<(int, int, String)> Function() read,
    VoidCallback clear,
  ) => _readers[owner] = (ref: ref, read: read, clear: clear);

  void unregisterReader(Object owner) => _readers.remove(owner);

  /// All text currently selected (by the user's finger/mouse) in the reader.
  List<TextPick> selectedText() {
    final out = <TextPick>[];
    for (final r in _readers.values) {
      for (final (s, e, t) in r.read()) {
        out.add((ref: r.ref, start: s, end: e, snippet: t));
      }
    }
    return out;
  }

  /// Drops the OS-level text selection (the blue drag selection).
  void clearTextSelection() {
    showSelectionTint();
    for (final r in _readers.values.toList()) {
      r.clear();
    }
  }

  /// Clears selected words only. Returns false if there were none.
  bool clearSelectedText() {
    if (selectedText().isEmpty) return false;
    clearTextSelection();
    return true;
  }

  static const _kLast = 'lastSwatch';

  /// The last swatch the user picked. Null = default selection colour.
  Color? lastColor;

  Future<void> _loadLast() async {
    final v = int.tryParse(await repo.getConfig(_kLast) ?? '');
    lastColor = v == null ? null : Color(v);
  }

  void setLastColor(Color? c) {
    if (lastColor == c) return;
    lastColor = c;
    notifyListeners();
    repo
        .setConfig(_kLast, c == null ? '' : '${c.toARGB32()}')
        .catchError((e) => debugPrint('lastSwatch save failed: $e'));
  }

  /// True after a swatch tap: the selection tint is hidden so the real
  /// colour shows. Cleared on the next selection change.
  bool selectionHidden = false;

  void hideSelectionTint() {
    if (selectionHidden) return;
    selectionHidden = true;
    notifyListeners();
  }

  void showSelectionTint() {
    if (!selectionHidden) return;
    selectionHidden = false;
    notifyListeners();
  }

  // ---- load / change -----------------------------------------------------

  Future<void> load() async {
    await _loadLast();
    try {
      final rows = await repo.getTextHighlights();
      _byVerse.clear();
      for (final row in rows) {
        final k = (
          tr: _appTr((row['translation_id'] as String?) ?? ''),
          bk: (row['book_id'] as String?) ?? '',
          ch: (row['chapter'] as int?) ?? 0,
          vs: (row['verse_id'] as int?) ?? 0,
        );
        (_byVerse[k] ??= <TextHl>[]).add((
          start: row['start_offset'] as int,
          end: row['end_offset'] as int,
          color: Color(row['color'] as int),
          snippet: (row['snippet'] as String?) ?? '',
        ));
      }
      notifyListeners();
    } catch (e) {
      debugPrint('TextHighlightStore.load failed: $e');
    }
  }

  /// color == null erases the color from the picked text only.
  void applyColor(List<TextPick> picks, Color? color) {
    final touched = <_Key>{};
    for (final p in picks) {
      final k = _keyOf(p.ref);
      final next = _cut(
        _byVerse[k] ?? const <TextHl>[],
        p.start,
        p.end,
        color,
        p.snippet,
      );
      if (next.isEmpty) {
        _byVerse.remove(k);
      } else {
        _byVerse[k] = next;
      }
      touched.add(k);
    }
    notifyListeners();
    for (final k in touched) {
      _save(k);
    }
  }

  /// The new range wins: old ranges are trimmed or split around it.
  List<TextHl> _cut(List<TextHl> old, int s, int e, Color? c, String snippet) {
    final out = <TextHl>[];
    for (final h in old) {
      if (h.end <= s || h.start >= e) {
        out.add(h);
        continue;
      }
      // The snippet is exactly the text of [start, end), so it can be cut
      // with the same offsets. Old rows without a snippet stay empty.
      final ok = h.snippet.length == h.end - h.start;
      if (h.start < s) {
        out.add((
          start: h.start,
          end: s,
          color: h.color,
          snippet: ok ? h.snippet.substring(0, s - h.start) : '',
        ));
      }
      if (h.end > e) {
        out.add((
          start: e,
          end: h.end,
          color: h.color,
          snippet: ok ? h.snippet.substring(e - h.start) : '',
        ));
      }
    }
    if (c != null) out.add((start: s, end: e, color: c, snippet: snippet));
    out.sort((a, b) => a.start.compareTo(b.start));
    return out;
  }

  /// Removes every text highlight in these verses.
  void clearVerses(Iterable<VerseRef> refs) {
    final touched = <_Key>{};
    for (final r in refs) {
      final k = _keyOf(r);
      if (_byVerse.remove(k) != null) touched.add(k);
    }
    if (touched.isEmpty) return;
    notifyListeners();
    for (final k in touched) {
      _save(k); // no ranges left, so this deletes the rows
    }
  }

  /// Puts a verse's text highlights back (used by Undo).
  void restoreVerse(VerseRef r, List<TextHl> items) {
    final k = _keyOf(r);
    if (items.isEmpty) {
      _byVerse.remove(k);
    } else {
      _byVerse[k] = List.of(items);
    }
    notifyListeners();
    _save(k);
  }

  Future<void> _save(_Key k) async {
    try {
      await repo.replaceTextHighlights(
        translationId: k.tr,
        bookId: k.bk,
        chapter: k.ch,
        verseId: k.vs,
        items: [
          for (final h in _byVerse[k] ?? const <TextHl>[])
            (
              start: h.start,
              end: h.end,
              color: h.color.toARGB32(),
              snippet: h.snippet,
            ),
        ],
      );
    } catch (e) {
      debugPrint('TextHighlightStore save failed: $e');
    }
  }
}
