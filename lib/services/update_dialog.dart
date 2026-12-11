import 'package:dba2/services/android/update_service.dart';
import 'package:dba2/ui/widgets/toast.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';

/// Startup: only shows if newer and not skipped for this version.
Future<void> promptForUpdate(BuildContext context) async {
  final info = await UpdateService.check();
  if (info == null || !context.mounted) return;
  if (await UpdateService.isSkipped(info)) return;
  if (!context.mounted) return;
  await _show(context, info, startup: true);
}

/// Settings button: always shows the result.
Future<void> checkForUpdateManually(BuildContext context) async {
  showToast('Checking for updates…');
  final info = await UpdateService.check();
  if (!context.mounted) return;
  if (info == null) {
    showToast("You're up to date");
    return;
  }
  await _show(context, info, startup: false);
}

Future<void> _show(
  BuildContext context,
  UpdateInfo info, {
  required bool startup,
}) {
  return showDialog(
    context: context,
    barrierDismissible: false,
    builder: (_) => _UpdateDialog(info: info, startup: startup),
  );
}

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({required this.info, required this.startup});
  final UpdateInfo info;
  final bool startup;
  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  bool _busy = false;
  double? _progress;
  String? _error;
  late final Future<String?> _whatsNew = UpdateService.fetchWhatsNew(
    widget.info,
  );

  Future<void> _start() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await UpdateService.install(
        widget.info,
        (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _skip() async {
    await UpdateService.skip(widget.info);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text('Update ${widget.info.version} available'),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Flexible(
              child: Container(
                constraints: const BoxConstraints(maxHeight: 260),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                padding: const EdgeInsets.all(12),
                child: FutureBuilder<String?>(
                  future: _whatsNew,
                  builder: (_, snap) {
                    if (snap.connectionState != ConnectionState.done) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    final text = (snap.data?.trim().isNotEmpty ?? false)
                        ? snap.data!
                        : widget.info.notes;
                    return SingleChildScrollView(
                      child: MarkdownBody(data: text),
                    );
                  },
                ),
              ),
            ),
            if (widget.startup && !_busy) ...[
              const SizedBox(height: 12),
              Text(
                'You can also update anytime from Settings → Check for updates.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            if (_busy) ...[
              const SizedBox(height: 16),
              LinearProgressIndicator(value: _progress),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: TextStyle(color: cs.error)),
            ],
          ],
        ),
      ),
      actions: [
        if (!_busy && widget.startup)
          TextButton(
            onPressed: _skip,
            child: const Text("Don't remind me for this version"),
          ),
        if (!_busy)
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Later'),
          ),
        FilledButton(
          onPressed: _busy ? null : _start,
          child: Text(_error != null ? 'Retry' : 'Update'),
        ),
      ],
    );
  }
}
