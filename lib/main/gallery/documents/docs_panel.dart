import 'dart:async';

import 'package:flutter_inset_shadow/flutter_inset_shadow.dart' as inset;
import 'package:path/path.dart' as p;

import 'package:dba2/components/markdown_editor/md_controller.dart';
import 'package:dba2/core.dart';
import 'package:dba2/main/gallery/documents/docs_controller.dart';
import 'package:dba2/main/gallery/common.dart';
import 'package:dba2/main/search/send_to_editor.dart';
import 'package:dba2/ui/sidebar_reveal.dart';
import 'package:dba2/ui/widgets/overlay_lock.dart';
import 'package:dba2/ui/widgets/toast.dart';
import 'package:dba2/main/gallery/documents/doc_catalog_dialog.dart';

String _ago(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  if (d.inDays < 30) {
    return d.inDays == 1 ? 'yesterday' : '${d.inDays} days ago';
  }
  return t.toIso8601String().substring(0, 10);
}

String _size(int b) {
  if (b < 1024) return '$b B';
  if (b < 1024 * 1024) {
    return '${(b / 1024).toStringAsFixed(b < 10240 ? 1 : 0)} KB';
  }
  return '${(b / 1048576).toStringAsFixed(1)} MB';
}

class DocsPanel extends StatefulWidget {
  const DocsPanel({super.key});
  @override
  State<DocsPanel> createState() => _DocsPanelState();
}

class _DocsPanelState extends State<DocsPanel> {
  final _search = TextEditingController();
  final _openGroups = <String>{}; // empty = every group collapsed
  static const _rowHeight = 60.0; // approx. height of one dense, two-line row
  static const _maxRows = 8;
  double _viewHeight = 600; // updated from LayoutBuilder in build()

  /// Inner list height: never more than 8 rows, never more than ~55% of the
  /// visible area (so there is always room left to scroll the page).
  double get _groupListMaxHeight => (_viewHeight * 0.55)
      .clamp(_rowHeight * 2, _rowHeight * _maxRows)
      .toDouble();

  bool _recentOpen = false;
  late final MarkdownEditorController _md = context
      .read<MarkdownEditorController>();
  Timer? _refreshTimer;
  String? _active; // the row that shows its Edit / ⋮ buttons

  @override
  void initState() {
    super.initState();
    _md.saveState.addListener(_onSaveState);
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _md.saveState.removeListener(_onSaveState);
    _search.dispose();
    super.dispose();
  }

  /// After an autosave, refresh (debounced) so "updated" and size stay current.
  void _onSaveState() {
    if (_md.saveState.value != MdSaveState.saved || _md.docPath.value == null) {
      return;
    }
    _refreshTimer?.cancel();
    _refreshTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) context.read<DocsController>().refresh();
    });
  }

  // ------------------------------------------------------------- actions ---
  Future<void> _open(
    String path, {
    bool edit = false,
    bool isNew = false,
  }) async {
    final md = _md;
    final reveal = SidebarReveal.of(context); // grab before any await
    setState(() => _active = path);
    context.read<DocsController>().touch(path, markOpened: !isNew);
    try {
      await md.openDoc(path, edit: edit);
    } catch (e) {
      showToast('Could not open: $e');
      return;
    }
    final wasOpen = md.isOpen;

    md.closedByGoto = false;
    reveal.close(); // the sidebar would cover the editor
    await openEditor(md); // completes when the editor page is closed
    if (!wasOpen && mounted && !md.closedByGoto) {
      // <-- added check
      reveal.openRight();
    }
  }

  Future<String?> _pickGroup(
    DocsController d, {
    String? exclude,
    String title = 'Add to which group?',
  }) {
    final names = [
      for (final g in d.groups.keys)
        if (g != exclude) g,
    ];
    if (names.isEmpty) {
      showToast('No other group. Create one first.');
      return Future.value(null);
    }
    if (exclude == null && names.length == 1) return Future.value(names.first);
    return showLockedDialog<String>(
      context: context,
      builder: (ctx) => EscapeToClose(
        child: SimpleDialog(
          title: Text(title),
          children: [
            for (final g in names)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, g),
                child: Text(g),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.only(right: 12),
                child: TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _newDoc(String group) async {
    final d = context.read<DocsController>();
    final name = await promptDialog(context, title: 'New document');
    if (name == null || !mounted) return;
    final path = await d.createDoc(group, name);
    if (!mounted) return;
    setState(() => _openGroups.add(group)); // show where it went
    await _open(path, edit: true, isNew: true); // new doc -> edit mode
  }

  Future<void> _newGroup() async {
    final name = await promptDialog(context, title: 'New group');
    if (name == null || name.trim().isEmpty || !mounted) return;
    final g = await context.read<DocsController>().createGroup(name);
    if (mounted) setState(() => _openGroups.add(g));
  }

  Future<void> _renameDoc(DocEntry e) async {
    final d = context.read<DocsController>();
    final name = await promptDialog(context, title: 'Rename', initial: e.name);
    if (name == null) return;
    final wasOpen = _md.docPath.value == e.path;
    final np = await d.renameDoc(e, name);
    if (wasOpen) _md.docPath.value = np; // keep autosaving to the new file
    if (mounted && _active == e.path) setState(() => _active = np);
  }

  Future<void> _deleteDoc(DocEntry e) async {
    final d = context.read<DocsController>();
    final ok = await confirmDialog(
      context,
      title: 'Delete document',
      message: 'Delete "${e.name}"? You can restore presets in Settings.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!ok) return;
    if (_md.docPath.value == e.path) {
      await _md.closeDoc();
    } else {
      await _md.saveNow(); // protect images just pasted into the open doc
    }
    await d.deleteDoc(e);
  }

  Future<void> _renameGroup(String g) async {
    final d = context.read<DocsController>();
    final name = await promptDialog(context, title: 'Rename group', initial: g);
    if (name == null) return;
    await _md.closeDoc(); // file paths are about to change
    await d.renameGroup(g, name);
    if (mounted && _openGroups.remove(g)) {
      setState(() => _openGroups.add(name.trim()));
    }
  }

  Future<void> _moveDoc(DocEntry e) async {
    final d = context.read<DocsController>();
    final target = await _pickGroup(
      d,
      exclude: e.group,
      title: 'Move to which group?',
    );
    if (target == null) return;
    if (_md.docPath.value == e.path) await _md.saveNow();
    final np = await d.moveDoc(e, target);
    if (_md.docPath.value == e.path) _md.docPath.value = np; // keep autosaving
    if (!mounted) return;
    setState(() {
      _openGroups.add(target); // show where it went
      if (_active == e.path) _active = np;
    });
  }

  Future<void> _deleteGroup(String g) async {
    final d = context.read<DocsController>();
    final ok = await confirmDialog(
      context,
      title: 'Delete group',
      message: 'Delete "$g" and every document in it?',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!ok) return;
    final open = _md.docPath.value;
    if (open != null && p.isWithin(d.groupPath(g), open)) await _md.closeDoc();
    await d.deleteGroup(g);
  }

  Future<void> _cleanImages(String g) async {
    final d = context.read<DocsController>();
    await _md.saveNow(); // so a just-pasted image counts as used
    final n = await d.cleanImages(g);
    showToast(
      n == 0
          ? 'No unused images'
          : 'Removed $n unused image${n == 1 ? '' : 's'}',
    );
  }

  /// Saves first, so an image just pasted into the open doc counts as used.
  Future<int> _unusedCount(String g) async {
    final d = context.read<DocsController>();
    await _md
        .init(); // saving before the editor was ever opened would be unsafe
    await _md.saveNow();
    return d.countUnusedImages(g);
  }

  // --------------------------------------------------------------- build ---
  @override
  Widget build(BuildContext context) {
    final d = context.read<DocsController>();
    return Column(
      children: [
        GallerySearchField(controller: _search, hint: 'Search documents'),
        _toolbar(),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              _viewHeight = box.maxHeight; // height of the scrolling area
              return ListenableBuilder(
                listenable: Listenable.merge([d, _search]),
                builder: (context, _) {
                  final q = _search.text.trim().toLowerCase();
                  final searching = q.isNotEmpty;

                  // group name -> files to show
                  final shown = <String, List<DocEntry>>{};
                  for (final g in d.groups.entries) {
                    final files = searching
                        ? g.value
                              .where((f) => f.name.toLowerCase().contains(q))
                              .toList()
                        : g.value;
                    if (!searching || files.isNotEmpty) shown[g.key] = files;
                  }
                  final names = shown.keys.toList();

                  if (names.isEmpty) {
                    return const Center(child: Text('No documents'));
                  }

                  return CustomScrollView(
                    slivers: [
                      if (!searching) SliverToBoxAdapter(child: _recentBox(d)),
                      if (searching)
                        // Search results: no reordering.
                        SliverList.builder(
                          itemCount: names.length,
                          itemBuilder: (_, i) => _groupCard(
                            d,
                            names[i],
                            shown[names[i]]!,
                            index: i,
                            searching: true,
                          ),
                        )
                      else
                        SliverReorderableList(
                          itemCount: names.length,
                          onReorderItem: d.reorderGroups,
                          itemBuilder: (_, i) => _groupCard(
                            d,
                            names[i],
                            shown[names[i]]!,
                            index: i,
                            searching: false,
                          ),
                        ),
                      const SliverToBoxAdapter(child: SizedBox(height: 24)),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  // One line: Recent | New group | Download
  Widget _toolbar() {
    final cs = Theme.of(context).colorScheme;
    final style = TextButton.styleFrom(
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      textStyle: const TextStyle(fontSize: 13),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          Expanded(
            child: TextButton.icon(
              style: style.copyWith(
                backgroundColor: WidgetStatePropertyAll(
                  _recentOpen ? cs.onSurface.withValues(alpha: 0.08) : null,
                ),
              ),
              onPressed: () => setState(() => _recentOpen = !_recentOpen),
              icon: const Icon(Icons.history, size: 18),
              label: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Flexible(
                    child: Text('Recent', overflow: TextOverflow.ellipsis),
                  ),
                  AnimatedRotation(
                    turns: _recentOpen ? 0.5 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: const Icon(Icons.expand_more, size: 18),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: TextButton.icon(
              style: style,
              onPressed: _newGroup,
              icon: const Icon(Icons.create_new_folder_outlined, size: 18),
              label: const Text('New group', overflow: TextOverflow.ellipsis),
            ),
          ),
          Expanded(
            child: TextButton.icon(
              style: style,
              onPressed: () => showDocCatalog(context),
              icon: const Icon(Icons.cloud_download_outlined, size: 18),
              label: const Text('Download', overflow: TextOverflow.ellipsis),
            ),
          ),
        ],
      ),
    );
  }

  /// The darker "pressed in" box the lists sit in.
  Widget _inset(Widget child) => Container(
    width: double.infinity,
    margin: const EdgeInsets.fromLTRB(6, 0, 6, 6),
    padding: const EdgeInsets.symmetric(vertical: 4),
    decoration: inset.BoxDecoration(
      color: Colors.black.withValues(alpha: 0.18),
      borderRadius: BorderRadius.circular(10),
      boxShadow: [
        inset.BoxShadow(
          color: Colors.black.withValues(alpha: 0.35),
          offset: const Offset(0, 2),
          blurRadius: 5,
          inset: true,
        ),
      ],
    ),
    // Rows paint their background and ripples on THIS Material, which sits
    // inside the decorated box (fixes the assertion) and clips to the list
    // area (fixes the bleed over the group title).
    child: Material(
      type: MaterialType.transparency,
      clipBehavior: Clip.hardEdge,
      child: child,
    ),
  );

  /// Animated open/close. Closed content is not built at all (cheap).
  Widget _collapsible(bool open, Widget Function() body) => AnimatedSize(
    duration: const Duration(milliseconds: 220),
    curve: Curves.easeInOut,
    alignment: Alignment.topCenter,
    child: open ? body() : const SizedBox(width: double.infinity, height: 0),
  );

  Widget _recentBox(DocsController d) => Padding(
    padding: const EdgeInsets.fromLTRB(10, 2, 10, 0),
    child: _collapsible(
      _recentOpen,
      () => _inset(
        d.recents.isEmpty
            ? const Padding(
                padding: EdgeInsets.all(14),
                child: Text('Nothing opened yet', textAlign: TextAlign.center),
              )
            : Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 6, 0),
                    child: Row(
                      children: [
                        Text(
                          'Recently opened',
                          style: TextStyle(
                            fontSize: 12,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                        ),
                        const Spacer(),
                        TextButton(
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                          onPressed: d.clearRecents,
                          child: const Text('Clear list'),
                        ),
                      ],
                    ),
                  ),
                  for (final e in d.recents)
                    _row(
                      e,
                      key: ValueKey('r:${e.path}'),
                      showGroup: true,
                      inRecent: true,
                    ),
                ],
              ),
      ),
    ),
  );

  Widget _groupCard(
    DocsController d,
    String g,
    List<DocEntry> files, {
    required int index,
    required bool searching,
  }) {
    final cs = Theme.of(context).colorScheme;
    final open = searching || _openGroups.contains(g);
    final count = '${files.length} file${files.length == 1 ? '' : 's'}';

    Widget grip = Container(
      width: 30,
      color: Colors.black.withValues(alpha: 0),
      child: Icon(
        Icons.drag_indicator,
        size: 20,
        color: cs.onSurfaceVariant,
      ),
    );
    if (!searching) {
      grip = ReorderableDragStartListener(index: index, child: grip);
    }

    return Padding(
      key: ValueKey('g:$g'), // required by the reorderable list
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Material(
          color: cs.tertiary,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 58,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    grip,
                    Expanded(
                      child: InkWell(
                        onTap: searching
                            ? null
                            : () => setState(
                                () => open
                                    ? _openGroups.remove(g)
                                    : _openGroups.add(g),
                              ),
                        child: Padding(
                          padding: const EdgeInsets.only(left: 12),
                          child: Row(
                            children: [
                              const Icon(Icons.folder_outlined, size: 22),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      g,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 15,
                                      ),
                                    ),
                                    Text(
                                      count,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              AnimatedRotation(
                                turns: open ? 0.5 : 0,
                                duration: const Duration(milliseconds: 200),
                                child: const Icon(Icons.expand_more),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'New doc in this group',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.note_add_outlined, size: 22),
                      onPressed: () => _newDoc(g),
                    ),
                    PopupMenuButton<String>(
                      onSelected: (v) => switch (v) {
                        'rename' => _renameGroup(g),
                        'clean' => _cleanImages(g),
                        _ => _deleteGroup(g),
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem(
                          value: 'rename',
                          child: Text('Rename group'),
                        ),
                        PopupMenuItem(
                          value: 'clean',
                          child: FutureBuilder<int>(
                            future: _unusedCount(g),
                            builder: (_, snap) => Text(
                              snap.hasData
                                  ? 'Remove unused images [${snap.data}]'
                                  : 'Remove unused images',
                            ),
                          ),
                        ),
                        const PopupMenuItem(
                          value: 'delete',
                          child: Text('Delete group'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              _collapsible(
                open,
                () => _inset(
                  files.isEmpty
                      ? const Padding(
                          padding: EdgeInsets.all(14),
                          child: Text(
                            'Empty group',
                            textAlign: TextAlign.center,
                          ),
                        )
                      : searching
                      ? Column(
                          children: [
                            for (final e in files)
                              _row(e, key: ValueKey(e.path)),
                          ],
                        )
                      : ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: _groupListMaxHeight,
                          ),
                          child: ReorderableListView.builder(
                            shrinkWrap: true,
                            buildDefaultDragHandles: false,
                            itemCount: files.length,
                            onReorderItem: (o, n) => d.reorderDocs(g, o, n),
                            itemBuilder: (_, i) => _row(
                              files[i],
                              key: ValueKey(files[i].path),
                              dragIndex: i,
                            ),
                          ),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(
    DocEntry e, {
    required Key key,
    int? dragIndex, // null = no drag grip
    bool showGroup = false,
    bool inRecent = false,
  }) => _DocRow(
    key: key,
    entry: e,
    showGroup: showGroup,
    inRecent: inRecent,
    dragIndex: dragIndex,
    active: e.path == _active,
    onOpen: () => _open(e.path),
    onEdit: () => _open(e.path, edit: true),
    onActivate: () => setState(() => _active = e.path),
    onRename: () => _renameDoc(e),
    onMove: () => _moveDoc(e),
    onDelete: () => _deleteDoc(e),
    onRemoveRecent: () => context.read<DocsController>().removeRecent(e.path),
  );
}

/// One document row. Hover is tracked here, so moving the mouse only
/// rebuilds this single row, not the whole list.
class _DocRow extends StatefulWidget {
  const _DocRow({
    super.key,
    required this.entry,
    required this.active,
    required this.showGroup,
    required this.dragIndex,
    required this.onOpen,
    required this.onEdit,
    required this.onActivate,
    required this.onRename,
    required this.onDelete,
    required this.onMove,
    required this.inRecent,
    required this.onRemoveRecent,
  });
  final DocEntry entry;
  final bool active, showGroup;
  final int? dragIndex;
  final VoidCallback onOpen, onEdit, onActivate, onRename, onDelete, onMove;
  final bool inRecent;
  final VoidCallback onRemoveRecent;

  @override
  State<_DocRow> createState() => _DocRowState();
}

class _DocRowState extends State<_DocRow> {
  bool _hover = false;

  String _subtitle(DocEntry e) {
    // Whichever happened last wins: added, opened or edited.
    DateTime? last;
    var label = '';
    void consider(DateTime? t, String name) {
      if (t != null && (last == null || t.isAfter(last!))) {
        last = t;
        label = name;
      }
    }

    consider(e.added, 'added');
    consider(e.opened, 'opened');
    consider(e.modified, 'edited');

    final parts = <String>[
      if (widget.showGroup) e.group,
      if (last != null) '$label ${_ago(last!)}',
      _size(e.size),
    ];
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.entry;
    final cs = Theme.of(context).colorScheme;
    final idx = widget.dragIndex;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: ListTile(
        dense: true,
        // selected: widget.active,
        selectedTileColor: cs.onSurface.withValues(alpha: 0.06),
        contentPadding: const EdgeInsets.only(left: 8, right: 0),
        horizontalTitleGap: 8,
        leading: idx == null
            ? const Icon(Icons.description_outlined, size: 20)
            : ReorderableDragStartListener(
                index: idx,
                child: Icon(
                  Icons.drag_indicator,
                  size: 20,
                  color: cs.onSurfaceVariant,
                ),
              ),
        tileColor: widget.active ? cs.onSurface.withValues(alpha: 0.06) : null,
        title: Text.rich(
          TextSpan(
            children: [
              TextSpan(text: e.name),
              // if (widget.active)
              //   TextSpan(
              //     text: '  (Currently Selected)',
              //     style: TextStyle(
              //       // color: Colors.amber,
              //       fontSize: 11,
              //       fontWeight: FontWeight.bold,
              //     ),
              //   ),
            ],
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          _subtitle(e),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        onTap: widget.onOpen, // opens in the viewer
        onLongPress: widget.onActivate, // phone: show buttons without opening
        // Hidden, not removed: a removed ⋮ button would lose its open menu.
        trailing: Visibility(
          visible: _hover || widget.active,
          maintainSize: true,
          maintainAnimation: true,
          maintainState: true,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: 'Edit',
                icon: const Icon(Icons.edit_outlined, size: 20),
                onPressed: widget.onEdit,
              ),
              PopupMenuButton<String>(
                onSelected: (v) => switch (v) {
                  'rename' => widget.onRename(),
                  'move' => widget.onMove(),
                  'recent' => widget.onRemoveRecent(),
                  _ => widget.onDelete(),
                },
                itemBuilder: (_) => widget.inRecent
                    ? const [
                        PopupMenuItem(
                          value: 'recent',
                          child: Text('Remove from Recent'),
                        ),
                      ]
                    : const [
                        PopupMenuItem(value: 'rename', child: Text('Rename')),
                        PopupMenuItem(value: 'move', child: Text('Move to…')),
                        PopupMenuItem(value: 'delete', child: Text('Delete')),
                      ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
