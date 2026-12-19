import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;

import 'dart:typed_data' show BytesBuilder;

class DocEntry {
  const DocEntry(
    this.group,
    this.path, {
    this.modified,
    this.size = 0,
    this.opened,
    this.added,
  });
  final String group, path;
  final DateTime? modified; // last edited (file date)
  final DateTime? opened; // last opened
  final DateTime? added; // created / downloaded / imported
  final int size; // bytes
  String get name => p.basenameWithoutExtension(path);
}

class DocsController extends ChangeNotifier {
  DocsController(this._prefs);
  final SharedPreferences _prefs;

  static const _assetPrefix = 'assets/docs/'; // first folder = group name
  static const _maxRecent = 5;
  static const _presetGroups = {'info'};

  late final Directory _root;
  Map<String, List<DocEntry>> groups = {};
  List<DocEntry> recents = [];
  List<String> _recentPaths = [];
  Map<String, int> _opened = {}; // path -> last opened (ms since epoch)
  Map<String, int> _added = {}; // path -> when it was added (ms since epoch)
  Map<String, List<String>> _installedFiles = {}; // url -> "Group/file.md"

  bool isInstalled(String url) {
    final files = _installedFiles[url];
    if (files == null || files.isEmpty) return false;
    return files.every(
      (rel) => File(p.joinAll([_root.path, ...rel.split('/')])).existsSync(),
    );
  }

  String _rel(String path) =>
      p.split(p.relative(path, from: _root.path)).join('/');
  List<String> _groupOrder = [];
  Map<String, List<String>> _fileOrder = {}; // group -> file names ("a.md")

  void _loadOrder() {
    try {
      final j = jsonDecode(_prefs.getString('docs.order') ?? '{}') as Map;
      _groupOrder = [
        for (final g in (j['groups'] as List? ?? const [])) g as String,
      ];
      _fileOrder = {
        for (final e in (j['files'] as Map? ?? const {}).entries)
          e.key as String: [for (final f in e.value as List) f as String],
      };
    } catch (_) {}
  }

  void _saveOrder() => _prefs.setString(
    'docs.order',
    jsonEncode({'groups': _groupOrder, 'files': _fileOrder}),
  );

  /// Saved order first; anything new goes after, alphabetically.
  static List<T> _sorted<T>(
    List<T> items,
    String Function(T) key,
    List<String> order,
  ) {
    final pos = {for (final (i, k) in order.indexed) k: i};
    return [...items]..sort((a, b) {
      final pa = pos[key(a)], pb = pos[key(b)];
      if (pa != null && pb != null) return pa.compareTo(pb);
      if (pa != null) return -1;
      if (pb != null) return 1;
      return key(a).toLowerCase().compareTo(key(b).toLowerCase());
    });
  }

  String groupPath(String group) => p.join(_root.path, group);

  Future<void> init() async {
    _root = Directory(
      p.join((await getApplicationSupportDirectory()).path, 'documents'),
    );
    await _root.create(recursive: true);
    if (!(_prefs.getBool('docs.seeded') ?? false)) {
      await _copyPresets();
      await _prefs.setBool('docs.seeded', true);
    }
    _loadPrefs();
    await refresh();
  }

  /// Re-reads recents, dates and order (used after a restore).
  Future<void> reloadFromPrefs() async {
    _loadPrefs();
    await refresh();
  }

  void _loadPrefs() {
    _recentPaths = _prefs.getStringList('docs.recent') ?? [];
    try {
      _opened = {
        for (final e in (jsonDecode(
          _prefs.getString('docs.opened') ?? '{}',
        ) as Map).entries)
          e.key as String: e.value as int,
      };
    } catch (_) {}
    try {
      _added = {
        for (final e in (jsonDecode(
          _prefs.getString('docs.added') ?? '{}',
        ) as Map).entries)
          e.key as String: e.value as int,
      };
    } catch (_) {}
    _loadOrder();
    try {
      _installedFiles = {
        for (final e in (jsonDecode(
          _prefs.getString('docs.installedFiles') ?? '{}',
        ) as Map).entries)
          e.key as String: [for (final f in e.value as List) f as String],
      };
    } catch (_) {}
  }

  // ------------------------------------------------------------ presets ---
  /// relative path ("info/cosmology.md") -> asset key
  Future<Map<String, String>> _presetAssets() async {
    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    final out = <String, String>{};
    for (final key in manifest.listAssets()) {
      if (!key.startsWith(_assetPrefix) || !key.toLowerCase().endsWith('.md')) {
        continue;
      }
      final rel = key.substring(_assetPrefix.length).split('/');
      if (rel.length != 2 || !_presetGroups.contains(rel[0])) continue;
      out[rel.join('/')] = key;
    }
    return out;
  }

  Future<void> _copyPresets() async {
    final assets = await _presetAssets();
    for (final e in assets.entries) {
      final file = File(p.joinAll([_root.path, ...e.key.split('/')]));
      await file.parent.create(recursive: true);
      await file.writeAsString(
        await rootBundle.loadString(e.value),
        flush: true,
      );
    }
  }

  /// Settings "Reset preset documents". User-made docs are preserved.
  Future<void> resetPresets() async {
    await _copyPresets();
    await refresh();
  }

  // ------------------------------------------------------------ listing ---
  Future<void> refresh() async {
    final dirs = <Directory>[
      await for (final e in _root.list())
        if (e is Directory) e,
    ];
    final result = <String, List<DocEntry>>{};
    for (final d in _sorted(dirs, (d) => p.basename(d.path), _groupOrder)) {
      final group = p.basename(d.path);
      final entries = <DocEntry>[];
      await for (final f in d.list()) {
        if (f is! File || !f.path.toLowerCase().endsWith('.md')) continue;
        try {
          final st = await f.stat();
          entries.add(
            DocEntry(
              group,
              f.path,
              modified: st.modified,
              size: st.size,
              opened: _openedAt(f.path),
              added: _addedAt(f.path),
            ),
          );
        } catch (_) {
          entries.add(
            DocEntry(
              group,
              f.path,
              opened: _openedAt(f.path),
              added: _addedAt(f.path),
            ),
          );
        }
      }
      result[group] = _sorted(
        entries,
        (e) => p.basename(e.path),
        _fileOrder[group] ?? const [],
      );
    }
    groups = result;

    final byPath = {
      for (final g in groups.values)
        for (final f in g) f.path: f,
    };
    // Forget times of files that no longer exist.
    final before = _opened.length;
    _opened.removeWhere((k, _) => !byPath.containsKey(k));
    if (_opened.length != before) _saveOpened();
    final beforeAdded = _added.length;
    _added.removeWhere((k, _) => !byPath.containsKey(k));
    if (_added.length != beforeAdded) _saveAdded();

    recents = [
      for (final r in _recentPaths)
        if (byPath[r] != null) byPath[r]!,
    ];
    notifyListeners();
  }

  // ------------------------------------------------------------ recents ---
  void touch(String path, {bool markOpened = true}) {
    _recentPaths
      ..remove(path)
      ..insert(0, path);
    if (_recentPaths.length > _maxRecent) {
      _recentPaths.removeRange(_maxRecent, _recentPaths.length);
    }
    _prefs.setStringList('docs.recent', _recentPaths);
    if (markOpened) {
      _opened[path] = DateTime.now().millisecondsSinceEpoch;
      _saveOpened();
    }
    refresh();
  }

  /// Removes one entry from Recent. The file itself is never touched.
  void removeRecent(String path) {
    _recentPaths.remove(path);
    _prefs.setStringList('docs.recent', _recentPaths);
    recents = [
      for (final r in recents)
        if (r.path != path) r,
    ];
    notifyListeners();
  }

  /// Empties the Recent list. No files are touched.
  void clearRecents() {
    _recentPaths = [];
    _prefs.setStringList('docs.recent', _recentPaths);
    recents = [];
    notifyListeners();
  }

  void _remap(String from, String to) {
    _recentPaths = [
      for (final r in _recentPaths)
        if (r == from)
          to
        else if (p.isWithin(from, r))
          r.replaceFirst(from, to)
        else
          r,
    ];
    _opened = {
      for (final e in _opened.entries)
        (e.key == from
                ? to
                : p.isWithin(from, e.key)
                ? e.key.replaceFirst(from, to)
                : e.key):
            e.value,
    };
    _saveOpened();
    _added = {
      for (final e in _added.entries)
        (e.key == from
                ? to
                : p.isWithin(from, e.key)
                ? e.key.replaceFirst(from, to)
                : e.key):
            e.value,
    };
    _saveAdded();
    _prefs.setStringList('docs.recent', _recentPaths);
  }

  void _saveOpened() => _prefs.setString('docs.opened', jsonEncode(_opened));

  DateTime? _openedAt(String path) {
    final ms = _opened[path];
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  void _saveAdded() => _prefs.setString('docs.added', jsonEncode(_added));

  DateTime? _addedAt(String path) {
    final ms = _added[path];
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  // ----------------------------------------------------------- mutations ---
  static String _clean(String s) =>
      s.replaceAll(RegExp(r'[\\/:*?"<>|]'), '').trim();

  Future<String> createGroup(String name) async {
    final g = _clean(name).isEmpty ? 'My Docs' : _clean(name);
    await Directory(groupPath(g)).create(recursive: true);
    await refresh();
    return g;
  }

  static final _imgRef = RegExp(r'!\[[^\]]*\]\((?:\./)?images/([^)\s]+)');

  static String _dec(String s) {
    try {
      return Uri.decodeComponent(s);
    } catch (_) {
      return s;
    }
  }

  static Set<String> _imageNames(String text) => {
    for (final m in _imgRef.allMatches(text)) _dec(m.group(1)!),
  };

  static String _read(List<int> bytes) =>
      utf8.decode(bytes, allowMalformed: true);

  /// Copies the images a doc uses into another group's images/ folder.
  Future<void> _copyImages(String mdPath, String toGroupDir) async {
    final names = _imageNames(_read(await File(mdPath).readAsBytes()));
    if (names.isEmpty) return;
    final src = p.join(p.dirname(mdPath), 'images');
    final dst = Directory(p.join(toGroupDir, 'images'));
    await dst.create(recursive: true);
    for (final n in names) {
      final from = File(p.join(src, n));
      final to = File(p.join(dst.path, n));
      if (await from.exists() && !await to.exists()) await from.copy(to.path);
    }
  }

  /// Files in a group's images/ folder that no doc in that group uses.
  Future<List<File>> _unusedImageFiles(String group) async {
    final dir = Directory(p.join(groupPath(group), 'images'));
    if (!await dir.exists()) return [];
    final used = <String>{};
    await for (final f in Directory(groupPath(group)).list()) {
      if (f is File && f.path.toLowerCase().endsWith('.md')) {
        used.addAll(_imageNames(_read(await f.readAsBytes())));
      }
    }
    return [
      await for (final f in dir.list())
        if (f is File && !used.contains(p.basename(f.path))) f,
    ];
  }

  /// How many images "Remove unused images" would delete. Deletes nothing.
  Future<int> countUnusedImages(String group) async =>
      (await _unusedImageFiles(group)).length;

  /// Deletes the unused images. Returns how many were removed.
  Future<int> cleanImages(String group) async {
    final files = await _unusedImageFiles(group);
    for (final f in files) {
      await f.delete();
    }
    return files.length;
  }

  String _unique(String dir, String base) {
    var path = p.join(dir, '$base.md');
    for (var i = 2; File(path).existsSync(); i++) {
      path = p.join(dir, '$base $i.md');
    }
    return path;
  }

  Future<String> createDoc(String group, String name) async {
    var base = _clean(name);
    if (base.toLowerCase().endsWith('.md')) {
      base = base.substring(0, base.length - 3);
    }
    final path = _unique(groupPath(group), base);
    await File(path).writeAsString('# $base\n\n', flush: true);
    _added[path] = DateTime.now().millisecondsSinceEpoch;
    _saveAdded();
    await refresh();
    return path;
  }

  Future<String> renameDoc(DocEntry e, String newName) async {
    var base = _clean(newName);
    if (base.toLowerCase().endsWith('.md')) {
      base = base.substring(0, base.length - 3);
    }
    if (base.isEmpty || base == e.name) return e.path;
    final dest = _unique(p.dirname(e.path), base);
    await File(e.path).rename(dest);
    final order = _fileOrder[e.group];
    final i = order?.indexOf(p.basename(e.path)) ?? -1;
    if (i >= 0) {
      order![i] = p.basename(dest);
      _saveOrder();
    }
    _remap(e.path, dest);
    await refresh();
    return dest;
  }

  Future<void> deleteDoc(DocEntry e) async {
    await File(e.path).delete();
    await cleanImages(e.group);
    await refresh();
  }

  Future<void> renameGroup(String old, String newName) async {
    final g = _clean(newName);
    if (g.isEmpty || g == old) return;
    await Directory(groupPath(old)).rename(groupPath(g));
    final gi = _groupOrder.indexOf(old);
    if (gi >= 0) _groupOrder[gi] = g;
    final fo = _fileOrder.remove(old);
    if (fo != null) _fileOrder[g] = fo;
    _saveOrder();
    _remap(groupPath(old), groupPath(g));
    await refresh();
  }

  Future<void> deleteGroup(String group) async {
    await Directory(groupPath(group)).delete(recursive: true);
    await refresh();
  }

  /// Moves a doc to another group (on disk). Returns the new path.
  Future<String> moveDoc(DocEntry e, String toGroup) async {
    if (toGroup == e.group) return e.path;
    await _copyImages(e.path, groupPath(toGroup));
    final dest = _unique(
      groupPath(toGroup),
      p.basenameWithoutExtension(e.path),
    );
    await File(e.path).rename(dest);
    await cleanImages(e.group);
    _remap(e.path, dest); // keeps Recent pointing at the right file

    _fileOrder[e.group]?.remove(p.basename(e.path));
    // Pin the target's current order first, so the moved file lands at the end.
    final target = _fileOrder[toGroup] ??= [
      for (final x in groups[toGroup] ?? const <DocEntry>[]) p.basename(x.path),
    ];
    target.add(p.basename(dest));
    _saveOrder();
    await refresh();
    return dest;
  }

  void reorderGroups(int oldI, int newI) {
    // simpler and clearer:
    final list = groups.keys.toList();
    list.insert(newI, list.removeAt(oldI));
    groups = {for (final n in list) n: groups[n]!};
    _groupOrder = list;
    _saveOrder();
    notifyListeners();
  }

  void reorderDocs(String group, int oldI, int newI) {
    final list = [...?groups[group]];
    list.insert(newI, list.removeAt(oldI));
    groups[group] = list;
    _fileOrder[group] = [for (final e in list) p.basename(e.path)];
    _saveOrder();
    notifyListeners();
  }

  // ------------------------------------------------------- backup / restore ---
  static String _stamp() => DateTime.now()
      .toIso8601String()
      .substring(0, 19)
      .replaceAll(RegExp(r'[:T]'), '-');

  /// Zips every user-made doc (presets excluded) and asks where to save it.
  /// Returns where it was saved, null if cancelled, or throws StateError
  /// when there is nothing to export.
  Future<String?> exportBackup() async {
    final presets = (await _presetAssets()).keys.toSet();
    final archive = Archive();
    final used = <String>{}; // "group/images/name"
    await for (final e in _root.list(recursive: true)) {
      if (e is! File || !e.path.toLowerCase().endsWith('.md')) continue;
      final rel = p.split(p.relative(e.path, from: _root.path)).join('/');
      if (presets.contains(rel)) continue;
      final bytes = await e.readAsBytes();
      archive.addFile(ArchiveFile.bytes(rel, bytes));
      final group = rel.split('/').first;
      for (final n in _imageNames(_read(bytes))) {
        used.add('$group/images/$n');
      }
    }
    for (final rel in used) {
      final f = File(p.joinAll([_root.path, ...rel.split('/')]));
      if (await f.exists()) {
        archive.addFile(ArchiveFile.bytes(rel, await f.readAsBytes()));
      }
    }
    if (archive.isEmpty) throw StateError('No user documents to export');

    final bytes = ZipEncoder().encodeBytes(archive);
    final uri = await FilePicker.saveFile(
      dialogTitle: 'Export my documents',
      fileName: 'my_documents_${_stamp()}.zip',
      bytes: Uint8List.fromList(bytes),
    );
    if (uri == null) return null;
    if (uri.scheme == 'file') {
      // Some desktop versions only return the path: make sure it is written.
      final f = File(uri.toFilePath());
      if (!await f.exists() || await f.length() != bytes.length) {
        await f.writeAsBytes(bytes);
      }
      return f.path;
    }
    return uri.toString(); // Android returns a content:// uri
  }

  /// Picks a zip and adds its docs. Never overwrites. Returns how many were
  /// added, or null if cancelled.
  Future<int?> importBackup() async {
    final picked = await FilePicker.pickFile(
      type: Platform.isAndroid ? FileType.any : FileType.custom,
      allowedExtensions: Platform.isAndroid ? null : const ['zip'],
    );
    if (picked == null) return null;
    final archive = ZipDecoder().decodeBytes(await picked.readAsBytes());
    final r = await _installArchive(archive);
    return r.added;
  }

  /// Downloads a zip and installs it. Documents that already exist are
  /// skipped, so downloading twice never creates duplicates.
  static String _rawUrl(String url) => url.replaceFirstMapped(
    RegExp(r'^https://github\.com/([^/]+)/([^/]+)/blob/'),
    (m) => 'https://github.com/${m[1]}/${m[2]}/raw/',
  );

  Future<({int added, int skipped, List<String> paths})> installFromUrl(
    String url, {
    void Function(double? fraction)? onProgress,
  }) async {
    final client = http.Client();
    try {
      final resp = await client
          .send(http.Request('GET', Uri.parse(_rawUrl(url))))
          .timeout(const Duration(seconds: 30));
      if (resp.statusCode != 200) {
        throw HttpException('Server returned ${resp.statusCode}');
      }
      final total = resp.contentLength ?? 0;
      final buf = BytesBuilder(copy: false);
      await for (final chunk in resp.stream) {
        buf.add(chunk);
        if (total > 0) onProgress?.call(buf.length / total);
      }
      final bytes = buf.takeBytes();

      // Every zip starts with "PK".
      if (bytes.length < 4 || bytes[0] != 0x50 || bytes[1] != 0x4B) {
        throw const FormatException(
          'That link did not return a zip file. Use a raw/download link '
          '(raw.githubusercontent.com), not a github.com .../blob/... page.',
        );
      }

      final archive = ZipDecoder().decodeBytes(bytes);
      final result = await _installArchive(archive, skipExisting: true);

      if (result.added + result.skipped == 0) {
        final names = archive
            .where((f) => f.isFile)
            .map((f) => f.name)
            .take(5)
            .join(', ');
        throw FormatException(
          'No documents found. The zip must contain "GroupFolder/file.md" '
          '(exactly one folder deep, .md files). '
          'Found: ${names.isEmpty ? 'nothing' : names}',
        );
      }

      _installedFiles[url] = result.paths;
      await _prefs.setString(
        'docs.installedFiles',
        jsonEncode(_installedFiles),
      );
      notifyListeners();
      return result;
    } finally {
      client.close();
    }
  }

  /// Shared by Import and Download. Never overwrites images.
  Future<({int added, int skipped, List<String> paths})> _installArchive(
    Archive archive, {
    bool skipExisting = false,
  }) async {
    var added = 0, skipped = 0;
    final paths = <String>[];
    for (final f in archive) {
      if (!f.isFile) continue;
      final parts = f.name
          .replaceAll('\\', '/')
          .split('/')
          .where((s) => s.isNotEmpty)
          .toList();
      final group = parts.isEmpty ? '' : _clean(parts[0]);
      if (group.isEmpty || group.startsWith('.')) continue;

      // images/<name>: restore beside the docs (never overwrite)
      if (parts.length == 3 && parts[1] == 'images') {
        final name = _clean(parts[2]);
        final data = f.readBytes();
        if (name.isEmpty || data == null) continue;
        final dir = Directory(p.join(groupPath(group), 'images'));
        await dir.create(recursive: true);
        final dest = File(p.join(dir.path, name));
        if (!await dest.exists()) await dest.writeAsBytes(data);
        continue;
      }

      if (parts.length != 2 || !parts[1].toLowerCase().endsWith('.md')) {
        continue;
      }
      final base = _clean(parts[1].substring(0, parts[1].length - 3));
      if (base.isEmpty) continue;

      final data = f.readBytes();
      if (data == null) continue;

      final dir = Directory(groupPath(group));
      await dir.create(recursive: true);
      final existing = p.join(dir.path, '$base.md');
      if (skipExisting && File(existing).existsSync()) {
        skipped++;
        paths.add(_rel(existing));
        continue;
      }
      final dest = _unique(dir.path, base);
      await File(dest).writeAsBytes(data);
      paths.add(_rel(dest));
      _added[dest] = DateTime.now().millisecondsSinceEpoch;
      added++;
    }
    _saveAdded();
    await refresh();
    return (added: added, skipped: skipped, paths: paths);
  }
}
