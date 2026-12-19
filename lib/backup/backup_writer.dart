import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:dba2/components/ai/model_backup.dart';
import 'package:dba2/storage/profile/profile.dart';
import 'package:dba2/storage/profile/profile_transfer.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'backup_scanner.dart';
import 'restore_plan.dart';

const kSpeedKey = 'backup.speed'; // bytes per second of the last backup

class BackupProgress {
  const BackupProgress(this.stage, {this.done = 0, this.total = 0});
  final String stage;
  final int done, total; // bytes
}

class BackupCancel {
  bool cancelled = false;
  SendPort? port;
  void cancel() {
    cancelled = true;
    port?.send(true);
  }
}

class _Job {
  _Job(
    this.zipPath,
    this.root,
    this.files,
    this.profile,
    this.prefs,
    this.port,
  );
  final String zipPath, root, prefs;
  final List<String> files; // relative paths
  final List<int> profile;
  final SendPort port;
}

const kFolderKey = 'backup.folder';

/// Windows: the folder you chose, or Downloads/DBA2backups.
/// Android: null, because the system "save as" screen asks each time.
Future<String?> backupFolder() async {
  if (!Platform.isWindows) return null;
  final prefs = await SharedPreferences.getInstance();
  final saved = prefs.getString(kFolderKey);
  if (saved != null && saved.isNotEmpty) return saved;
  final base =
      await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();
  return p.join(base.path, 'DBA2backups');
}

Future<void> _checkFolder(String folder) async {
  final root = (await getApplicationSupportDirectory()).path;
  if (p.equals(folder, root) || p.isWithin(root, folder)) {
    throw 'Choose a folder outside the app\'s own data folder.';
  }
}

/// Lets the user pick a different backup folder (Windows). Null if cancelled.
Future<String?> changeBackupFolder() async {
  final uri = await FilePicker.pickDirectory(
    dialogTitle: 'Choose where backups are saved',
  );
  if (uri == null) return null;
  final folder = uri.toFilePath();
  await _checkFolder(folder);
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(kFolderKey, folder);
  return folder;
}

/// Where this backup goes, ready to use. No question is asked on Windows.
Future<String?> chooseBackupFolder() async {
  if (Platform.isAndroid) return (await getTemporaryDirectory()).path;
  final folder = await backupFolder();
  if (folder == null) throw 'Backup is not set up for this system yet.';
  await _checkFolder(folder);
  await Directory(folder).create(recursive: true);
  return folder;
}

/// Returns where the backup was saved, or null if cancelled.
Future<String?> runBackup(
  List<BackupNode> nodes,
  ProfileRepository repo,
  String folder, // from chooseBackupFolder()
  BackupCancel cancel,
  void Function(BackupProgress) onProgress,
) async {
  final root = (await getApplicationSupportDirectory()).path;
  final stamp = DateTime.now()
      .toIso8601String()
      .substring(0, 19)
      .replaceAll('T', '_')
      .replaceAll(':', '-');
  final name = 'DBA2backup_$stamp.zip';

  onProgress(const BackupProgress('Preparing your profile...'));
  final profile = await ProfileTransfer(repo).exportBytes();
  final prefs = await _prefsJson(root);
  final files = <String>[];
  void collect(List<BackupNode> list) {
    for (final n in list) {
      if (n.isDir) {
        collect(n.children!);
      } else if (n.selected &&
          n.relPath != '@prefs' &&
          n.relPath != 'profile.db') {
        files.add(n.relPath);
      }
    }
  }

  collect(nodes);
  if (cancel.cancelled) return null;

  final target = p.join(folder, name);
  final part = File('$target.part');
  final port = ReceivePort();
  final watch = Stopwatch()..start();
  var written = 0;
  var finished = false;
  try {
    await Isolate.spawn(
      _zip,
      _Job(part.path, root, files, profile, prefs, port.sendPort),
      onError: port.sendPort,
      onExit: port.sendPort,
    );
    await for (final msg in port) {
      if (msg is SendPort) {
        cancel.port = msg;
        if (cancel.cancelled) msg.send(true);
      } else if (msg == null) {
        break; // isolate has exited
      } else if (msg is List && msg[0] == 'progress') {
        written = msg[1] as int;
        onProgress(
          BackupProgress(
            msg[3] as String,
            done: written,
            total: msg[2] as int,
          ),
        );
      } else if (msg is List && msg[0] == 'done') {
        finished = true;
      } else if (msg is List) {
        throw msg.first == 'error' ? msg[1] as String : msg.first as String;
      }
    }
    if (cancel.cancelled) return null;
    if (!finished) throw 'Backup stopped unexpectedly.';

    final prefsStore = await SharedPreferences.getInstance();
    final ms = watch.elapsedMilliseconds;
    if (written > 10 * 1024 * 1024 && ms > 0) {
      await prefsStore.setInt(kSpeedKey, written * 1000 ~/ ms);
    }

    if (Platform.isWindows) {
      await part.rename(target);
      return target;
    }
    onProgress(const BackupProgress('Choose where to save it...'));
    final zip = await part.rename(target);
    try {
      return await ModelBackup.export(zip, name) ? name : null;
    } finally {
      await zip.delete(); // remove the temporary copy
    }
  } finally {
    port.close();
    if (await part.exists()) await part.delete();
  }
}

/// Preferences as JSON, with device-specific things made portable.
Future<String> _prefsJson(String root) async {
  String rel(String s) =>
      p.isWithin(root, s) ? p.split(p.relative(s, from: root)).join('/') : s;

  final prefs = await SharedPreferences.getInstance();
  final out = <String, Object?>{};
  for (final k in prefs.getKeys()) {
    if (isDeviceOnlyKey(k)) continue;
    var v = prefs.get(k);
    if (k == 'docs.recent' && v is List) {
      v = [for (final s in v) rel(s as String)];
    } else if ((k == 'docs.opened' || k == 'docs.added') && v is String) {
      v = jsonEncode({
        for (final e in (jsonDecode(v) as Map).entries)
          rel(e.key as String): e.value,
      });
    }
    out[k] = v;
  }
  return jsonEncode(out);
}

// Runs in the background isolate.
Future<void> _zip(_Job job) async {
  var stop = false;
  final commands = ReceivePort()..listen((_) => stop = true);
  job.port.send(commands.sendPort);

  const alreadyPacked = {
    '.m4a',
    '.mp3',
    '.opus',
    '.gguf',
    '.jpg',
    '.jpeg',
    '.png',
    '.webp',
    '.zip',
  };
  final encoder = ZipFileEncoder();
  try {
    final sizes = [
      for (final f in job.files) File(p.join(job.root, f)).statSync(),
    ];
    final total = sizes.fold(job.profile.length, (sum, s) => sum + s.size);
    final manifest = <Map<String, Object>>[];
    void note(String path, int size, DateTime modified) => manifest.add({
      'path': path,
      'size': size,
      'modified': modified.millisecondsSinceEpoch,
    });

    encoder.create(job.zipPath);
    encoder.addArchiveFile(ArchiveFile.bytes('profile.db', job.profile));
    note('profile.db', job.profile.length, DateTime.now());
    encoder.addArchiveFile(
      ArchiveFile.bytes('_backup/preferences.json', utf8.encode(job.prefs)),
    );

    var done = job.profile.length;
    for (var i = 0; i < job.files.length; i++) {
      await Future<void>.delayed(Duration.zero); // lets "Cancel" arrive
      if (stop) return;
      final rel = job.files[i];
      job.port.send(['progress', done, total, rel]);
      await encoder.addFile(
        File(p.join(job.root, rel)),
        rel,
        alreadyPacked.contains(p.extension(rel).toLowerCase())
            ? ZipFileEncoder.store
            : ZipFileEncoder.gzip,
      );
      done += sizes[i].size;
      note(rel, sizes[i].size, sizes[i].modified);
    }
    job.port.send(['progress', done, total, 'Finishing...']);

    encoder.addArchiveFile(
      ArchiveFile.bytes(
        '_backup/manifest.json',
        utf8.encode(
          jsonEncode({
            'format': 1,
            'created': DateTime.now().toUtc().toIso8601String(),
            'platform': Platform.operatingSystem,
            'files': manifest,
          }),
        ),
      ),
    );
    await encoder.close();
    job.port.send(['done']);
  } catch (e) {
    try {
      await encoder.close(); // release the file so it can be deleted
    } catch (_) {}
    job.port.send(['error', e.toString()]);
  } finally {
    if (stop) {
      try {
        await encoder.close();
      } catch (_) {}
    }
    commands.close();
  }
}
