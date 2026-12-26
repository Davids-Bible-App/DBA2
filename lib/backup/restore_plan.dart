import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'backup_scanner.dart';

const kChoicesKey = 'restore.choices';

/// Never exported, restored or undone: only meaningful on one device.
bool isDeviceOnlyKey(String k) =>
    k.startsWith('window_') ||
    k == 'backup.speed' ||
    k == 'backup.folder' ||
    k == kChoicesKey;

enum RestoreMode {
  skip('Skip'),
  merge('Merge'),
  replace('Replace');

  const RestoreMode(this.label);
  final String label;
}

/// One thing the user can choose to restore. DEVELOPER LIST: add new
/// content here and it appears on the Restore screen.
class ContentItem {
  const ContentItem(
    this.id,
    this.title, {
    this.tables = const [],
    this.dirs = const [],
    this.mdKeys = const [],
    this.settingKeys = const [],
    this.prefsPrefix,
    this.allowMerge = true,
  });

  final String id, title;
  final List<String> tables; // profile.db tables
  final List<String> dirs; // folders inside dba2
  final List<String> mdKeys; // md_store keys ('%' allowed)
  final List<String> settingKeys; // rows in the settings table
  final String? prefsPrefix; // SharedPreferences keys
  final bool allowMerge; // false: only Replace or Skip make sense
}

const kContent = [
  ContentItem('topics', 'Topics', tables: ['topics', 'topic_metadata']),
  ContentItem('bookmarks', 'Bookmarks', tables: ['bookmarks']),
  ContentItem('notes', 'Notes', tables: ['notes']),
  ContentItem(
    'highlights',
    'Highlights',
    tables: ['highlights', 'common_highlights', 'text_highlights'],
  ),
  ContentItem(
    'documents',
    'Documents',
    dirs: ['documents'],
    prefsPrefix: 'docs.',
  ),
  ContentItem('chat', 'Bible Chat', dirs: ['bible_chats']),
  ContentItem(
    'memes',
    'Meme templates',
    tables: ['MemeTemplates'],
    dirs: ['memes'],
    settingKeys: ['meme.project.v2'],
  ),
  ContentItem(
    'scratch',
    'Editor scratchpad',
    dirs: ['md_scratch'],
    mdKeys: ['md_editor.text', 'md_editor.slot.%'],
  ),
  // Days in the making: a streak can't be merged, only kept or replaced.
  ContentItem(
    'streak',
    'Daily streak',
    settingKeys: ['streak_data'],
    allowMerge: false,
  ),
];

/// Which group a file belongs to: a content id, 'settings' or 'resource'.
String categoryOf(String rel) {
  if (rel.startsWith('memes/cache/')) return 'resource';
  for (final c in kContent) {
    for (final d in c.dirs) {
      if (rel.startsWith('$d/')) return c.id;
    }
  }
  if (rel.split('/').last == 'ai_settings.json') return 'settings';
  return 'resource';
}

/// Preference keys that count as "histories" (last translation, book and
/// chapter...). Everything else in preferences counts as app settings.
/// Fill in the real key names; leave empty and they follow app settings.
const kHistoryPrefKeys = <String>[];
bool isHistoryPref(String k) => kHistoryPrefKeys.any(k.startsWith);

/// Only your own work and settings get a safety copy (Bibles, audio etc. don't).
bool keepsSafetyCopy(String rel) => categoryOf(rel) != 'resource';

class RestorePlan {
  RestorePlan._(this.nodes, this._offered);

  factory RestorePlan.forFiles(List<(String, int)> files) {
    final offered = <String>{
      for (final c in kContent)
        if (c.tables.isNotEmpty ||
            c.settingKeys.isNotEmpty ||
            c.mdKeys.isNotEmpty ||
            files.any((f) => c.dirs.any((d) => f.$1.startsWith('$d/'))))
          c.id,
    };
    return RestorePlan._(_resourceTree(files), offered);
  }

  final List<BackupNode> nodes; // downloads the user can tick
  final Set<String> _offered;
  final modes = {
    for (final c in kContent)
      c.id: c.allowMerge ? RestoreMode.merge : RestoreMode.replace,
  };
  // Skip or Replace only; merging these makes no sense.
  RestoreMode appSettings = RestoreMode.replace;
  RestoreMode histories = RestoreMode.replace;

  /// True if the profile database will change at all.
  bool get touchesProfile =>
      appSettings != RestoreMode.skip ||
      histories != RestoreMode.skip ||
      kContent.any(
        (c) =>
            (c.tables.isNotEmpty ||
                c.settingKeys.isNotEmpty ||
                c.mdKeys.isNotEmpty) &&
            modeOf(c) != RestoreMode.skip,
      );

  bool offers(ContentItem c) => _offered.contains(c.id);

  /// What the dropdown offers. Items missing from the backup only show Skip.
  List<RestoreMode> choicesFor(ContentItem c) => !offers(c)
      ? [RestoreMode.skip]
      : c.allowMerge
      ? RestoreMode.values
      : [RestoreMode.skip, RestoreMode.replace];

  RestoreMode modeOf(ContentItem c) =>
      offers(c) ? modes[c.id]! : RestoreMode.skip;

  Set<String> resourceFiles() {
    final out = <String>{};
    void walk(List<BackupNode> list) {
      for (final n in list) {
        if (n.isDir) {
          walk(n.children!);
        } else if (n.selected) {
          out.add(n.relPath);
        }
      }
    }

    walk(nodes);
    return out;
  }

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final j = jsonDecode(prefs.getString(kChoicesKey) ?? '{}') as Map;
      for (final c in kContent) {
        final m = RestoreMode.values
            .where((x) => x.name == j[c.id])
            .firstOrNull;
        if (m != null && (c.allowMerge || m != RestoreMode.merge)) {
          modes[c.id] = m;
        }
      }
      RestoreMode? pick(Object? v) {
        final m = RestoreMode.values.where((x) => x.name == v).firstOrNull;
        return m == RestoreMode.merge ? null : m;
      }

      final old = j['settings'] == false ? RestoreMode.skip : null;
      appSettings = pick(j['appSettings']) ?? old ?? RestoreMode.replace;
      histories = pick(j['histories']) ?? old ?? RestoreMode.replace;
    } catch (_) {}
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      kChoicesKey,
      jsonEncode({
        for (final c in kContent) c.id: modes[c.id]!.name,
        'appSettings': appSettings.name,
        'histories': histories.name,
      }),
    );
  }
}

List<BackupNode> _resourceTree(List<(String, int)> files) {
  final root = <BackupNode>[];
  for (final (rel, size) in files) {
    if (rel == 'profile.db' || categoryOf(rel) != 'resource') continue;
    final parts = rel.split('/');
    var level = root;
    for (var i = 0; i < parts.length - 1; i++) {
      final sub = parts.take(i + 1).join('/');
      var dir = level.where((n) => n.relPath == sub).firstOrNull;
      if (dir == null) {
        dir = BackupNode(parts[i], sub, children: []);
        level.add(dir);
      }
      level = dir.children!;
    }
    level.add(BackupNode(parts.last, rel, bytes: size));
  }
  final tree = groupFonts(root);
  for (final n in tree) {
    n.setSelected(false); // downloads start unticked
  }
  return tree;
}
