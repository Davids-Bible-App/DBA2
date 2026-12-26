import 'package:dba2/core.dart';
import 'package:dba2/main/gallery/common.dart';
import 'package:dba2/main/gallery/documents/doc_catalog.dart';
import 'package:dba2/main/gallery/documents/docs_controller.dart';
import 'package:dba2/ui/widgets/overlay_lock.dart';
import 'package:dba2/ui/widgets/toast.dart';

Future<void> showDocCatalog(BuildContext context) {
  // Grab the controller here, so the dialog doesn't depend on Provider lookup.
  final docs = context.read<DocsController>();
  return showLockedDialog<void>(
    context: context,
    builder: (_) => EscapeToClose(child: _CatalogDialog(docs: docs)),
  );
}

class _CatalogDialog extends StatefulWidget {
  const _CatalogDialog({required this.docs});
  final DocsController docs;

  @override
  State<_CatalogDialog> createState() => _CatalogDialogState();
}

class _CatalogDialogState extends State<_CatalogDialog> {
  List<CatalogDoc>? _items; // saved list first, then the fresh one
  bool _loading = true; // checking the server
  bool _failed = false; // the server could not be reached
  String? _busyUrl; // the entry being downloaded right now
  double? _progress; // 0..1, or null = unknown size

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Show the saved list straight away, then refresh it from the server.
  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    final saved = await cachedCatalog();
    if (!mounted) return;
    if (saved != null) setState(() => _items = saved);
    try {
      final fresh = await fetchCatalog();
      if (mounted) {
        setState(() {
          _items = fresh;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  Future<void> _install(CatalogDoc doc) async {
    setState(() {
      _busyUrl = doc.url;
      _progress = null;
    });
    try {
      final r = await widget.docs.installFromUrl(
        doc.url,
        onProgress: (f) {
          if (mounted) setState(() => _progress = f);
        },
      );
      showToast(
        r.added > 0
            ? 'Installed "${doc.name}" (${r.added} document${r.added == 1 ? '' : 's'})'
            : r.skipped > 0
            ? 'Already installed'
            : 'Nothing usable found in the zip (check folder layout)',
      );
    } catch (e) {
      showToast(e is FormatException ? e.message : 'Download failed: $e');
    } finally {
      if (mounted) setState(() => _busyUrl = null);
    }
  }

  Widget _list(List<CatalogDoc> items) {
    if (items.isEmpty) return const Text('Nothing available yet.');
    return ListenableBuilder(
      listenable: widget.docs,
      builder: (_, _) => ListView.builder(
        shrinkWrap: true,
        itemCount: items.length,
        itemBuilder: (_, i) {
          final doc = items[i];
          final loading = _busyUrl == doc.url;
          final installed = widget.docs.isInstalled(doc.url);
          return ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.description_outlined),
            title: Text(doc.name),
            subtitle: doc.description.isEmpty ? null : Text(doc.description),
            trailing: loading
                ? SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(
                      value: _progress,
                      strokeWidth: 3,
                    ),
                  )
                : Icon(
                    installed
                        ? Icons.check_circle_outline
                        : Icons.download_outlined,
                  ),
            onTap: _busyUrl != null ? null : () => _install(doc),
          );
        },
      ),
    );
  }

  Widget _body() {
    final items = _items;
    if (items == null) {
      // Nothing saved yet: spinner while checking, error if it failed.
      if (_loading) {
        return const SizedBox(
          height: 80,
          child: Center(child: CircularProgressIndicator()),
        );
      }
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Could not load the list. Check your connection.'),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: _load,
            icon: const Icon(Icons.refresh, size: 18),
            label: const Text('Try again'),
          ),
        ],
      );
    }

    final cs = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_loading) const LinearProgressIndicator(minHeight: 2),
        if (_failed)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Icon(
                  Icons.cloud_off_outlined,
                  size: 16,
                  color: cs.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    "Can't reach the server. Showing your saved list.",
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: _load,
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),
        Flexible(child: _list(items)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: Theme.of(context).colorScheme.tertiary,
      title: const Text('Download documents'),
      content: SizedBox(width: 420, child: _body()),
      actions: [
        TextButton(
          onPressed: _busyUrl != null ? null : () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
