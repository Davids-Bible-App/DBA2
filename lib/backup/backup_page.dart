import 'dart:async';

import 'package:dba2/components/markdown_editor/md_controller.dart';
import 'package:dba2/core.dart';
import 'package:dba2/storage/profile/profile.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'backup_progress_dialog.dart';
import 'backup_restore.dart';
import 'backup_scanner.dart';
import 'backup_writer.dart';
import 'reload_app.dart';
import 'restart_dialog.dart';
import 'restore_page.dart';
import 'restore_undo.dart';

/// Lists everything the app stores, with sizes and checkboxes.
/// Ticked items can be saved to one zip file.
class BackupPage extends StatefulWidget {
  const BackupPage({super.key});

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  late Future<List<BackupNode>> _scan = scanAppData();
  final _open = <String>{}; // expanded folders
  int? _speed; // bytes per second, measured on the last backup
  bool _canUndo = false;
  String? _folder; // where backups are saved (Windows)

  @override
  void initState() {
    super.initState();
    _refreshState();
  }

  Future<void> _refreshState() async {
    final prefs = await SharedPreferences.getInstance();
    final canUndo = await canUndoRestore();
    final folder = await backupFolder();
    if (!mounted) return;
    setState(() {
      _speed = prefs.getInt(kSpeedKey);
      _canUndo = canUndo;
      _folder = folder;
    });
  }

  void _rescan() => setState(() {
    _scan = scanAppData();
  });

  Future<void> _backUp(List<BackupNode> nodes) async {
    final repo = context.read<ProfileRepository>();
    final md = context.read<MarkdownEditorController>();
    final messenger = ScaffoldMessenger.of(context);
    await md.saveNow(); // the open document must be on disk first
    if (!mounted) return;
    final String? folder;
    try {
      folder = await chooseBackupFolder();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e')));
      return;
    }
    if (folder == null || !mounted) return;
    final message = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => BackupProgressDialog(
        size: formatSize,
        run: (cancel, onProgress) async {
          final where = await runBackup(
            nodes,
            repo,
            folder!,
            cancel,
            onProgress,
          );
          return where == null ? 'Backup cancelled.' : 'Saved: $where';
        },
      ),
    );
    await _refreshState();
    if (message != null) {
      messenger.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _pickRestore() async {
    final messenger = ScaffoldMessenger.of(context);
    final root = Navigator.of(context, rootNavigator: true);
    var loading = true;
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const PopScope(
          canPop: false,
          child: AlertDialog(
            content: Row(
              children: [
                CircularProgressIndicator(),
                SizedBox(width: 20),
                Expanded(
                  child: Text('Opening backup. Large files take a while.'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    void closeLoading() {
      if (loading) root.pop();
      loading = false;
    }

    try {
      final info = await openBackup();
      closeLoading();
      if (info == null || !mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => RestorePage(info: info)),
      );
      await discardPickedCopy(info.zipPath);
    } catch (e) {
      closeLoading();
      messenger.showSnackBar(SnackBar(content: Text('$e')));
    }
    await _refreshState();
    if (mounted) _rescan();
  }

  Future<void> _deleteSafety() async {
    final messenger = ScaffoldMessenger.of(context);
    final size = await safetyCopySize();
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete the safety copy?'),
        content: Text(
          'This frees ${formatSize(size)}, but "Undo last restore" will no '
          'longer be possible.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep it'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await deleteSafetyCopy();
    await _refreshState(); // also hides the Undo button
    messenger.showSnackBar(
      const SnackBar(content: Text('Safety copy deleted.')),
    );
  }

  Future<void> _undo() async {
    final repo = context.read<ProfileRepository>();
    final md = context.read<MarkdownEditorController>();
    final reload = prepareReload(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Undo last restore?'),
        content: const Text(
          'Your profile, preferences, documents, memes, chats and settings '
          'go back to how they were before it. Anything you changed in '
          'those since will be lost.\n\nBibles, add-ons, audio, models and '
          'fonts stay as they are.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Undo restore'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    String message;
    try {
      await md.closeDoc();
      message = await undoRestore(repo);
      await reload();
    } catch (e) {
      message = 'Undo failed: $e';
    }
    await _refreshState();
    if (!mounted) return;
    _rescan();
    await showRestartDialog(context, message);
  }

  /// Uses the last backup's speed, or guesses 40 MB per second.
  String _time(int b) {
    final s = (b / (_speed ?? 40 * 1024 * 1024)).ceil();
    if (s < 5) return 'a few seconds';
    if (s < 60) return 'about $s seconds';
    return 'about ${(s / 60).ceil()} min';
  }

  /// Only the visible rows, so thousands of audio files stay smooth.
  List<(BackupNode, int)> _rows(List<BackupNode> nodes, [int depth = 0]) => [
    for (final n in nodes) ...[
      (n, depth),
      if (n.isDir && _open.contains(n.relPath))
        ..._rows(n.children!, depth + 1),
    ],
  ];

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return FutureBuilder<List<BackupNode>>(
      future: _scan,
      builder: (context, snap) {
        final nodes = snap.data;
        final rows = nodes == null ? <(BackupNode, int)>[] : _rows(nodes);
        final ready = snap.connectionState == ConnectionState.done;

        return Scaffold(
          backgroundColor: cs.secondary,
          appBar: AppBar(
            title: const Text('Backup'),
            bottom: nodes == null || !ready ? null : _tickBar(nodes),
            actions: [
              IconButton(
                icon: const Icon(Icons.restore),
                tooltip: 'Restore from a backup',
                onPressed: _pickRestore,
              ),
              if (_canUndo)
                IconButton(
                  icon: const Icon(Icons.undo),
                  tooltip: 'Undo last restore',
                  onPressed: _undo,
                ),
              IconButton(
                icon: const Icon(Icons.delete_sweep_outlined),
                tooltip: _canUndo
                    ? 'Delete the restore safety copy'
                    : 'No safety copy to delete',
                onPressed: _canUndo ? _deleteSafety : null,
              ),
              IconButton(
                icon: const Icon(Icons.refresh),
                tooltip: 'Scan again (resets ticks)',
                onPressed: _rescan,
              ),
            ],
          ),
          body: !ready
              ? const Center(child: CircularProgressIndicator())
              : snap.hasError
              ? Center(child: Text('Could not read app files: ${snap.error}'))
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  itemCount: rows.length,
                  itemBuilder: (context, i) => _row(rows[i].$1, rows[i].$2),
                ),
          bottomNavigationBar: !ready || nodes == null
              ? null
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_folder != null) _folderRow(),
                    _summary(nodes),
                  ],
                ),
        );
      },
    );
  }

  Future<void> _changeFolder() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await changeBackupFolder();
      await _refreshState();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Widget _folderRow() => Material(
    color: Theme.of(context).colorScheme.surfaceContainerHigh,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
      child: Row(
        children: [
          const Icon(Icons.folder_outlined, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(_folder!, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          TextButton(onPressed: _changeFolder, child: const Text('Change')),
        ],
      ),
    ),
  );

  PreferredSizeWidget _tickBar(List<BackupNode> nodes) {
    final choosable = nodes.where((n) => !n.locked);
    final none = choosable.every((n) => n.check == false);
    return PreferredSize(
      preferredSize: const Size.fromHeight(44),
      child: Align(
        alignment: Alignment.centerRight,
        child: Padding(
          padding: const EdgeInsets.only(right: 16),
          child: TextButton.icon(
            icon: Icon(none ? Icons.select_all : Icons.deselect),
            label: Text(none ? 'Tick all' : 'Tick none'),
            onPressed: () => setState(() {
              for (final n in choosable) {
                n.setSelected(none);
              }
            }),
          ),
        ),
      ),
    );
  }

  Widget _row(BackupNode n, int depth) {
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
            activeColor: Colors.green.shade600, // locked boxes stay grey
            checkColor: Colors.white,
            value: n.check,
            onChanged: n.locked
                ? null
                : (_) => setState(() => n.setSelected(n.check != true)),
          ),
          title: Text(friendlyName(n)),
          subtitle: Text(
            n.locked
                ? '${formatSize(n.totalBytes)}, always included'
                : formatSize(n.totalBytes),
          ),
          trailing: n.isDir
              ? Icon(open ? Icons.expand_less : Icons.expand_more)
              : null,
          onTap: n.isDir
              ? () => setState(() {
                  open ? _open.remove(n.relPath) : _open.add(n.relPath);
                })
              : n.locked
              ? null
              : () => setState(() => n.setSelected(!n.selected)),
        ),
      ),
    );
  }

  Widget _summary(List<BackupNode> nodes) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final total = nodes.fold(0, (sum, n) => sum + n.selectedBytes);
    return Material(
      color: cs.surfaceContainerHigh,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${formatSize(total)} selected',
                      style: tt.titleMedium,
                    ),
                    Text('Estimated time: ${_time(total)}'),
                  ],
                ),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.green.shade700,
                  foregroundColor: Colors.white,
                ),
                onPressed: nodes.any((n) => n.check != false)
                    ? () => _backUp(nodes)
                    : null,
                child: const Text('Back up'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
