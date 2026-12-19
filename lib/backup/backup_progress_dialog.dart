import 'dart:async';

import 'package:dba2/core.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'backup_writer.dart';

/// Runs the backup and shows what it is doing. Closes with a result message.
class BackupProgressDialog extends StatefulWidget {
  const BackupProgressDialog({
    super.key,
    required this.run,
    required this.size,
    this.title = 'Backing up',
  });
  final String title;

  final Future<String?> Function(
    BackupCancel cancel,
    void Function(BackupProgress) onProgress,
  )
  run;
  final String Function(int bytes) size;

  @override
  State<BackupProgressDialog> createState() => _BackupProgressDialogState();
}

class _BackupProgressDialogState extends State<BackupProgressDialog> {
  final _cancel = BackupCancel();
  final _watch = Stopwatch();
  var _now = const BackupProgress('Starting...');

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    String message;
    try {
      await WakelockPlus.enable();
      final where = await widget.run(_cancel, (progress) {
        if (progress.done > 0 && !_watch.isRunning) _watch.start();
        if (mounted) setState(() => _now = progress);
      });
      message = where ?? 'Cancelled.';
    } catch (e) {
      message = 'Failed: $e';
    } finally {
      await WakelockPlus.disable();
    }
    if (mounted) Navigator.pop(context, message);
  }

  String get _remaining {
    final ms = _watch.elapsedMilliseconds;
    if (ms < 1500 || _now.done == 0) return '';
    final s = (ms * (_now.total - _now.done) / _now.done / 1000).ceil();
    return s < 60 ? 'About $s s left' : 'About ${(s / 60).ceil()} min left';
  }

  @override
  Widget build(BuildContext context) {
    final fraction = _now.total == 0 ? null : _now.done / _now.total;
    return PopScope(
      canPop: false, // Back button must not hide a running backup
      child: AlertDialog(
        title: Text(widget.title),
        content: SizedBox(
          width: 320,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LinearProgressIndicator(value: fraction),
              const SizedBox(height: 12),
              if (fraction != null)
                Text(
                  '${(fraction * 100).floor()}%, '
                  '${widget.size(_now.done)} of ${widget.size(_now.total)}',
                ),
              Text(_now.stage, maxLines: 2, overflow: TextOverflow.ellipsis),
              Text(_remaining),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _cancel.cancelled
                ? null
                : () => setState(_cancel.cancel),
            child: Text(_cancel.cancelled ? 'Cancelling...' : 'Cancel'),
          ),
        ],
      ),
    );
  }
}
