import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:ota_update/ota_update.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:pub_semver/pub_semver.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

class UpdateInfo {
  UpdateInfo({
    required this.version,
    required this.notes,
    required this.downloadUrl,
    required this.notesUrl,
  });
  final Version version; // e.g. 2.0.6+51
  final String notes;
  final String downloadUrl;
  final String notesUrl; // WhatsNew2.md
}

class UpdateService {
  static const _owner = 'Davids-Bible-App';
  static const _repo = 'DBA2';
  static const _tag = 'DBA2'; // your existing release tag
  static const _whatsNewGithub =
      'https://raw.githubusercontent.com/Davids-Bible-App/DBA2/main/WhatsNew2.md';
  // TEST ONLY, used while _testManifest is set
  static const _whatsNewTest = 'https://dba-download.duckdns.org/WhatsNew2.md';

  static const _skipKey = 'update_skipped_version';

  static Future<bool> isSkipped(UpdateInfo info) async {
    final p = await SharedPreferences.getInstance();
    return p.getString(_skipKey) == info.version.toString();
  }

  static Future<void> skip(UpdateInfo info) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_skipKey, info.version.toString());
  }

  static Future<String?> fetchWhatsNew(UpdateInfo info) async {
    try {
      final res = await http
          .get(Uri.parse(info.notesUrl))
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) return utf8.decode(res.bodyBytes);
    } catch (_) {}
    return null;
  }

  // Matches dba2-v2.0.5-50.apk (the "v" is optional)
  static final _nameRe = RegExp(r'(\d+\.\d+\.\d+)-(\d+)\.apk$');

  /// Returns info if a newer build exists, otherwise null. Android only.
  static Future<UpdateInfo?> check() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    if (_testManifest.isNotEmpty) return _checkManifest();

    try {
      final res = await http
          .get(
            Uri.https(
              'api.github.com',
              '/repos/$_owner/$_repo/releases/tags/$_tag',
            ),
            headers: {'Accept': 'application/vnd.github+json'},
          )
          .timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return null;

      final json = jsonDecode(res.body) as Map<String, dynamic>;
      final assets = (json['assets'] as List).cast<Map<String, dynamic>>();

      // Find the highest version among all matching APKs.
      Version? best;
      String? bestUrl;
      for (final a in assets) {
        final m = _nameRe.firstMatch((a['name'] as String).toLowerCase());
        if (m == null) continue;
        final v = Version.parse('${m.group(1)}+${int.parse(m.group(2)!)}');
        if (best == null || v > best) {
          best = v;
          bestUrl = a['browser_download_url'] as String;
        }
      }
      if (best == null || bestUrl == null) return null;

      final pkg = await PackageInfo.fromPlatform();
      final current = Version.parse(
        '${pkg.version}+${int.tryParse(pkg.buildNumber) ?? 0}',
      );
      if (best <= current) return null;

      return UpdateInfo(
        version: best,
        notes: (json['body'] as String?) ?? '',
        notesUrl: _whatsNewGithub,
        downloadUrl: bestUrl,
      );
    } catch (_) {
      return null; // offline or rate-limited: fail silently
    }
  }

  /// Downloads and starts the install. Reports progress 0..1 (null = unknown).
  static Future<void> install(
    UpdateInfo info,
    void Function(double? progress) onProgress,
  ) async {
    var status = await Permission.requestInstallPackages.status;
    if (!status.isGranted) {
      status = await Permission.requestInstallPackages.request();
      if (!status.isGranted) {
        throw Exception(
          'Allow "Install unknown apps" for this app, then tap Update again.',
        );
      }
    }

    final stream = OtaUpdate().execute(
      info.downloadUrl,
      destinationFilename: 'update.apk',
    );
    await for (final event in stream) {
      switch (event.status) {
        case OtaStatus.DOWNLOADING:
          onProgress((int.tryParse(event.value ?? '') ?? 0) / 100);
        case OtaStatus.INSTALLING:
        case OtaStatus.INSTALLATION_DONE:
          return; // system installer is now showing
        case OtaStatus.PERMISSION_NOT_GRANTED_ERROR:
          throw Exception('Please allow "Install unknown apps" for this app.');
        default:
          if (event.status.toString().contains('ERROR')) {
            throw Exception('Update failed: ${event.status} ${event.value}');
          }
      }
    }
  }

  // TEST ONLY: set to '' to use GitHub. Must be '' for the real release.
  static const _testManifest = '';
  // static const _testManifest = 'https://dba-download.duckdns.org/version.json';

  static Future<UpdateInfo?> _checkManifest() async {
    try {
      final res = await http
          .get(Uri.parse(_testManifest))
          .timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return null;

      final j = jsonDecode(res.body) as Map<String, dynamic>;
      final latest = Version.parse('${j['version']}+${j['build']}');
      final pkg = await PackageInfo.fromPlatform();
      final current = Version.parse(
        '${pkg.version}+${int.tryParse(pkg.buildNumber) ?? 0}',
      );
      if (latest <= current) return null;

      return UpdateInfo(
        version: latest,
        notes: (j['notes'] as String?) ?? '',
        notesUrl: _whatsNewTest,
        downloadUrl: j['url'] as String,
      );
    } catch (_) {
      return null;
    }
  }
}
