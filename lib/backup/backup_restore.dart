import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:dba2/storage/profile/profile.dart';
import 'package:dba2/storage/profile/profile_transfer.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3lib;

import 'backup_writer.dart';
import 'restore_plan.dart';

const kSafetyDir = 'restore_safety';

class RestoreInfo {
  RestoreInfo(this.zipPath, this.files) : plan = RestorePlan.forFiles(files);
  final String zipPath;
  final List<(String, int)> files; // path in the zip, size
  final RestorePlan plan;
}

/// Pick a backup and read its list. Null if cancelled.
Future<RestoreInfo?> openBackup() async {
  final picked = await FilePicker.pickFile(
    type: Platform.isAndroid ? FileType.any : FileType.custom,
    allowedExtensions: Platform.isAndroid ? null : const ['zip'],
  );
  final path = picked?.path;
  if (path == null) return null;
  return RestoreInfo(path, await _readManifest(path));
}

// Separate function so the isolate only captures a String.
Future<List<(String, int)>> _readManifest(String path) {
  return Isolate.run(() async {
    final input = InputFileStream(path);
    try {
      final m = ZipDecoder()
          .decodeStream(input)
          .findFile('_backup/manifest.json');
      if (m == null) throw 'That is not a DBA2 backup.';
      final json = jsonDecode(utf8.decode(m.content as List<int>)) as Map;
      if (json['format'] != 1) throw 'This backup needs a newer app.';
      return [
        for (final f in json['files'] as List)
          (f['path'] as String, f['size'] as int),
      ];
    } finally {
      await input.close();
    }
  });
}

/// Android copies a picked zip into the cache; remove that copy when done.
/// Never touches the user's own file.
Future<void> discardPickedCopy(String path) async {
  if (!Platform.isAndroid) return;
  final temp = (await getTemporaryDirectory()).path;
  final file = File(path);
  if (p.isWithin(temp, path) && await file.exists()) await file.delete();
}

Future<void> deleteSafetyCopy() async {
  final root = (await getApplicationSupportDirectory()).path;
  final dir = Directory(p.join(root, kSafetyDir));
  if (await dir.exists()) await dir.delete(recursive: true);
}

/// How many local files in this item's folders are not in the backup
/// (a Replace sets those aside).
Future<int> countLocalOnly(RestoreInfo info, ContentItem c) async {
  final root = (await getApplicationSupportDirectory()).path;
  final inBackup = {for (final f in info.files) f.$1};
  var n = 0;
  for (final d in c.dirs) {
    final dir = Directory(p.join(root, d));
    if (!await dir.exists()) continue;
    await for (final e in dir.list(recursive: true)) {
      if (e is! File || e.path.endsWith('.part')) continue;
      final rel = p.split(p.relative(e.path, from: root)).join('/');
      if (categoryOf(rel) == c.id && !inBackup.contains(rel)) n++;
    }
  }
  return n;
}

Future<void> setPref(SharedPreferences prefs, String k, Object? v) async {
  if (v is bool) {
    await prefs.setBool(k, v);
  } else if (v is int) {
    await prefs.setInt(k, v);
  } else if (v is double) {
    await prefs.setDouble(k, v);
  } else if (v is String) {
    await prefs.setString(k, v);
  } else if (v is List) {
    await prefs.setStringList(k, v.cast<String>());
  }
}

class _Job {
  _Job(this.zip, this.root, this.temp, this.wanted, this.modes, this.port);
  final String zip, root, temp;
  final Set<String> wanted; // ticked downloads
  final Map<String, String> modes; // category -> skip / merge / replace
  final SendPort port;
}

Future<String> runRestore(
  RestoreInfo info,
  ProfileRepository repo,
  BackupCancel cancel,
  void Function(BackupProgress) onProgress,
) async {
  final plan = info.plan;
  final root = (await getApplicationSupportDirectory()).path;
  final temp = (await getTemporaryDirectory()).path;
  final modes = {
    for (final c in kContent) c.id: plan.modeOf(c).name,
    'settings': plan.appSettings.name, // ai_settings.json
  };

  onProgress(const BackupProgress('Making a safety copy...'));
  await deleteSafetyCopy(); // only the latest one is kept
  final safety = Directory(p.join(root, kSafetyDir));
  await safety.create(recursive: true);
  final transfer = ProfileTransfer(repo);
  await File(
    p.join(safety.path, 'profile.db'),
  ).writeAsBytes(await transfer.exportBytes(), flush: true);
  final prefs = await SharedPreferences.getInstance();
  await File(p.join(safety.path, 'preferences.json')).writeAsString(
    jsonEncode({for (final k in prefs.getKeys()) k: prefs.get(k)}),
  );
  for (final name in ['restore_profile.db', 'restore_prefs.json']) {
    final old = File(p.join(temp, name));
    if (await old.exists()) await old.delete(); // left by an earlier attempt
  }

  final port = ReceivePort();
  List<Object?>? result;
  try {
    await Isolate.spawn(
      _extract,
      _Job(
        info.zipPath,
        root,
        temp,
        plan.resourceFiles(),
        modes,
        port.sendPort,
      ),
      onError: port.sendPort,
      onExit: port.sendPort,
    );
    await for (final msg in port) {
      if (msg == null) break;
      if (msg is SendPort) {
        cancel.port = msg;
        if (cancel.cancelled) msg.send(true);
      } else if (msg is List && msg[0] == 'progress') {
        onProgress(
          BackupProgress(
            msg[3] as String,
            done: msg[1] as int,
            total: msg[2] as int,
          ),
        );
      } else if (msg is List && msg[0] == 'done') {
        result = msg.cast<Object?>();
      } else if (msg is List) {
        throw msg[0] == 'error' ? msg[1] as String : msg[0] as String;
      }
    }
  } finally {
    port.close();
  }
  if (cancel.cancelled) {
    return 'Restore stopped. Some files were restored; your profile and '
        'preferences were not changed. "Undo last restore" puts it all back.';
  }
  if (result == null) throw 'Restore stopped unexpectedly.';

  onProgress(const BackupProgress('Restoring profile and preferences...'));
  final db = File(p.join(temp, 'restore_profile.db'));
  final hadProfile = await db.exists();
  if (hadProfile) {
    await _applyProfile(repo, db.path, plan);
    await db.delete();
  }
  final json = File(p.join(temp, 'restore_prefs.json'));
  if (await json.exists()) {
    await _applyPrefs(
      prefs,
      jsonDecode(await json.readAsString()) as Map,
      root,
      plan,
    );
    await json.delete();
  }

  final r = result;
  return [
    'Restore finished.',
    'Files: ${r[1]} new, ${r[2]} updated, ${r[5]} already identical'
        '${(r[6] as int) > 0 ? ', ${r[6]} kept because this device\'s copy is newer' : ''}.',
    if ((r[4] as int) > 0) '${r[4]} local files were set aside.',
    if (hadProfile && plan.touchesProfile)
      'Profile data and preferences were updated.',
    if ((r[3] as int) > 0)
      '${r[3]} files were in use or unreadable and were skipped. '
          'Restart, then restore again.',
  ].join('\n');
}

/// Works by trimming a copy of the backup's database first, then using the
/// proven merge. Skipped rows are removed from the copy; replaced rows are
/// emptied here first, so the merge simply copies them in.
Future<void> _applyProfile(
  ProfileRepository repo,
  String path,
  RestorePlan plan,
) async {
  final drop = <String>[]; // run on the backup's copy
  final wipe = <String>[]; // run on this device first
  void apply(RestoreMode m, String sql) {
    if (m == RestoreMode.skip) drop.add(sql);
    if (m == RestoreMode.replace) wipe.add(sql);
  }

  String inList(Iterable<String> k) => k.map((s) => "'$s'").join(', ');
  final contentKeys = [for (final c in kContent) ...c.settingKeys];

  // Histories and settings: always replaced (or left alone as a group).
  final s = plan.appSettings;
  final h = plan.histories;
  for (final t in ['read_history', 'search_history', 'context_history']) {
    apply(h, 'DELETE FROM $t');
  }
  apply(s, 'DELETE FROM settings WHERE key NOT IN (${inList(contentKeys)})');
  apply(
    s,
    "DELETE FROM md_store WHERE key IN ('md_editor.theme', 'md_editor.stacked', "
    "'md_editor.auto') OR key LIKE 'md_editor.theme.%' OR key LIKE 'md_editor.preset.%'",
  );

  // Your content: one choice each.
  for (final c in kContent) {
    final m = plan.modeOf(c);
    for (final t in c.tables) {
      apply(m, 'DELETE FROM "$t"');
    }
    if (c.settingKeys.isNotEmpty) {
      apply(m, 'DELETE FROM settings WHERE key IN (${inList(c.settingKeys)})');
    }
    if (c.mdKeys.isNotEmpty) {
      apply(
        m,
        'DELETE FROM md_store WHERE ${c.mdKeys.map((k) => "key LIKE '$k'").join(' OR ')}',
      );
    }
  }

  final backup = sqlite3lib.sqlite3.open(path);
  try {
    for (final sql in drop) {
      try {
        backup.execute(sql);
      } catch (_) {} // table missing in an older backup
    }
  } finally {
    backup.close();
  }
  final db = await repo.profileDatabase.database;
  await db.transaction((tx) async {
    for (final sql in wipe) {
      try {
        await tx.execute(sql);
      } catch (_) {}
    }
  });
  await ProfileTransfer(repo).importFile(path, merge: true);
}

Future<void> _applyPrefs(
  SharedPreferences prefs,
  Map data,
  String root,
  RestorePlan plan,
) async {
  String abs(String s) =>
      p.isAbsolute(s) ? s : p.joinAll([root, ...s.split('/')]);
  final docs = plan.modeOf(
    kContent.firstWhere((c) => c.prefsPrefix == 'docs.'),
  );
  final merge = docs == RestoreMode.merge;

  for (final e in data.entries) {
    final k = e.key as String;
    var v = e.value;
    if (isDeviceOnlyKey(k)) continue;
    if (k.startsWith('docs.')) {
      if (docs == RestoreMode.skip) continue;
      if (k == 'docs.recent') {
        v = {
          if (merge) ...?prefs.getStringList(k),
          for (final s in v as List) abs(s as String),
        }.take(5).toList();
      } else if (k == 'docs.opened' || k == 'docs.added') {
        v = jsonEncode({
          for (final d in (jsonDecode(v as String) as Map).entries)
            abs(d.key as String): d.value,
          if (merge) ...jsonDecode(prefs.getString(k) ?? '{}') as Map,
        });
      } else if (merge && prefs.containsKey(k)) {
        continue;
      }
    } else if ((isHistoryPref(k) ? plan.histories : plan.appSettings) ==
        RestoreMode.skip) {
      continue;
    }
    await setPref(prefs, k, v);
  }
}

// Background isolate.
Future<void> _extract(_Job job) async {
  var stop = false;
  final commands = ReceivePort()..listen((_) => stop = true);
  job.port.send(commands.sendPort);
  final input = InputFileStream(job.zip);
  try {
    final archive = ZipDecoder().decodeStream(input);
    final manifest = jsonDecode(
      utf8.decode(
        archive.findFile('_backup/manifest.json')!.content as List<int>,
      ),
    ) as Map;

    Future<void> write(ArchiveFile f, String path) async {
      await Directory(p.dirname(path)).create(recursive: true);
      final out = OutputFileStream(path);
      try {
        f.writeContent(out);
      } finally {
        await out.close();
      }
    }

    final prefs = archive.findFile('_backup/preferences.json');
    if (prefs != null) {
      await write(prefs, p.join(job.temp, 'restore_prefs.json'));
    }
    final profile = archive.findFile('profile.db');
    if (profile != null) {
      await write(profile, p.join(job.temp, 'restore_profile.db'));
    }

    final files = [for (final f in manifest['files'] as List) f as Map];
    final paths = {for (final f in files) f['path'] as String};
    String modeOf(String rel) {
      final cat = categoryOf(rel);
      if (cat == 'resource') {
        return job.wanted.contains(rel) ? 'replace' : 'skip';
      }
      return job.modes[cat] ?? 'skip';
    }

    final todo = [
      for (final m in files)
        if (m['path'] != 'profile.db' && modeOf(m['path'] as String) != 'skip')
          m,
    ];
    final total = todo.fold(0, (sum, f) => sum + (f['size'] as int));
    var done = 0, fresh = 0, updated = 0, failed = 0, same = 0, newer = 0;
    final added = <String, List<int>>{}; // new files, so Undo can remove them

    for (final m in todo) {
      await Future<void>.delayed(Duration.zero);
      if (stop) return;
      final rel = m['path'] as String;
      job.port.send(['progress', done, total, rel]);
      done += m['size'] as int;

      final entry = archive.findFile(rel);
      final target = p.normalize(p.join(job.root, rel));
      if (entry == null || !p.isWithin(job.root, target)) {
        failed++;
        continue;
      }
      final merge = modeOf(rel) == 'merge';
      final file = File(target);
      final exists = file.existsSync();
      final when = DateTime.fromMillisecondsSinceEpoch(m['modified'] as int);
      final chatList = rel == 'bible_chats/index.json';
      if (exists) {
        final st = file.statSync();
        final diff = when.difference(st.modified).inSeconds;
        if (st.size == m['size'] && diff.abs() <= 2) {
          same++; // identical: nothing to copy
          continue;
        }
        if (merge && !chatList && diff <= 0) {
          newer++; // this device's copy is newer: kept
          continue;
        }
      }

      final part = File('$target.part');
      try {
        await write(entry, part.path);
        if (merge && chatList && exists) {
          // Keep conversations from both sides; newest entry wins.
          final byId = <Object?, Map>{};
          for (final c in [
            ...jsonDecode(await file.readAsString()) as List,
            ...jsonDecode(await part.readAsString()) as List,
          ]) {
            final old = byId[c['id']];
            if (old == null || c['updatedAt'] > old['updatedAt']) {
              byId[c['id']] = c as Map;
            }
          }
          await part.writeAsString(jsonEncode(byId.values.toList()));
        } else {
          await part.setLastModified(when);
        }
        if (exists && keepsSafetyCopy(rel)) {
          final keep = p.join(job.root, kSafetyDir, rel);
          await Directory(p.dirname(keep)).create(recursive: true);
          await file.rename(keep);
        }
        await part.rename(target);
        exists ? updated++ : fresh++;
        if (!exists && keepsSafetyCopy(rel)) {
          final st = file.statSync();
          added[rel] = [st.size, st.modified.millisecondsSinceEpoch];
          // Written each time, so it survives a cancel or a crash.
          File(p.join(job.root, kSafetyDir, 'added.json'))
              .writeAsStringSync(jsonEncode(added));
        }
      } catch (_) {
        failed++;
        if (part.existsSync()) part.deleteSync();
      }
    }

    // Replace means "make it match the backup": set the extras aside.
    var aside = 0;
    for (final c in kContent) {
      if (job.modes[c.id] != 'replace') continue;
      for (final d in c.dirs) {
        final dir = Directory(p.join(job.root, d));
        if (!dir.existsSync()) continue;
        for (final e in dir.listSync(recursive: true, followLinks: false)) {
          if (e is! File || e.path.endsWith('.part')) continue;
          final rel = p.split(p.relative(e.path, from: job.root)).join('/');
          if (categoryOf(rel) != c.id || paths.contains(rel)) continue;
          final keep = p.join(job.root, kSafetyDir, rel);
          Directory(p.dirname(keep)).createSync(recursive: true);
          e.renameSync(keep);
          aside++;
        }
      }
    }
    job.port.send(['done', fresh, updated, failed, aside, same, newer]);
  } catch (e) {
    job.port.send(['error', e.toString()]);
  } finally {
    await input.close();
    commands.close();
  }
}
