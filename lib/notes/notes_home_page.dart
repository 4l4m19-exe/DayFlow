import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'notes_canvas_page.dart';
import 'notes_elements.dart';
import 'notes_models.dart';
import 'notes_repository.dart';

class NotesHomePage extends StatefulWidget {
  const NotesHomePage({super.key});
  @override
  State<NotesHomePage> createState() => NotesHomePageState();
}

class NotesHomePageState extends State<NotesHomePage> {
  bool _loading = true;
  String? _error;
  List<NoteBoard> _boards = <NoteBoard>[];
  Map<String, List<NoteElement>> _elementsByBoard = <String, List<NoteElement>>{};
  Set<String> _pendingBoardIds = <String>{};
  final TextEditingController _searchCtrl = TextEditingController();

  String _selectedFolder = 'All';
  String? _selectedTag;
  String _sortBy = 'updated'; // updated, created, title
  bool _gridView = true;
  bool _showArchived = false;

  @override
  void initState() {
    super.initState();
    DayFlowConnectivity.syncRevision.addListener(_onSynced);
    load();
  }

  void _onSynced() {
    if (mounted) load();
  }

  Future<void> createNewNote() => _createOrEditBoard();

  @override
  void dispose() {
    DayFlowConnectivity.syncRevision.removeListener(_onSynced);
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> load() async {
    try {
      final results = await Future.wait<dynamic>([
        NotesRepository.fetchBoards(),
        NotesRepository.fetchAllElementsByBoard(),
        NotesRepository.pendingBoardIds(),
      ]);
      if (!mounted) return;
      setState(() {
        _boards = results[0] as List<NoteBoard>;
        _elementsByBoard = results[1] as Map<String, List<NoteElement>>;
        _pendingBoardIds = results[2] as Set<String>;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Could not load your notes right now. Please check your connection and try again.';
        });
      }
    }
  }

  Future<void> _openBoard(NoteBoard board) async {
    final activeQuery = _searchCtrl.text.trim();
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => NoteCanvasPage(
          initialBoard: board,
          initialSearchQuery: activeQuery.isEmpty ? null : activeQuery,
        ),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 220));
    if (mounted) await load();
  }

  Future<void> _createOrEditBoard({NoteBoard? existing}) async {
    final uid = Supabase.instance.client.auth.currentUser?.id;
    if (uid == null) return;

    final saved = await showModalBottomSheet<NoteBoard>(
      context: context,
      sheetAnimationStyle: DayFlowMotion.sheetAnimation(context),
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      builder: (_) => _NoteBoardEditorSheet(
        uid: uid,
        existing: existing,
        defaultFolder: _selectedFolder == 'All' ? 'General' : _selectedFolder,
        suggestedFolders: <String>{'General', 'Work', 'Personal', 'Ideas', ..._boards.map((b) => b.folder)}.toList(),
      ),
    );

    if (saved != null && mounted) {
      await load();
      if (existing == null && mounted) {
        await _openBoard(saved);
      }
    }
  }

  Future<void> _duplicate(NoteBoard board) async {
    await NotesRepository.duplicateBoard(board);
    await load();
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Duplicated “${board.title}”.')));
  }

  Future<void> _toggleArchive(NoteBoard board) async {
    await NotesRepository.saveBoard(board.copyWith(archived: !board.archived));
    await load();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(board.archived ? 'Restored from archive.' : 'Archived “${board.title}”.')));
    }
  }

  Future<void> _deleteBoard(NoteBoard board) async {
    final ok = await showModalBottomSheet<bool>(
      context: context,
      sheetAnimationStyle: DayFlowMotion.sheetAnimation(context),
      showDragHandle: true,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: scheme.error.withValues(alpha: .15),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(Icons.delete_outline_rounded, color: scheme.error, size: 22),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Delete note?', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
                          Text(
                            board.folder,
                            style: TextStyle(fontSize: 12.5, color: scheme.onSurface.withValues(alpha: .6)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: scheme.onSurface.withValues(alpha: .10)),
                  ),
                  child: Text(
                    'Delete “${board.title}”? You can\'''t undo this.',
                    style: TextStyle(fontSize: 13.5, height: 1.4, color: scheme.onSurface.withValues(alpha: .85)),
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                        ),
                        child: const Text('Cancel', style: TextStyle(fontWeight: FontWeight.w800)),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        style: FilledButton.styleFrom(
                          backgroundColor: scheme.error,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                        ),
                        child: const Text('Delete Note', style: TextStyle(fontWeight: FontWeight.w900)),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
    if (ok != true) return;
    DayFlowFeedback.confirm();
    // Remove optimistically from UI in 0ms!
    setState(() {
      _boards.removeWhere((b) => b.id == board.id);
      _elementsByBoard.remove(board.id);
      _pendingBoardIds.remove(board.id);
    });
    if (mounted) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.clearSnackBars();
      final ctrl = messenger?.showSnackBar(
        SnackBar(content: Text('Deleted “${board.title}”.'), duration: const Duration(seconds: 2)),
      );
      Future<void>.delayed(const Duration(seconds: 2), () {
        try { ctrl?.close(); } catch (_) {}
      });
    }
    NotesRepository.deleteBoard(board.id);
  }

  Future<void> _openSortFilterSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      sheetAnimationStyle: DayFlowMotion.sheetAnimation(context),
      showDragHandle: true,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) {
          final scheme = Theme.of(ctx).colorScheme;
          final outline = scheme.onSurface.withValues(alpha: .10);
          Widget sortRow(String id, String label, String sub, IconData icon) {
            final active = _sortBy == id;
            return ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              leading: Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: (active ? scheme.primary : scheme.onSurface).withValues(alpha: active ? .16 : .07),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, size: 19, color: active ? scheme.primary : scheme.onSurface.withValues(alpha: .65)),
              ),
              title: Text(label, style: TextStyle(fontWeight: FontWeight.w800, color: active ? scheme.primary : scheme.onSurface)),
              subtitle: Text(sub, style: TextStyle(fontSize: 12, color: scheme.onSurface.withValues(alpha: .58))),
              trailing: active ? Icon(Icons.check_circle_rounded, color: scheme.primary) : null,
              onTap: () {
                setState(() => _sortBy = id);
                setModal(() {});
              },
            );
          }

          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Sort & display', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, letterSpacing: -.3)),
                  const SizedBox(height: 14),
                  Container(
                    decoration: BoxDecoration(color: scheme.surface, borderRadius: BorderRadius.circular(22), border: Border.all(color: outline)),
                    child: Column(
                      children: [
                        sortRow('updated', 'Recently edited', 'Newest changes first', Icons.update_rounded),
                        Divider(height: 1, indent: 66, color: outline),
                        sortRow('created', 'Creation date', 'Newest boards first', Icons.calendar_today_rounded),
                        Divider(height: 1, indent: 66, color: outline),
                        sortRow('title', 'Name (A–Z)', 'Alphabetical order', Icons.sort_by_alpha_rounded),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    decoration: BoxDecoration(color: scheme.surface, borderRadius: BorderRadius.circular(20), border: Border.all(color: outline)),
                    child: SwitchListTile(
                      secondary: Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(color: Colors.orange.withValues(alpha: .15), borderRadius: BorderRadius.circular(12)),
                        child: const Icon(Icons.archive_outlined, color: Colors.orange, size: 19),
                      ),
                      value: _showArchived,
                      title: const Text('Show archived notes', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5)),
                      subtitle: Text('Switch between active and archived boards', style: TextStyle(fontSize: 12, color: scheme.onSurface.withValues(alpha: .58))),
                      onChanged: (v) {
                        setState(() => _showArchived = v);
                        setModal(() {});
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  List<NoteBoard> _filteredBoards() {
    final query = _searchCtrl.text.trim().toLowerCase();
    final tokens = query.isEmpty ? const <String>[] : query.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    final out = _boards.where((b) {
      if (b.archived != _showArchived) return false;
      if (_selectedFolder != 'All' && b.folder != _selectedFolder) return false;
      if (_selectedTag != null && !b.tags.contains(_selectedTag)) return false;
      if (tokens.isNotEmpty) {
        final els = _elementsByBoard[b.id] ?? const <NoteElement>[];
        final haystack = StringBuffer()
          ..write(b.title.toLowerCase())
          ..write(' ')
          ..write(b.description.toLowerCase())
          ..write(' ')
          ..write(b.folder.toLowerCase())
          ..write(' ')
          ..write(b.tags.join(' ').toLowerCase());
        for (final e in els) {
          haystack
            ..write(' ')
            ..write(e.searchableText());
        }
        final combined = haystack.toString();
        return tokens.every(combined.contains);
      }
      return true;
    }).toList();

    out.sort((a, b) => switch (_sortBy) {
          'created' => b.createdAt.compareTo(a.createdAt),
          'title' => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
          _ => b.updatedAt.compareTo(a.updatedAt),
        });
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final filtered = _filteredBoards();
    final folders = <String>{'All', ..._boards.where((b) => b.archived == _showArchived).map((b) => b.folder)}.toList();
    final allTags = <String>{for (final b in _boards.where((b) => b.archived == _showArchived)) ...b.tags}.toList()..sort();

    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'notes_home_new_fab',
        onPressed: () => _createOrEditBoard(),
        backgroundColor: scheme.primary,
        foregroundColor: noteOnColor(scheme.primary),
        icon: const Icon(Icons.add_rounded),
        label: const Text('New note', style: TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _searchCtrl,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: 'Search notes & canvas content…',
                      prefixIcon: const Icon(Icons.search_rounded, size: 20),
                      suffixIcon: _searchCtrl.text.isNotEmpty
                          ? IconButton(
                              onPressed: () {
                                _searchCtrl.clear();
                                setState(() {});
                              },
                              icon: const Icon(Icons.close_rounded, size: 18),
                            )
                          : null,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: _gridView ? 'Compact list view' : 'Grid view',
                  onPressed: () {
                    DayFlowFeedback.tap();
                    setState(() => _gridView = !_gridView);
                  },
                  icon: Icon(_gridView ? Icons.view_list_rounded : Icons.grid_view_rounded, size: 20),
                ),
                IconButton.filledTonal(
                  tooltip: 'Sort & filter',
                  onPressed: _openSortFilterSheet,
                  icon: const Icon(Icons.sort_rounded, size: 20),
                ),
              ],
            ),
          ),
          SizedBox(
            height: 40,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: folders.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, i) {
                final f = folders[i];
                final active = _selectedFolder == f;
                return ChoiceChip(
                  label: Text(f),
                  selected: active,
                  onSelected: (_) => setState(() => _selectedFolder = f),
                );
              },
            ),
          ),
          if (allTags.isNotEmpty) ...[
            const SizedBox(height: 6),
            SizedBox(
              height: 34,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: allTags.length,
                separatorBuilder: (_, __) => const SizedBox(width: 6),
                itemBuilder: (_, i) {
                  final tag = allTags[i];
                  return FilterChip(
                    visualDensity: VisualDensity.compact,
                    label: Text('#$tag', style: const TextStyle(fontSize: 11.5)),
                    selected: _selectedTag == tag,
                    onSelected: (sel) => setState(() => _selectedTag = sel ? tag : null),
                  );
                },
              ),
            ),
          ],
          const SizedBox(height: 6),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.cloud_off_outlined, size: 42, color: scheme.error),
                              const SizedBox(height: 12),
                              Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: scheme.onSurface.withValues(alpha: .7))),
                              const SizedBox(height: 14),
                              FilledButton.icon(onPressed: load, icon: const Icon(Icons.refresh_rounded), label: const Text('Retry')),
                            ],
                          ),
                        ),
                      )
                    : filtered.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(32),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(22),
                                    decoration: BoxDecoration(
                                      color: scheme.primary.withValues(alpha: .12),
                                      borderRadius: BorderRadius.circular(26),
                                    ),
                                    child: Icon(Icons.dashboard_customize_outlined, size: 40, color: scheme.primary),
                                  ),
                                  const SizedBox(height: 18),
                                  Text(_searchCtrl.text.trim().isNotEmpty ? 'No matching notes' : (_showArchived ? 'No archived notes' : 'Create your first visual note'), style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
                                  const SizedBox(height: 8),
                                  Text(
                                    'Organize text cards, sticky notes, photos, voice notes, tables, timers, YouTube embeds, and drawings on a freeform canvas.',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(color: scheme.onSurface.withValues(alpha: .65), height: 1.4),
                                  ),
                                  if (!_showArchived) ...[
                                    const SizedBox(height: 18),
                                    FilledButton.icon(onPressed: () => _createOrEditBoard(), icon: const Icon(Icons.add_rounded), label: const Text('Create visual note')),
                                  ],
                                ],
                              ),
                            ),
                          )
                        : RefreshIndicator(
                            onRefresh: load,
                            child: AnimatedSwitcher(
                              duration: const Duration(milliseconds: 200),
                              switchInCurve: Curves.easeOutCubic,
                              child: _gridView
                                  ? GridView.builder(
                                      key: const ValueKey<String>('notes_grid'),
                                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 108),
                                    itemCount: filtered.length,
                                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: MediaQuery.of(context).size.width >= 700 ? 3 : 2,
                                      crossAxisSpacing: 12,
                                      mainAxisSpacing: 12,
                                      childAspectRatio: 0.94,
                                    ),
                                    itemBuilder: (_, i) => DayFlowEnter(
                                      key: ValueKey<String>('grid_${filtered[i].id}'),
                                      index: i,
                                      child: _NoteBoardGridCard(
                                        board: filtered[i],
                                        elements: _elementsByBoard[filtered[i].id] ?? const [],
                                        isLocalOnly: _pendingBoardIds.contains(filtered[i].id),
                                        searchQuery: _searchCtrl.text.trim(),
                                        onOpen: () => _openBoard(filtered[i]),
                                        onEdit: () => _createOrEditBoard(existing: filtered[i]),
                                        onDuplicate: () => _duplicate(filtered[i]),
                                        onArchive: () => _toggleArchive(filtered[i]),
                                        onDelete: () => _deleteBoard(filtered[i]),
                                      ),
                                    ),
                                  )
                                  : ListView.builder(
                                      key: const ValueKey<String>('notes_list'),
                                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 108),
                                    itemCount: filtered.length,
                                    itemBuilder: (_, i) => DayFlowEnter(
                                      key: ValueKey<String>('list_${filtered[i].id}'),
                                      index: i,
                                      child: _NoteBoardListTile(
                                        board: filtered[i],
                                        elements: _elementsByBoard[filtered[i].id] ?? const [],
                                        isLocalOnly: _pendingBoardIds.contains(filtered[i].id),
                                        searchQuery: _searchCtrl.text.trim(),
                                        onOpen: () => _openBoard(filtered[i]),
                                        onEdit: () => _createOrEditBoard(existing: filtered[i]),
                                        onDuplicate: () => _duplicate(filtered[i]),
                                        onArchive: () => _toggleArchive(filtered[i]),
                                        onDelete: () => _deleteBoard(filtered[i]),
                                      ),
                                    ),
                                  ),
                            ),
                          ),
          ),
        ],
      ),
    );
  }
}

/// Modern, sleek Create / Edit Note bottom sheet with grouped inset fields,
/// 1-tap folder chips, interactive tag pills, and safe controller lifecycle disposal.
class _NoteBoardEditorSheet extends StatefulWidget {
  final String uid;
  final NoteBoard? existing;
  final String defaultFolder;
  final List<String> suggestedFolders;

  const _NoteBoardEditorSheet({
    required this.uid,
    this.existing,
    required this.defaultFolder,
    required this.suggestedFolders,
  });

  @override
  State<_NoteBoardEditorSheet> createState() => _NoteBoardEditorSheetState();
}

class _NoteBoardEditorSheetState extends State<_NoteBoardEditorSheet> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _descCtrl;
  late final TextEditingController _folderCtrl;
  final TextEditingController _tagInputCtrl = TextEditingController();
  late List<String> _tags;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _titleCtrl = TextEditingController(text: widget.existing?.title ?? '');
    _descCtrl = TextEditingController(text: widget.existing?.description ?? '');
    _folderCtrl = TextEditingController(text: widget.existing?.folder ?? widget.defaultFolder);
    _tags = List<String>.from(widget.existing?.tags ?? const <String>[]);
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _descCtrl.dispose();
    _folderCtrl.dispose();
    _tagInputCtrl.dispose();
    super.dispose();
  }

  void _addTagFromInput() {
    final parts = _tagInputCtrl.text.split(',').map((t) => t.trim().replaceFirst(RegExp(r'^#'), '')).where((t) => t.isNotEmpty);
    if (parts.isEmpty) return;
    setState(() {
      for (final p in parts) {
        if (!_tags.contains(p)) _tags.add(p);
      }
      _tagInputCtrl.clear();
    });
  }

  Future<void> _submit() async {
    if (_saving) return;
    final cleanTitle = _titleCtrl.text.trim();
    if (cleanTitle.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Please enter a note title.')));
      return;
    }
    if (_tagInputCtrl.text.trim().isNotEmpty) {
      _addTagFromInput();
    }
    setState(() => _saving = true);
    try {
      final now = DateTime.now();
      final boardId = widget.existing?.id ?? newNoteUuid();
      final board = (widget.existing ?? NoteBoard(id: boardId, userId: widget.uid, title: cleanTitle, createdAt: now, updatedAt: now)).copyWith(
        title: cleanTitle,
        description: _descCtrl.text.trim(),
        folder: _folderCtrl.text.trim().isEmpty ? 'General' : _folderCtrl.text.trim(),
        tags: _tags,
        clearCoverColor: true,
        clearCoverStorage: true,
        updatedAt: now,
      );
      await NotesRepository.saveBoard(board);
      if (mounted) Navigator.pop(context, board);
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not save note: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final subtle = scheme.onSurface.withValues(alpha: .58);
    final outline = scheme.onSurface.withValues(alpha: .10);
    final isNew = widget.existing == null;

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .86),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Sleek Header
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 12, 10),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(colors: [scheme.primary, scheme.secondary], begin: Alignment.topLeft, end: Alignment.bottomRight),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(Icons.dashboard_customize_rounded, color: noteOnColor(scheme.primary), size: 21),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(isNew ? 'New visual note' : 'Edit note details', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, letterSpacing: -.4)),
                        Text('Freeform canvas for ideas, media & sketches', style: TextStyle(fontSize: 12, color: subtle, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                  IconButton.filledTonal(
                    visualDensity: VisualDensity.compact,
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded, size: 19),
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Grouped Title + Description Card
                    Container(
                      decoration: BoxDecoration(
                        color: scheme.surface,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: outline),
                      ),
                      child: Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('TITLE', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.0, color: subtle)),
                                TextField(
                                  controller: _titleCtrl,
                                  autofocus: isNew,
                                  textCapitalization: TextCapitalization.sentences,
                                  textInputAction: TextInputAction.next,
                                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, letterSpacing: -.3),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    filled: false,
                                    hintText: 'Untitled visual workspace…',
                                    hintStyle: TextStyle(color: subtle.withValues(alpha: .55), fontWeight: FontWeight.w700),
                                    contentPadding: const EdgeInsets.only(top: 6, bottom: 2),
                                    border: InputBorder.none,
                                    enabledBorder: InputBorder.none,
                                    focusedBorder: InputBorder.none,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Divider(height: 1, indent: 16, endIndent: 16, color: outline),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('DESCRIPTION (OPTIONAL)', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.0, color: subtle)),
                                TextField(
                                  controller: _descCtrl,
                                  maxLines: 2,
                                  textCapitalization: TextCapitalization.sentences,
                                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    filled: false,
                                    hintText: 'Add a short summary or goal for this board…',
                                    hintStyle: TextStyle(color: subtle.withValues(alpha: .55)),
                                    contentPadding: const EdgeInsets.only(top: 6, bottom: 2),
                                    border: InputBorder.none,
                                    enabledBorder: InputBorder.none,
                                    focusedBorder: InputBorder.none,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),
                    // Folder Picker Chips + Custom Input
                    Text('FOLDER', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: 1.1, color: subtle)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final f in widget.suggestedFolders)
                          ChoiceChip(
                            label: Text(f),
                            selected: _folderCtrl.text.trim() == f,
                            onSelected: (_) => setState(() => _folderCtrl.text = f),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _folderCtrl,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        isDense: true,
                        hintText: 'Or type a custom folder name…',
                        prefixIcon: Icon(Icons.folder_outlined, size: 19),
                      ),
                    ),
                    const SizedBox(height: 18),
                    // Interactive Tag Pills
                    Text('TAGS (OPTIONAL)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: 1.1, color: subtle)),
                    const SizedBox(height: 8),
                    if (_tags.isNotEmpty) ...[
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          for (final t in _tags)
                            InputChip(
                              label: Text('#$t', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: scheme.primary)),
                              onDeleted: () => setState(() => _tags.remove(t)),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                    ],
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _tagInputCtrl,
                            textInputAction: TextInputAction.done,
                            onSubmitted: (_) => _addTagFromInput(),
                            decoration: const InputDecoration(
                              isDense: true,
                              hintText: 'Add a tag (e.g. design, lecture)…',
                              prefixIcon: Icon(Icons.tag_rounded, size: 19),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.filledTonal(
                          tooltip: 'Add tag',
                          onPressed: _addTagFromInput,
                          icon: Icon(Icons.add_rounded, color: scheme.primary),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            // Pinned Action Bar
            Container(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              decoration: BoxDecoration(border: Border(top: BorderSide(color: outline))),
              child: Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 50,
                      child: OutlinedButton(
                        onPressed: _saving ? null : () => Navigator.pop(context),
                        child: const Text('Cancel'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: SizedBox(
                      height: 50,
                      child: FilledButton.icon(
                        onPressed: _saving ? null : _submit,
                        style: FilledButton.styleFrom(backgroundColor: scheme.primary, foregroundColor: noteOnColor(scheme.primary)),
                        icon: Icon(isNew ? Icons.arrow_forward_rounded : Icons.check_rounded, size: 19),
                        label: Text(
                          _saving ? 'Saving…' : (isNew ? 'Create note' : 'Save changes'),
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NoteBoardGridCard extends StatelessWidget {
  final NoteBoard board;
  final List<NoteElement> elements;
  final bool isLocalOnly;
  final String searchQuery;
  final VoidCallback onOpen;
  final VoidCallback onEdit;
  final VoidCallback onDuplicate;
  final VoidCallback onArchive;
  final VoidCallback onDelete;

  const _NoteBoardGridCard({
    required this.board,
    required this.elements,
    this.isLocalOnly = false,
    this.searchQuery = '',
    required this.onOpen,
    required this.onEdit,
    required this.onDuplicate,
    required this.onArchive,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final visibleEls = elements.where((e) => e.type != NoteElementType.drawing).toList();
    final previewTexts = <String>[];
    final q = searchQuery.trim().toLowerCase();
    final tokens = q.isEmpty ? const <String>[] : q.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    if (tokens.isNotEmpty) {
      for (final e in visibleEls) {
        if (previewTexts.length >= 3) break;
        final t = e.searchableText().trim();
        if (t.isNotEmpty && tokens.any(t.contains)) previewTexts.add('Match: $t');
      }
    }
    for (final e in visibleEls) {
      if (previewTexts.length >= 3) break;
      final t = '${e.data['heading'] ?? e.data['title'] ?? e.data['text'] ?? e.searchableText()}'.trim();
      if (t.isNotEmpty && !previewTexts.any((p) => p.endsWith(t))) previewTexts.add(t);
    }

    return DayFlowPressable(
      haptic: false,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            DayFlowFeedback.tap();
            onOpen();
          },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: .14),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(board.folder, style: TextStyle(color: scheme.primary, fontSize: 10.5, fontWeight: FontWeight.w800)),
                  ),
                  const Spacer(),
                  IconButton(
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                    tooltip: 'Note options',
                    icon: Icon(Icons.more_horiz_rounded, size: 20, color: scheme.onSurface.withValues(alpha: .65)),
                    onPressed: () => _showNoteBoardActionsSheet(
                      context,
                      board: board,
                      onEdit: onEdit,
                      onDuplicate: onDuplicate,
                      onArchive: onArchive,
                      onDelete: onDelete,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Text(board.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15.5, height: 1.2)),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: previewTexts.isNotEmpty
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final t in previewTexts)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Text(
                                  t,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: t.startsWith('Match: ') ? FontWeight.w700 : FontWeight.w500,
                                    color: t.startsWith('Match: ') ? scheme.primary : scheme.onSurface.withValues(alpha: .65),
                                    height: 1.3,
                                  ),
                                ),
                              ),
                          ],
                        )
                      : Text(
                          board.description.isNotEmpty ? board.description : 'Empty canvas — tap to start',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: .48)),
                        ),
                ),
              ),
              if (board.tags.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4, right: 6),
                  child: Text(
                    board.tags.take(2).map((t) => '#$t').join(' '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: scheme.primary),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Row(
                  children: [
                    Text('${visibleEls.length} items', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: scheme.onSurface.withValues(alpha: .58))),
                    const Spacer(),
                    Tooltip(
                      message: isLocalOnly ? 'Saved locally — waiting to sync' : 'Synced to cloud',
                      child: Icon(
                        isLocalOnly ? Icons.cloud_upload_outlined : Icons.cloud_done_outlined,
                        size: 13.5,
                        color: isLocalOnly ? Colors.orange : scheme.secondary.withValues(alpha: .85),
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(DateFormat('d MMM').format(board.updatedAt), style: TextStyle(fontSize: 10.5, color: scheme.onSurface.withValues(alpha: .5))),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}

class _NoteBoardListTile extends StatelessWidget {
  final NoteBoard board;
  final List<NoteElement> elements;
  final bool isLocalOnly;
  final String searchQuery;
  final VoidCallback onOpen;
  final VoidCallback onEdit;
  final VoidCallback onDuplicate;
  final VoidCallback onArchive;
  final VoidCallback onDelete;

  const _NoteBoardListTile({
    required this.board,
    required this.elements,
    this.isLocalOnly = false,
    this.searchQuery = '',
    required this.onOpen,
    required this.onEdit,
    required this.onDuplicate,
    required this.onArchive,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final visibleEls = elements.where((e) => e.type != NoteElementType.drawing).toList();
    final count = visibleEls.length;
    String? matchSnippet;
    final q = searchQuery.trim().toLowerCase();
    if (q.isNotEmpty) {
      final tokens = q.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
      for (final e in visibleEls) {
        final t = e.searchableText().trim();
        if (t.isNotEmpty && tokens.any(t.contains)) {
          matchSnippet = 'Match: $t';
          break;
        }
      }
    }
    return Card(
      child: ListTile(
        onTap: onOpen,
        leading: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(color: scheme.primary.withValues(alpha: .15), borderRadius: BorderRadius.circular(14)),
          child: Icon(Icons.dashboard_customize_outlined, color: scheme.primary),
        ),
        title: Text(board.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Tooltip(
                  message: isLocalOnly ? 'Saved locally — waiting to sync' : 'Synced to cloud',
                  child: Icon(
                    isLocalOnly ? Icons.cloud_upload_outlined : Icons.cloud_done_outlined,
                    size: 13.5,
                    color: isLocalOnly ? Colors.orange : scheme.secondary.withValues(alpha: .85),
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    '${board.folder} • $count items • ${DateFormat('d MMM, h:mm a').format(board.updatedAt)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: scheme.onSurface.withValues(alpha: .65)),
                  ),
                ),
              ],
            ),
            if (matchSnippet != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  matchSnippet,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: scheme.primary),
                ),
              ),
          ],
        ),
        trailing: IconButton(
          tooltip: 'Note options',
          icon: Icon(Icons.more_horiz_rounded, color: scheme.onSurface.withValues(alpha: .65)),
          onPressed: () => _showNoteBoardActionsSheet(
            context,
            board: board,
            onEdit: onEdit,
            onDuplicate: onDuplicate,
            onArchive: onArchive,
            onDelete: onDelete,
          ),
        ),
      ),
    );
  }
}


Future<void> _showNoteBoardActionsSheet(
  BuildContext context, {
  required NoteBoard board,
  required VoidCallback onEdit,
  required VoidCallback onDuplicate,
  required VoidCallback onArchive,
  required VoidCallback onDelete,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    sheetAnimationStyle: DayFlowMotion.sheetAnimation(context),
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: Theme.of(context).scaffoldBackgroundColor,
    builder: (ctx) {
      final scheme = Theme.of(ctx).colorScheme;
      final outline = scheme.onSurface.withValues(alpha: .10);
      Widget rowItem(IconData icon, String title, String subtitle, Color color, VoidCallback action) => ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
            leading: Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(color: color.withValues(alpha: .14), borderRadius: BorderRadius.circular(12)),
              child: Icon(icon, color: color, size: 19),
            ),
            title: Text(title, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5, color: color == scheme.error ? scheme.error : null)),
            subtitle: Text(subtitle, style: TextStyle(fontSize: 12, color: scheme.onSurface.withValues(alpha: .58))),
            trailing: Icon(Icons.chevron_right_rounded, size: 20, color: scheme.onSurface.withValues(alpha: .35)),
            onTap: () {
              Navigator.pop(ctx);
              action();
            },
          );

      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(color: scheme.primary.withValues(alpha: .15), borderRadius: BorderRadius.circular(13)),
                    child: Icon(Icons.dashboard_customize_outlined, color: scheme.primary, size: 21),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(board.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
                        Text(board.folder, style: TextStyle(fontSize: 12.5, color: scheme.onSurface.withValues(alpha: .58))),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Container(
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: outline),
                ),
                child: Column(
                  children: [
                    rowItem(Icons.edit_outlined, 'Rename & details', 'Edit title, folder, tags, or grid style', scheme.primary, onEdit),
                    Divider(height: 1, indent: 66, color: outline),
                    rowItem(Icons.copy_rounded, 'Duplicate note', 'Create a copy with all canvas items', scheme.secondary, onDuplicate),
                    Divider(height: 1, indent: 66, color: outline),
                    rowItem(
                      board.archived ? Icons.unarchive_outlined : Icons.archive_outlined,
                      board.archived ? 'Restore from archive' : 'Archive note',
                      board.archived ? 'Move back to your active notes' : 'Hide from main list without deleting',
                      Colors.amber.shade700,
                      onArchive,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Container(
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: scheme.error.withValues(alpha: .22)),
                ),
                child: rowItem(
                  Icons.delete_outline_rounded,
                  'Delete note',
                  'Remove this note',
                  scheme.error,
                  onDelete,
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
