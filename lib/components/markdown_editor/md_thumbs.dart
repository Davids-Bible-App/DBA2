import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:path/path.dart' as pth;
import 'package:path_provider/path_provider.dart';

/// Makes small preview copies of images for the viewer ONLY.
///
/// They live in the app's cache folder, never beside the documents, so
/// export / backup / import / cleanup never see them. They are safe to
/// delete at any time: they are simply made again when needed.
class MdThumbs {
  MdThumbs._();
  static final instance = MdThumbs._();

  /// Widths in real pixels. Tables show small ones, the body larger ones.
  static const small = 320;
  static const large = 1200;

  static const _maxCacheBytes = 400 * 1024 * 1024;
  static const _maxJobs = 2; // images converted at the same time

  Future<Directory>? _dirFuture;
  final _ready = <String, File?>{}; // key -> thumb (null = use the original)
  final _inflight = <String, Future<File?>>{};
  final _waiting = <Completer<void>>[];
  var _running = 0;

  // ------------------------------------------------------------ public ---
  /// Instant answer if this image was already handled this session.
  /// Returns null when unknown (call [get]). `file == null` means
  /// "no thumbnail needed, show the original".
  ({File? file})? peek(String path, int width) {
    if (_skip(path)) return (file: null);
    final key = _key(path, width);
    if (key == null || !_ready.containsKey(key)) return null;
    final f = _ready[key];
    if (f != null && !f.existsSync()) {
      _ready.remove(key); // cache was cleared behind our back
      return null;
    }
    return (file: f);
  }

  /// The thumbnail file, made now if it doesn't exist yet.
  /// Null = no thumbnail (already small, unsupported, or failed).
  Future<File?> get(String path, int width) {
    if (_skip(path)) return Future.value(null);
    final key = _key(path, width);
    if (key == null) return Future.value(null);
    return _inflight.putIfAbsent(key, () async {
      try {
        final f = await _make(path, key, width);
        _ready[key] = f;
        return f;
      } finally {
        _inflight.remove(key);
      }
    });
  }

  // ----------------------------------------------------------- helpers ---
  static bool _skip(String path) {
    final p = path.toLowerCase();
    return p.endsWith('.gif') || p.endsWith('.svg'); // keep animation
  }

  /// Changes whenever the image, its size, or its date changes.
  static String? _key(String path, int width) {
    try {
      final st = File(path).statSync();
      if (st.type == FileSystemEntityType.notFound) return null;
      return '$path|${st.size}|${st.modified.millisecondsSinceEpoch}|$width';
    } catch (_) {
      return null;
    }
  }

  /// Small, stable file name from the key (FNV-1a, 64 bit).
  static String _hash(String s) {
    var h = 0xcbf29ce484222325;
    for (final c in s.codeUnits) {
      h ^= c;
      h *= 0x100000001b3;
    }
    return h.toUnsigned(64).toRadixString(16).padLeft(16, '0');
  }

  Future<Directory> _dir() => _dirFuture ??= _initDir();

  Future<Directory> _initDir() async {
    final base = await getApplicationCacheDirectory();
    final d = Directory(pth.join(base.path, 'md_thumbs'));
    await d.create(recursive: true);
    unawaited(_trim(d));
    return d;
  }

  /// Keeps the cache under the size limit by removing the oldest files.
  Future<void> _trim(Directory dir) async {
    try {
      final files = <(File, FileStat)>[];
      var total = 0;
      await for (final f in dir.list()) {
        if (f is! File) continue;
        final st = await f.stat();
        files.add((f, st));
        total += st.size;
      }
      if (total <= _maxCacheBytes) return;
      files.sort((a, b) => a.$2.modified.compareTo(b.$2.modified));
      for (final (f, st) in files) {
        if (total <= _maxCacheBytes * 0.8) break;
        await f.delete();
        total -= st.size;
      }
    } catch (_) {}
  }

  // Simple "two at a time" queue, so 43 big images don't all decode at once.
  Future<void> _acquire() async {
    if (_running < _maxJobs) {
      _running++;
      return;
    }
    final c = Completer<void>();
    _waiting.add(c);
    await c.future; // the slot is handed over, _running stays the same
  }

  void _release() {
    if (_waiting.isNotEmpty) {
      _waiting.removeAt(0).complete();
    } else {
      _running--;
    }
  }

  Future<File?> _make(String path, String key, int width) async {
    final dir = await _dir();
    final out = File(pth.join(dir.path, '${_hash(key)}.png'));
    if (await out.exists() && await out.length() > 0) return out;
    await _acquire();
    try {
      return await _generate(File(path), out, width);
    } finally {
      _release();
    }
  }

  Future<File?> _generate(File src, File out, int width) async {
    ui.ImmutableBuffer? buf;
    ui.ImageDescriptor? desc;
    ui.Codec? codec;
    ui.Image? img;
    try {
      buf = await ui.ImmutableBuffer.fromUint8List(await src.readAsBytes());
      desc = await ui.ImageDescriptor.encoded(buf);
      if (desc.width <= width) return null; // already small: use the original
      codec = await desc.instantiateCodec(targetWidth: width);
      img = (await codec.getNextFrame()).image;
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return null;
      final tmp = File('${out.path}.tmp');
      await tmp.writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        flush: true,
      );
      await tmp.rename(out.path); // never leaves a half-written thumbnail
      return out;
    } catch (_) {
      return null; // unreadable image: the viewer falls back to the original
    } finally {
      img?.dispose();
      codec?.dispose();
      desc?.dispose();
      buf?.dispose();
    }
  }
}
