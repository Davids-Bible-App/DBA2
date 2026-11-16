import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class DocEntry {
  const DocEntry(this.group, this.path, {this.modified, this.size = 0});
  final String group, path;
  final DateTime? modified;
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
    _recentPaths = _prefs.getStringList('docs.recent') ?? [];
    _loadOrder();
    await refresh();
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
            DocEntry(group, f.path, modified: st.modified, size: st.size),
          );
        } catch (_) {
          entries.add(DocEntry(group, f.path)); // vanished mid-scan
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
    recents = [
      for (final r in _recentPaths)
        if (byPath[r] != null) byPath[r]!,
    ];
    notifyListeners();
  }

  // ------------------------------------------------------------ recents ---
  void touch(String path) {
    _recentPaths
      ..remove(path)
      ..insert(0, path);
    if (_recentPaths.length > _maxRecent) {
      _recentPaths.removeRange(_maxRecent, _recentPaths.length);
    }
    _prefs.setStringList('docs.recent', _recentPaths);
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
    _prefs.setStringList('docs.recent', _recentPaths);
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
    if (base.isEmpty) base = 'Untitled';
    final path = _unique(groupPath(group), base);
    await File(path).writeAsString('# $base\n\n', flush: true);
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
    final dest = _unique(
      groupPath(toGroup),
      p.basenameWithoutExtension(e.path),
    );
    await File(e.path).rename(dest);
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
    await for (final e in _root.list(recursive: true)) {
      if (e is! File || !e.path.toLowerCase().endsWith('.md')) continue;
      final rel = p.split(p.relative(e.path, from: _root.path)).join('/');
      if (presets.contains(rel)) continue;
      archive.addFile(ArchiveFile.bytes(rel, await e.readAsBytes()));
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

    var added = 0;
    for (final f in archive) {
      if (!f.isFile) continue;
      final parts = f.name
          .replaceAll('\\', '/')
          .split('/')
          .where((s) => s.isNotEmpty)
          .toList();
      if (parts.length != 2 || !parts[1].toLowerCase().endsWith('.md')) {
        continue;
      }
      final group = _clean(parts[0]);
      final base = _clean(parts[1].substring(0, parts[1].length - 3));
      if (group.isEmpty || base.isEmpty || group.startsWith('.')) continue;

      final data = f.readBytes();
      if (data == null) continue;

      final dir = Directory(groupPath(group));
      await dir.create(recursive: true);
      await File(_unique(dir.path, base)).writeAsBytes(data);
      added++;
    }
    await refresh();
    return added;
  }
}
