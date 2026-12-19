import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:collection/collection.dart' show compareNatural;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One row in the backup list: a file, a folder, or a virtual item.
class BackupNode {
  BackupNode(
    this.name,
    this.relPath, {
    this.bytes = 0,
    this.children,
    this.locked = false,
    this.selected = true,
  });

  final String name;
  final String relPath; // relative to the app folder, always with '/'
  final int bytes; // files only
  final List<BackupNode>? children; // null = file
  final bool locked; // always backed up
  bool selected; // files only

  bool get isDir => children != null;

  int get totalBytes =>
      isDir ? children!.fold(0, (sum, c) => sum + c.totalBytes) : bytes;

  int get selectedBytes => isDir
      ? children!.fold(0, (sum, c) => sum + c.selectedBytes)
      : (selected ? bytes : 0);

  /// true = all ticked, false = none, null = some.
  bool? get check {
    if (!isDir || children!.isEmpty) return selected;
    final states = children!.map((c) => c.check).toSet();
    return states.length == 1 ? states.first : null;
  }

  void setSelected(bool value) {
    if (locked) return;
    selected = value;
    for (final c in children ?? const <BackupNode>[]) {
      c.setSelected(value);
    }
  }
}

Future<List<BackupNode>> scanAppData() async {
  final root = (await getApplicationSupportDirectory()).path;
  final nodes = await _scanInBackground(root);

  // SharedPreferences isn't a portable file (Android keeps it elsewhere),
  // so it is listed as its own item and will be exported as JSON.
  final prefs = await SharedPreferences.getInstance();
  final map = {for (final k in prefs.getKeys()) k: prefs.get(k)};
  return [
    BackupNode(
      'App preferences',
      '@prefs',
      bytes: utf8.encode(jsonEncode(map)).length,
      locked: true,
    ),
    ...groupFonts(nodes),
  ];
}

// Separate function so the isolate only captures a String.
Future<List<BackupNode>> _scanInBackground(String root) =>
    Isolate.run(() => _scan(Directory(root), root));

List<BackupNode> _scan(Directory dir, String root) {
  final out = <BackupNode>[];
  for (final e in dir.listSync(followLinks: false)) {
    final name = p.basename(e.path);
    final rel = p.split(p.relative(e.path, from: root)).join('/');
    if (_skip(name, rel)) continue;

    final locked = rel == 'profile.db';
    // Big things start unticked.
    final optional =
        rel == 'audio' ||
        rel.startsWith('audio/') ||
        name.toLowerCase().endsWith('.gguf');

    if (e is Directory) {
      out.add(BackupNode(name, rel, children: _scan(e, root)));
    } else if (e is File) {
      out.add(
        BackupNode(
          name,
          rel,
          bytes: e.lengthSync(),
          locked: locked,
          selected: !optional,
        ),
      );
    }
  }
  out.sort((a, b) {
    if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
    return compareNatural(a.name.toLowerCase(), b.name.toLowerCase());
  });
  return out;
}

/// Things that should never appear in a backup: temp files, the Windows prefs
/// file (covered by '@prefs'), and files Android or libraries create that
/// are rebuilt automatically.
bool _skip(String name, String rel) =>
    name.endsWith('.part') ||
    name.endsWith('.tmp') ||
    rel == 'restore_safety' || // kept by Restore
    rel == 'engine' || // downloaded AI program, only works on this device
    name.endsWith('-journal') ||
    name.endsWith('-wal') ||
    name.endsWith('-shm') ||
    rel == 'shared_preferences.json' ||
    // Android only:
    rel == 'ota_update' || // downloaded update.apk, replaced each update
    rel == 'profileInstalled' || // AndroidX ProfileInstaller
    rel == 'profileinstaller_profileWrittenFor_lastUpdateTime.dat' ||
    name.startsWith('libCachedImageData'); // image cache index

/// google_fonts saves at the top level and offers no folder setting, so the
/// files stay there and are only grouped in the list.
List<BackupNode> groupFonts(List<BackupNode> nodes) {
  bool isFont(BackupNode n) =>
      !n.isDir &&
      RegExp(r'\.(ttf|otf)$', caseSensitive: false).hasMatch(n.name);
  final fonts = nodes.where(isFont).toList();
  return [
    ...nodes.where((n) => !isFont(n)),
    if (fonts.isNotEmpty) BackupNode('Fonts', '@fonts', children: fonts),
  ];
}

const _friendly = {
  'profile.db': 'Profile (notes, highlights, settings)',
  'documents': 'Documents',
  'bibles': 'Bible translations',
  'addons': "Add-ons (Strong's, cross references)",
  'audio': 'Audio Bibles',
  'llms': 'AI models',
  'memes': 'Meme maker',
};

String friendlyName(BackupNode n) {
  final lower = n.name.toLowerCase();
  if (lower.endsWith('.ttf') || lower.endsWith('.otf')) {
    // "FingerPaint_regular_<hash>.ttf" -> "Font: Finger Paint (regular)"
    final parts = n.name.substring(0, n.name.length - 4).split('_');
    final family = parts.first.replaceAllMapped(
      RegExp(r'([a-z])([A-Z])'),
      (m) => '${m[1]} ${m[2]}',
    );
    return parts.length > 1 ? 'Font: $family (${parts[1]})' : 'Font: $family';
  }
  return _friendly[n.relPath] ?? n.name;
}

String formatSize(int b) {
  const units = ['B', 'KB', 'MB', 'GB'];
  var v = b.toDouble();
  var i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v.toStringAsFixed(i == 0 ? 0 : 1)} ${units[i]}';
}
