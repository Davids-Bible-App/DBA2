import 'dart:async';

import 'package:dba2/main/services/chapter_reader.dart';
import 'package:dba2/main/reader_gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3lib;

import '../models/bible_book.dart';
import '../models/chapter_model.dart';
import '../../ui/translations/services/translation_catalog.dart';
import '../../ui/translations/services/translation_store.dart';
import '../../ui/controlbox/verse_selection.dart';
import '../../ui/widgets/verse_goto.dart';

const bool kDebugDbSchema = false;

// ---------------------------------------------------------------------------
// CONTROLLER: the one source of truth for the database and the selection.
// ---------------------------------------------------------------------------

class BibleController extends ChangeNotifier {
  BibleController(this._prefs, this._store, this.highlights);
  final SharedPreferences _prefs;
  final TranslationStore _store;

  static const _kBook = 'readerBook';
  static const _kChapter = 'readerChapter';
  static const _kTranslation = 'readerTranslation';

  final List<BibleBook> books = [];
  ChapterData? chapter;
  bool isLoading = true;
  String? error;
  String selectedBookId = '';
  int selectedChapter = 1;

  /// Currently open translation id ('' = none yet).
  String translationId = '';

  /// True when no .dba is on the device: the reader shows the placeholder.
  bool needsTranslation = false;

  bool get hasTranslation => translationId.isNotEmpty;

  /// 3-4 letter abbreviation (ribbon + VerseRef.ed).
  String get edition =>
      hasTranslation ? translationFor(translationId).abbr : '---';

  final ReaderFontSize fontSize = ReaderFontSize(initialPx: 18.0);
  final ScrollController readerScroll = ScrollController();
  // final VerseScrollRegistry verseScroll = VerseScrollRegistry();
  final VerseGoto verseGoto = VerseGoto();
  int? _pendingVerse;

  bool _stickyHeader = true;
  bool get stickyHeader => _stickyHeader;

  void setStickyHeader(bool value) {
    if (_stickyHeader == value) return;
    _stickyHeader = value;
    notifyListeners();
  }

  final VerseSelection selection = VerseSelection();

  /// Created and disposed by Provider (see shared_state.dart).
  final HighlightStore highlights;

  sqlite3lib.Database? _db;

  BibleBook? get currentBook {
    for (final b in books) {
      if (b.id == selectedBookId) return b;
    }
    return books.isEmpty ? null : books.first;
  }

  // ---- Startup ------------------------------------------------------------

  Future<void> init() async {
    try {
      // Remember where the reader was (applied after the db opens).
      selectedBookId = _prefs.getString(_kBook) ?? '';
      selectedChapter = _prefs.getInt(_kChapter) ?? 1;

      final installed = await _store.installedIds();
      final saved = _prefs.getString(_kTranslation);

      final String? id = installed.contains(saved)
          ? saved
          : installed.contains(kDefaultTranslationId)
          ? kDefaultTranslationId
          : (installed.isEmpty ? null : installed.first);

      if (id == null) {
        needsTranslation = true;
        isLoading = false;
        notifyListeners();
        return;
      }
      await setTranslation(id);
    } catch (e) {
      error = 'Unable to load the Bible database: $e';
      isLoading = false;
      notifyListeners();
    }
  }

  // ---- Switching translation ---------------------------------------------

  /// Opens `<id>.dba`, keeps the current book/chapter when the new
  /// translation has it (falls back to the first book otherwise), and
  /// remembers the choice.
  Future<void> setTranslation(String id) async {
    if (id == translationId && _db != null) return;

    isLoading = true;
    error = null;
    notifyListeners();

    sqlite3lib.Database? opened;
    try {
      final file = await _store.fileFor(id);
      if (!file.existsSync()) {
        throw StateError('${file.path} is missing');
      }
      opened = sqlite3lib.sqlite3.open(
        file.path,
        mode: sqlite3lib.OpenMode.readOnly,
      );
      if (kDebugDbSchema) _dumpSchema(opened);

      final rows = opened.select(
        'SELECT id, englishName, name, title, numberOfChapters, "order" '
        'FROM Book ORDER BY "order"',
      );
      final newBooks = rows.map((r) => BibleBook.fromMap(r)).toList();
      if (newBooks.isEmpty) {
        throw StateError('No books found in this translation.');
      }

      // New db is good: swap.
      _db?.close();
      _db = opened;
      opened = null;

      books
        ..clear()
        ..addAll(newBooks);
      translationId = id;
      needsTranslation = false;

      final match = books.where((b) => b.id == selectedBookId);
      if (match.isNotEmpty) {
        selectedChapter = selectedChapter.clamp(
          1,
          match.first.numberOfChapters,
        );
      } else {
        selectedBookId = books.first.id;
        selectedChapter = 1;
      }

      unawaited(_prefs.setString(_kTranslation, id));
      _loadChapter();
    } catch (e) {
      opened?.close();
      // Keep the old translation usable if there was one.
      error = _db == null ? 'Unable to open translation "$id": $e' : null;
      isLoading = false;
      notifyListeners();
    }
  }

  void _dumpSchema(sqlite3lib.Database db) {
    final tables = db.select(
      "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name",
    );
    for (final t in tables) {
      final name = t['name'] as String;
      final cols = db
          .select('PRAGMA table_info("$name")')
          .map((c) => '${c['name']} ${c['type']}')
          .join(', ');
      debugPrint('DB TABLE $name: $cols');
    }
  }

  // ---- Navigation ---------------------------------------------------------

  void goTo(String bookId, int chapterNumber, {int? verse, bool log = true}) {
    if (_db == null) return;
    beforeGoTo?.call();
    selectedBookId = bookId;
    selectedChapter = chapterNumber;
    _pendingVerse = verse;
    _loadChapter(log: log);
  }

  /// Set in shared_state.dart: reports every place the reader lands on.
  void Function(String tr, String bk, int ch, int vs)? onVisit;

  /// Set in shared_state.dart: called right before a goto, so other UI
  /// (e.g. the markdown editor) can get out of the way.
  VoidCallback? beforeGoTo;

  bool previous() {
    final i = books.indexWhere((b) => b.id == selectedBookId);
    if (i == -1) return false;

    if (selectedChapter > 1) {
      selectedChapter--;
    } else {
      if (i == 0) return false;
      final prev = books[i - 1];
      selectedBookId = prev.id;
      selectedChapter = prev.numberOfChapters;
    }
    _loadChapter();
    return true;
  }

  bool next() {
    final i = books.indexWhere((b) => b.id == selectedBookId);
    if (i == -1) return false;

    if (selectedChapter < books[i].numberOfChapters) {
      selectedChapter++;
    } else {
      if (i == books.length - 1) return false;
      final nextBook = books[i + 1];
      selectedBookId = nextBook.id;
      selectedChapter = 1;
    }
    _loadChapter();
    return true;
  }

  void _loadChapter({bool log = false}) {
    selection.clear();
    verseGoto.reset();
    chapter = _readChapter();

    isLoading = false;
    notifyListeners();

    final v = _pendingVerse;
    _pendingVerse = null;
    if (log) {
      onVisit?.call(translationId, selectedBookId, selectedChapter, v ?? 1);
    }

    if (v != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => verseGoto.goToVerse(readerScroll, v),
      );
    }

    unawaited(_persistReaderPosition());
  }

  Future<void> _persistReaderPosition() async {
    try {
      await _prefs.setString(_kBook, selectedBookId);
      await _prefs.setInt(_kChapter, selectedChapter);
    } catch (e) {
      debugPrint('Unable to save reader position: $e');
    }
  }

  ChapterData _readChapter() =>
      ChapterReader.read(_db!, selectedBookId, selectedChapter);

  // ---- Selection helpers --------------------------------------------------

  /// "1. In the beginning..." for a range; plain text for a single verse.
  String passageText(String bookId, int chapter, int start, int end) {
    final db = _db;
    if (db == null) return '';
    final rows = db.select(
      'SELECT number, text FROM ChapterVerse '
      'WHERE bookId = ? AND chapterNumber = ? AND number BETWEEN ? AND ? '
      'ORDER BY number',
      [bookId, chapter, start, end],
    );
    if (rows.isEmpty) return '';
    if (rows.length == 1) return (rows.first['text'] ?? '').toString();
    return rows.map((r) => '${r['number']}. ${r['text']}').join(' ');
  }

  int verseCount(String bookId, int chapter) {
    final db = _db;
    if (db == null) return 0;
    final rows = db.select(
      'SELECT COUNT(*) AS n FROM ChapterVerse '
      'WHERE bookId = ? AND chapterNumber = ?',
      [bookId, chapter],
    );
    return (rows.first['n'] as int?) ?? 0;
  }

  /// Set by SplitController: reads verses from the other panes' databases.
  String Function(String tr, String bk, int ch, int vs)? externalVerseText;

  String verseText(VerseRef r) {
    if (r.tr != translationId && externalVerseText != null) {
      return externalVerseText!(r.tr, r.bk, r.ch, r.vs);
    }
    final rows = _db!.select(
      'SELECT text FROM ChapterVerse '
      'WHERE bookId = ? AND chapterNumber = ? AND number = ?',
      [r.bk, r.ch, r.vs],
    );
    return rows.isEmpty ? '' : (rows.first['text'] ?? '').toString();
  }

  String _groupLabel(List<VerseRef> g) {
    final name = books
        .firstWhere((b) => b.id == g.first.bk, orElse: () => books.first)
        .englishName;
    final range = g.length == 1
        ? '${g.first.vs}'
        : '${g.first.vs}-${g.last.vs}';
    return '$name ${g.first.ch}:$range';
  }

  String selectionLabel() =>
      groupVerses(selection.sorted).map(_groupLabel).join(', ');

  String selectionAsText({bool wrap = true}) {
    final groups = groupVerses(selection.sorted).map((g) {
      final single = g.length == 1;
      final body = g
          .map((r) => single ? verseText(r) : '${r.vs}. ${verseText(r)}')
          .join(wrap ? ' ' : '\n');
      return '${_groupLabel(g)}  (${g.first.ed})\n$body';
    });
    return groups.join('\n\n');
  }

  @override
  void dispose() {
    fontSize.dispose();
    readerScroll.dispose();
    verseGoto.dispose();
    selection.dispose();
    _db?.close();
    super.dispose();
  }
}
