import 'dart:convert';
import 'dart:io';

import 'package:dba2/storage/profile/profile.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'backup_restore.dart';
import 'restore_plan.dart';

Future<Directory> _safety() async => Directory(
  p.join((await getApplicationSupportDirectory()).path, kSafetyDir),
);

Future<bool> canUndoRestore() async => (await _safety()).exists();

/// Bytes the safety copy uses (0 if there is none).
Future<int> safetyCopySize() async {
  final dir = await _safety();
  if (!await dir.exists()) return 0;
  var total = 0;
  await for (final e in dir.list(recursive: true)) {
    if (e is File) total += await e.length();
  }
  return total;
}

/// Puts back what the last restore changed, then removes the safety copy.
Future<String> undoRestore(ProfileRepository repo) async {
  final safety = await _safety();
  if (!await safety.exists()) return 'There is nothing to undo.';
  final root = safety.parent.path;
  final db = File(p.join(safety.path, 'profile.db'));
  final prefsFile = File(p.join(safety.path, 'preferences.json'));
  final addedFile = File(p.join(safety.path, 'added.json'));

  // 1. Remove files the restore added, unless they were edited since.
  if (await addedFile.exists()) {
    final added = jsonDecode(await addedFile.readAsString()) as Map;
    for (final e in added.entries) {
      final file = File(p.join(root, e.key as String));
      if (!await file.exists()) continue;
      final st = await file.stat();
      if (st.size != e.value[0] ||
          st.modified.millisecondsSinceEpoch != e.value[1]) {
        continue;
      }
      await file.delete();
      // Tidy up folders that are now empty (but keep the main ones).
      var dir = file.parent;
      while (p.split(p.relative(dir.path, from: root)).length > 1 &&
          await dir.list().isEmpty) {
        await dir.delete();
        dir = dir.parent;
      }
    }
    await addedFile.delete();
  }

  // 2. Move the old versions of replaced files back.
  final old = await safety
      .list(recursive: true)
      .where((e) => e is File)
      .cast<File>()
      .toList();
  for (final f in old) {
    if (f.path == db.path || f.path == prefsFile.path) continue;
    final target = p.join(root, p.relative(f.path, from: safety.path));
    await Directory(p.dirname(target)).create(recursive: true);
    await f.rename(target);
  }

  // 3. Profile: every table goes back exactly as it was.
  if (await db.exists()) await _exactRevert(repo, db.path);

  // 4. Preferences (window position is left alone).
  if (await prefsFile.exists()) {
    final data = jsonDecode(await prefsFile.readAsString()) as Map;
    final prefs = await SharedPreferences.getInstance();
    for (final k in prefs.getKeys().toList()) {
      if (!data.containsKey(k) && !isDeviceOnlyKey(k)) {
        await prefs.remove(k);
      }
    }
    for (final e in data.entries) {
      if (!isDeviceOnlyKey(e.key as String)) {
        await setPref(prefs, e.key as String, e.value);
      }
    }
  }

  await safety.delete(recursive: true);
  return 'The last restore has been undone.';
}

/// Empties every table and refills it from the snapshot, so nothing the
/// restore added, replaced or merged is left behind.
Future<void> _exactRevert(ProfileRepository repo, String snapshot) async {
  final db = await repo.profileDatabase.database;
  final quoted = "'${snapshot.replaceAll("'", "''")}'";
  await db.execute('ATTACH DATABASE $quoted AS snap');
  try {
    final tables = (await db.rawQuery(
      "SELECT name FROM snap.sqlite_master WHERE type = 'table' "
      "AND name NOT LIKE 'sqlite_%' AND name != 'Book' ORDER BY name",
    )).map((r) => r['name'] as String).toList();
    await db.transaction((tx) async {
      for (final t in tables) {
        final mine = (await tx.rawQuery('PRAGMA main.table_info("$t")'))
            .map((r) => r['name'] as String)
            .toSet();
        final cols = (await tx.rawQuery('PRAGMA snap.table_info("$t")'))
            .map((r) => r['name'] as String)
            .where(mine.contains)
            .map((c) => '"$c"')
            .join(', ');
        if (cols.isEmpty) continue;
        await tx.execute('DELETE FROM main."$t"');
        await tx.execute(
          'INSERT INTO main."$t" ($cols) SELECT $cols FROM snap."$t"',
        );
      }
    });
  } finally {
    await db.execute('DETACH DATABASE snap');
  }
}
