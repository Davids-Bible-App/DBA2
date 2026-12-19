import 'package:dba2/components/markdown_editor/md_controller.dart';
import 'package:dba2/core.dart';
import 'package:dba2/storage/profile/profile.dart';
import 'package:dba2/ui/settings/settings_kit.dart';

import 'backup_progress_dialog.dart';
import 'backup_restore.dart';
import 'backup_scanner.dart';
import 'reload_app.dart';
import 'restart_dialog.dart';
import 'restore_plan.dart';

/// Choose what to bring back from a backup, then see exactly what will
/// be merged and replaced before anything is touched.
class RestorePage extends StatefulWidget {
  const RestorePage({super.key, required this.info});
  final RestoreInfo info;

  @override
  State<RestorePage> createState() => _RestorePageState();
}

class _RestorePageState extends State<RestorePage> {
  final _open = <String>{}; // expanded download folders
  bool _customise = false;

  RestorePlan get _plan => widget.info.plan;

  @override
  void initState() {
    super.initState();
    _plan.load().then((_) {
      if (mounted) setState(() {});
    });
  }

  /// Only the visible rows, so a long audio list stays smooth.
  List<(BackupNode, int)> _rows(List<BackupNode> nodes, [int depth = 0]) => [
    for (final n in nodes) ...[
      (n, depth),
      if (n.isDir && _open.contains(n.relPath))
        ..._rows(n.children!, depth + 1),
    ],
  ];

  void _setBoth(RestoreMode m) {
    setState(() {
      _plan.appSettings = m;
      _plan.histories = m;
    });
    _plan.save();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final rows = _rows(_plan.nodes);
    const skipOrReplace = [RestoreMode.skip, RestoreMode.replace];
    return Scaffold(
      backgroundColor: cs.secondary,
      appBar: AppBar(title: const Text('Restore')),
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SettingsSection(
                    title: 'Your content',
                    children: [
                      for (final c in kContent)
                        SettingsDropdownTile<RestoreMode>(
                          title: c.title,
                          subtitle: _plan.offers(c)
                              ? null
                              : 'Not in this backup',
                          value: _plan.modeOf(c),
                          items: _plan.choicesFor(c),
                          labelOf: (m) => m.label,
                          onChanged: (m) {
                            setState(() => _plan.modes[c.id] = m);
                            _plan.save(); // remembered straight away
                          },
                        ),
                    ],
                  ),
                  SettingsSection(
                    title: 'Histories and settings',
                    children: [
                      SettingsSwitchTile(
                        title: 'Restore histories and settings',
                        subtitle: 'Always replaced, never merged',
                        value:
                            _plan.appSettings != RestoreMode.skip ||
                            _plan.histories != RestoreMode.skip,
                        onChanged: (v) => _setBoth(
                          v ? RestoreMode.replace : RestoreMode.skip,
                        ),
                      ),
                      SettingsTile(
                        icon: Icons.tune,
                        title: 'Customise',
                        trailing: Icon(
                          _customise ? Icons.expand_less : Icons.expand_more,
                        ),
                        onTap: () => setState(() => _customise = !_customise),
                      ),
                      if (_customise) ...[
                        SettingsDropdownTile<RestoreMode>(
                          title: 'App settings',
                          subtitle: 'Theme, textures, gestures, Bible AI...',
                          value: _plan.appSettings,
                          items: skipOrReplace,
                          labelOf: (m) => m.label,
                          onChanged: (m) {
                            setState(() => _plan.appSettings = m);
                            _plan.save();
                          },
                        ),
                        SettingsDropdownTile<RestoreMode>(
                          title: 'Histories',
                          subtitle: 'Reading history, searches, last position',
                          value: _plan.histories,
                          items: skipOrReplace,
                          labelOf: (m) => m.label,
                          onChanged: (m) {
                            setState(() => _plan.histories = m);
                            _plan.save();
                          },
                        ),
                      ],
                    ],
                  ),
                  if (_plan.nodes.isNotEmpty) _downloadsHeader(),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverList.builder(
              itemCount: rows.length,
              itemBuilder: (context, i) => _node(rows[i].$1, rows[i].$2),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.green.shade700,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: _confirm,
                  child: const Text('Review and restore'),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _downloadsHeader() {
    final cs = Theme.of(context).colorScheme;
    final none = _plan.nodes.every((n) => n.check == false);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 0, 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              'Downloads and resources',
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: cs.primary,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.5,
              ),
            ),
          ),
          TextButton(
            onPressed: () => setState(() {
              for (final n in _plan.nodes) {
                n.setSelected(none);
              }
            }),
            child: Text(none ? 'Tick all' : 'Tick none'),
          ),
        ],
      ),
    );
  }

  Widget _node(BackupNode n, int depth) {
    final cs = Theme.of(context).colorScheme;
    final open = _open.contains(n.relPath);
    return Padding(
      key: ValueKey(n.relPath),
      padding: EdgeInsets.only(left: depth * 16.0, bottom: 2),
      child: Material(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(depth == 0 ? 16 : 8),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          leading: Checkbox(
            tristate: true,
            activeColor: Colors.green.shade600,
            checkColor: Colors.white,
            value: n.check,
            onChanged: (_) => setState(() => n.setSelected(n.check != true)),
          ),
          title: Text(friendlyName(n)),
          subtitle: Text(formatSize(n.totalBytes)),
          trailing: n.isDir
              ? Icon(open ? Icons.expand_less : Icons.expand_more)
              : null,
          onTap: n.isDir
              ? () => setState(() {
                  open ? _open.remove(n.relPath) : _open.add(n.relPath);
                })
              : () => setState(() => n.setSelected(!n.selected)),
        ),
      ),
    );
  }

  Widget _section(String title, List<String> lines) => lines.isEmpty
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
              for (final l in lines) Text('• $l'),
            ],
          ),
        );

  /// The list the user sees every time, before anything is changed.
  Future<void> _confirm() async {
    final info = widget.info;
    final plan = _plan;
    final extras = <String, int>{};
    for (final c in kContent) {
      if (plan.modeOf(c) == RestoreMode.replace && c.dirs.isNotEmpty) {
        extras[c.id] = await countLocalOnly(info, c);
      }
    }
    if (!mounted) return;

    List<String> with_(RestoreMode m) => [
      for (final c in kContent)
        if (plan.modeOf(c) == m)
          (m == RestoreMode.replace && (extras[c.id] ?? 0) > 0)
              ? '${c.title} (${extras[c.id]} local files not in the backup are set aside)'
              : c.title,
    ];
    List<String> basics(RestoreMode m) => [
      if (plan.appSettings == m) 'App settings',
      if (plan.histories == m) 'Histories',
    ];
    final resources = plan.nodes.fold(0, (sum, n) => sum + n.selectedBytes);

    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Ready to restore?'),
        content: SizedBox(
          width: 340,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _section('Will be replaced', [
                  ...basics(RestoreMode.replace),
                  ...with_(RestoreMode.replace),
                ]),
                _section('Will be merged', with_(RestoreMode.merge)),
                _section('Not restored', [
                  ...basics(RestoreMode.skip),
                  ...with_(RestoreMode.skip),
                ]),
                if (resources > 0)
                  _section('Downloads', [
                    '${formatSize(resources)} ticked; only files that differ are copied',
                  ]),
                const Text(
                  'A safety copy is made first, so "Undo last restore" can '
                  'put your content and settings back.',
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Change options'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Restore'),
          ),
        ],
      ),
    );
    if (go != true || !mounted) return;
    await plan.save(); // remembered for next time
    await _run();
  }

  Future<void> _run() async {
    final repo = context.read<ProfileRepository>();
    final md = context.read<MarkdownEditorController>();
    final reload = prepareReload(context); // before any await
    await md.closeDoc(); // no autosave over restored files
    if (!mounted) return;
    final message = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => BackupProgressDialog(
        title: 'Restoring',
        size: formatSize,
        run: (cancel, onProgress) =>
            runRestore(widget.info, repo, cancel, onProgress),
      ),
    );
    try {
      await reload();
    } catch (e) {
      debugPrint('Reload after restore failed: $e');
    }
    if (!mounted) return;
    await showRestartDialog(
      context,
      message ?? 'Restore finished.',
      discardPath: widget.info.zipPath,
    );
  }
}
