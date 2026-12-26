import 'package:dba2/storage/profile/profile_settings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:dba2/storage/profile/profile.dart';

/// The Flutter replacement for your data-ed / data-tr / data-bk / data-ch /
/// data-vs attributes. Records compare by value, so two VerseRefs with the
/// same fields are equal and can be used in Sets and as Map keys.
typedef VerseRef = ({String ed, String tr, String bk, int ch, int vs});

/// Which verses are selected. "Popup open" == isActive (your expandedCtl > 0).
class VerseSelection extends ChangeNotifier {
  final Set<VerseRef> _items = {};

  bool get isActive => _items.isNotEmpty;
  int get count => _items.length;
  bool contains(VerseRef r) => _items.contains(r);

  /// Selected verses in reading order (selection never spans chapters,
  /// it is cleared whenever a chapter loads).
  List<VerseRef> get sorted =>
      (_items.toList()..sort((a, b) => a.vs.compareTo(b.vs)));

  void toggle(VerseRef r) {
    final removed = _items.remove(r);
    if (!removed) _items.add(r);
    if (removed && _items.isEmpty) onCleared?.call(); // last verse deselected
    notifyListeners();
  }

  /// Set once at startup: called whenever the selection is cleared, so the
  /// OS text selection can be dropped too.
  VoidCallback? onCleared;

  void clear() {
    if (_items.isEmpty) return;
    _items.clear();
    onCleared?.call();
    notifyListeners();
  }
}

// Highlights are matched on translation/book/chapter/verse only (not `ed`),
// so rows loaded from the DB match the verses the reader asks about.
typedef _Key = ({String tr, String bk, int ch, int vs});
typedef HlEntry = ({String tr, String bk, int ch, int vs, Color color});

/// Highlight colors per verse, saved to profile.db.
class HighlightStore extends ChangeNotifier {
  HighlightStore({
    required this.repo,
    required this.palette,
    required this.settings,
  });

  final ProfileSettings settings;

  static const _kCommon = 'commonHighlights';
  bool get common => settings.getBool(_kCommon) ?? false;

  void setCommon(bool value) {
    if (common == value) return;
    settings.setBool(_kCommon, value);
    notifyListeners(); // verses repaint straight away
  }

  final Map<({String bk, int ch, int vs}), Color> _common = {};

  final ProfileRepository repo;

  /// Index 0 = Tauri's var(--hlClr1), index 1 = var(--hlClr2), ...
  final List<Color> palette;

  final Map<_Key, Color> _colors = {};

  static final _dba = RegExp(r'\.dba$', caseSensitive: false);
  static String _appTr(String id) => id.replaceFirst(_dba, '');
  static String _dbTr(String id) => _dba.hasMatch(id) ? id : '$id.dba';

  _Key _keyOf(VerseRef r) => (tr: _appTr(r.tr), bk: r.bk, ch: r.ch, vs: r.vs);

  Color? colorFor(VerseRef r) =>
      common ? _common[(bk: r.bk, ch: r.ch, vs: r.vs)] : _colors[_keyOf(r)];

  /// Every whole-verse colour currently in effect. tr is '' in shared mode.
  List<HlEntry> entries() => common
      ? [
          for (final e in _common.entries)
            (tr: '', bk: e.key.bk, ch: e.key.ch, vs: e.key.vs, color: e.value),
        ]
      : [
          for (final e in _colors.entries)
            (
              tr: e.key.tr,
              bk: e.key.bk,
              ch: e.key.ch,
              vs: e.key.vs,
              color: e.value,
            ),
        ];

  /// Reads every saved highlight from profile.db.
  Future<void> load() async {
    try {
      final rows = await repo.getHighlights();
      _colors.clear();
      for (final row in rows) {
        final color = _decode(row['color'] as String?);
        if (color == null) continue;
        _colors[(
              tr: _appTr((row['translation_id'] as String?) ?? ''),
              bk: (row['book_id'] as String?) ?? '',
              ch: (row['chapter'] as int?) ?? 0,
              vs: (row['verse_id'] as int?) ?? 0,
            )] =
            color;
      }
      final commonRows = await repo.getCommonHighlights();
      _common.clear();
      for (final row in commonRows) {
        final color = _decode(row['color'] as String?);
        if (color == null) continue;
        _common[(
              bk: (row['book_id'] as String?) ?? '',
              ch: (row['chapter'] as int?) ?? 0,
              vs: (row['verse_id'] as int?) ?? 0,
            )] =
            color;
      }
      notifyListeners();
    } catch (e) {
      debugPrint('HighlightStore.load failed: $e');
    }
  }

  /// color == null clears the highlight (the red "none" swatch).
  void setColor(Iterable<VerseRef> refs, Color? color) {
    final list = refs.toList();
    final useCommon = common;
    for (final r in list) {
      if (useCommon) {
        final k = (bk: r.bk, ch: r.ch, vs: r.vs);
        color == null ? _common.remove(k) : _common[k] = color;
      } else {
        final k = _keyOf(r);
        color == null ? _colors.remove(k) : _colors[k] = color;
      }
    }
    notifyListeners();
    _save(list, color, useCommon);
  }

  Future<void> _save(List<VerseRef> refs, Color? color, bool useCommon) async {
    final code = color == null ? 'transparent' : _encode(color);
    try {
      if (useCommon) {
        final groups = <(String, int), List<int>>{};
        for (final r in refs) {
          groups.putIfAbsent((r.bk, r.ch), () => []).add(r.vs);
        }
        for (final g in groups.entries) {
          await repo.toggleCommonHighlights(
            bookId: g.key.$1,
            chapter: g.key.$2,
            verses: g.value,
            color: code,
          );
        }
        return;
      }
      final groups = <(String, String, int), List<int>>{};
      for (final r in refs) {
        groups.putIfAbsent((_dbTr(r.tr), r.bk, r.ch), () => []).add(r.vs);
      }
      for (final g in groups.entries) {
        await repo.toggleHighlights(
          translationId: g.key.$1,
          bookId: g.key.$2,
          chapter: g.key.$3,
          verses: g.value,
          color: code,
        );
      }
    } catch (e) {
      debugPrint('HighlightStore save failed: $e');
    }
  }

  /// Copies this translation's whole-verse colors into the shared set.
  /// Shared colors on the same verses are overwritten; others are kept.
  Future<int> copyToCommon(String translationId) async {
    final tr = _appTr(translationId);
    final mine = _colors.entries.where((e) => e.key.tr == tr).toList();
    if (mine.isEmpty) return 0;

    final groups = <(String, int, String), List<int>>{};
    for (final e in mine) {
      _common[(bk: e.key.bk, ch: e.key.ch, vs: e.key.vs)] = e.value;
      groups
          .putIfAbsent((e.key.bk, e.key.ch, _encode(e.value)), () => [])
          .add(e.key.vs);
    }
    notifyListeners();

    try {
      for (final g in groups.entries) {
        await repo.toggleCommonHighlights(
          bookId: g.key.$1,
          chapter: g.key.$2,
          verses: g.value,
          color: g.key.$3,
        );
      }
    } catch (e) {
      debugPrint('HighlightStore copyToCommon failed: $e');
    }
    return mine.length;
  }

  // App color -> text stored in the DB. Palette colors are written the way
  // your Tauri app wrote them, so v1 can still read them after an export.
  String _encode(Color c) {
    final i = palette.indexOf(c);
    if (i >= 0) return 'var(--hlClr${i + 1})';
    final rgb = c.toARGB32() & 0xFFFFFF;
    return '#${rgb.toRadixString(16).padLeft(6, '0')}';
  }

  // Text from the DB -> app color. Returns null if it can't be understood.
  Color? _decode(String? s) {
    if (s == null) return null;
    final m = RegExp(r'hlClr(\d+)').firstMatch(s);
    if (m != null) {
      final i = int.parse(m.group(1)!) - 1;
      return (i >= 0 && i < palette.length) ? palette[i] : null;
    }
    final hex = RegExp(r'^#([0-9a-fA-F]{6})$').firstMatch(s.trim());
    if (hex != null) {
      return (Color(
        0xFF000000 |
            int.parse(
              hex.group(1)!,
              radix: 16,
            ),
      ));
    }
    return null;
  }
}

/// Splits a sorted list into runs of consecutive verses: 1,2,3,5 -> [1-3],[5]
List<List<VerseRef>> groupVerses(List<VerseRef> sorted) {
  final groups = <List<VerseRef>>[];
  for (final r in sorted) {
    final prev = groups.isEmpty ? null : groups.last.last;
    final sameRef =
        prev != null && prev.tr == r.tr && prev.bk == r.bk && prev.ch == r.ch;
    if (sameRef && prev.vs + 1 == r.vs) {
      groups.last.add(r);
    } else {
      groups.add([r]);
    }
  }
  return groups;
}
