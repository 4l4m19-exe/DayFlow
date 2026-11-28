import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'notes_elements.dart';
import 'notes_models.dart';
import 'notes_repository.dart';
import 'notes_sheets.dart';

enum _CanvasMode { select, pan, draw }

enum _SaveStatus { saved, saving, offline, error }

class NoteCanvasPage extends StatefulWidget {
  final NoteBoard initialBoard;
  final String? initialSearchQuery;
  const NoteCanvasPage({super.key, required this.initialBoard, this.initialSearchQuery});

  @override
  State<NoteCanvasPage> createState() => _NoteCanvasPageState();
}

class _NoteCanvasPageState extends State<NoteCanvasPage> {
  static const double _maxCanvasW = 32000.0;
  static const double _maxCanvasH = 24000.0;
  static const double _expandStepW = 2400.0;
  static const double _expandStepH = 1800.0;
  static const double _expandThreshold = 520.0;

  late NoteBoard _board;
  Rect? _visibleCanvasRect;
  double _viewportScale = 1.0;
  final TransformationController _transformCtrl = TransformationController();
  final ImagePicker _imagePicker = ImagePicker();

  List<NoteElement> _elements = <NoteElement>[];
  List<NoteStroke> _strokes = <NoteStroke>[];
  String? _drawingElementId;
  final Set<String> _deletedElementIds = <String>{};
  final Set<String> _dirtyElementIds = <String>{};
  bool _strokesDirty = false;
  final Map<String, ValueNotifier<NoteElement>> _elementNotifiers = <String, ValueNotifier<NoteElement>>{};
  final _SpatialGridIndex _spatialIndex = _SpatialGridIndex();

  bool _loading = true;
  _CanvasMode _mode = _CanvasMode.select;
  _SaveStatus _saveStatus = _SaveStatus.saved;
  bool _viewOnly = false;
  bool _showCanvasSearch = false;
  final TextEditingController _canvasSearchCtrl = TextEditingController();
  List<String> _searchMatchIds = <String>[];
  int _searchMatchIndex = 0;
  bool _multiSelectMode = false;
  bool _snapToGrid = false;
  bool _draggingElement = false;
  Offset? _dragStartGlobal;
  final ValueNotifier<Offset> _liveDragDelta = ValueNotifier<Offset>(Offset.zero);
  String? _resizingElementId;
  Offset? _resizeStartGlobal;
  double _resizeStartW = 0;
  double _resizeStartH = 0;
  final ValueNotifier<Size?> _liveResizeSize = ValueNotifier<Size?>(null);
  late final Listenable _overlayListenable = Listenable.merge([_transformCtrl, _liveDragDelta, _liveResizeSize]);
  final Set<String> _selectedIds = <String>{};
  NoteElement? _clipboardElement;

  // Alignment guides while dragging

  // Drawing tool state
  String _drawTool = 'pen'; // pen, pencil, highlighter, eraser
  int _drawColor = 0xFF8E7CFF;
  double _drawWidth = 4.0;
  double _drawOpacity = 1.0;
  bool _showDrawControls = false;
  String? _drawSubPanel; // 'pen', 'color', 'size', or null
  NoteStroke? _activeStroke;

  // Delta-based Undo / Redo history (stores only changed element diffs + optional stroke changes)
  final List<_CanvasDelta> _undoStack = <_CanvasDelta>[];
  final List<_CanvasDelta> _redoStack = <_CanvasDelta>[];

  Timer? _autosaveTimer;
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    _board = widget.initialBoard;
    _loadViewOnlyPref();
    _loadCanvas();
  }

  Future<void> _loadViewOnlyPref() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getBool('dayflow_note_view_only_${_board.id}') ?? false;
      if (saved && mounted) {
        setState(() {
          _viewOnly = true;
          _mode = _CanvasMode.pan;
        });
      }
    } catch (_) {}
  }

  Future<void> _setViewOnly(bool value) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _viewOnly = value;
      if (value) {
        _selectedIds.clear();
        _mode = _CanvasMode.pan;
        _showDrawControls = false;
        _drawSubPanel = null;
      } else {
        _mode = _CanvasMode.select;
      }
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('dayflow_note_view_only_${_board.id}', value);
    } catch (_) {}
  }

  @override
  void dispose() {
    _autosaveTimer?.cancel();
    if (_dirty) {
      unawaited(_persistNow(silent: true));
    }
    for (final n in _elementNotifiers.values) {
      n.dispose();
    }
    _elementNotifiers.clear();
    _canvasSearchCtrl.dispose();
    _liveDragDelta.dispose();
    _liveResizeSize.dispose();
    _transformCtrl.dispose();
    super.dispose();
  }

  double get _currentScale => _transformCtrl.value.storage[0].clamp(0.15, 3.0).toDouble();

  Future<void> _loadCanvas() async {
    try {
      final loaded = await NotesRepository.fetchElements(_board.id);
      final nonDrawing = <NoteElement>[];
      final loadedStrokes = <NoteStroke>[];
      String? drawId;
      for (final el in loaded) {
        if (el.type == NoteElementType.drawing) {
          drawId = el.id;
          final rawStrokes = (el.data['strokes'] as List?) ?? const [];
          for (final raw in rawStrokes) {
            if (raw is Map) loadedStrokes.add(NoteStroke.fromJson(Map<String, dynamic>.from(raw)));
          }
        } else {
          nonDrawing.add(el);
        }
      }
      if (!mounted) return;
      setState(() {
        _elements = nonDrawing..sort((a, b) => a.zIndex.compareTo(b.zIndex));
        _strokes = loadedStrokes;
        _drawingElementId = drawId;
        _loading = false;
        _rebuildSpatialAndNotifiers();
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final initialQ = widget.initialSearchQuery?.trim() ?? '';
        if (initialQ.isNotEmpty) {
          setState(() {
            _showCanvasSearch = true;
            _canvasSearchCtrl.text = initialQ;
          });
          _runCanvasSearch(initialQ);
          if (_searchMatchIds.isEmpty) {
            _fitToContent(animate: false);
          }
        } else {
          _fitToContent(animate: false);
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _saveStatus = _SaveStatus.error;
        });
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not load note: $e')));
      }
    }
  }

  void _rebuildSpatialAndNotifiers() {
    _spatialIndex.rebuild(_elements);
    final liveIds = <String>{};
    for (final el in _elements) {
      liveIds.add(el.id);
      final existing = _elementNotifiers[el.id];
      if (existing == null) {
        _elementNotifiers[el.id] = ValueNotifier<NoteElement>(el);
      } else if (!identical(existing.value, el)) {
        existing.value = el;
      }
    }
    final stale = _elementNotifiers.keys.where((id) => !liveIds.contains(id)).toList();
    for (final id in stale) {
      _elementNotifiers.remove(id)?.dispose();
    }
  }

  ValueNotifier<NoteElement> _notifierFor(NoteElement el) =>
      _elementNotifiers.putIfAbsent(el.id, () => ValueNotifier<NoteElement>(el));

  NoteElement _cloneEl(NoteElement e) => NoteElement.fromRow(e.toRow());

  void _pushUndo({Iterable<String>? affectedIds, bool includeStrokes = false}) {
    final ids = affectedIds?.toSet();
    final beforeEls = <String, NoteElement?>{};
    if (ids == null) {
      for (final e in _elements) {
        beforeEls[e.id] = _cloneEl(e);
      }
    } else {
      for (final id in ids) {
        final idx = _elements.indexWhere((e) => e.id == id);
        beforeEls[id] = idx >= 0 ? _cloneEl(_elements[idx]) : null;
      }
    }
    _undoStack.add(_CanvasDelta(
      fullSnapshot: ids == null,
      elements: beforeEls,
      strokes: includeStrokes ? _strokes.map((s) => NoteStroke.fromJson(s.toJson())).toList() : null,
    ));
    if (_undoStack.length > 50) _undoStack.removeAt(0);
    _redoStack.clear();
  }

  void _applyDelta(_CanvasDelta delta, List<_CanvasDelta> inverseStack) {
    final inverseEls = <String, NoteElement?>{};
    if (delta.fullSnapshot) {
      for (final e in _elements) {
        inverseEls[e.id] = _cloneEl(e);
      }
    } else {
      for (final id in delta.elements.keys) {
        final idx = _elements.indexWhere((e) => e.id == id);
        inverseEls[id] = idx >= 0 ? _cloneEl(_elements[idx]) : null;
      }
    }
    inverseStack.add(_CanvasDelta(
      fullSnapshot: delta.fullSnapshot,
      elements: inverseEls,
      strokes: delta.strokes != null ? _strokes.map((s) => NoteStroke.fromJson(s.toJson())).toList() : null,
    ));

    setState(() {
      if (delta.fullSnapshot) {
        _elements = delta.elements.values.whereType<NoteElement>().map(_cloneEl).toList()
          ..sort((a, b) => a.zIndex.compareTo(b.zIndex));
        _dirtyElementIds.addAll(_elements.map((e) => e.id));
      } else {
        for (final entry in delta.elements.entries) {
          final id = entry.key;
          final target = entry.value;
          final idx = _elements.indexWhere((e) => e.id == id);
          if (target == null) {
            if (idx >= 0) {
              _elements.removeAt(idx);
              _deletedElementIds.add(id);
            }
          } else {
            final cloned = _cloneEl(target);
            _deletedElementIds.remove(id);
            _dirtyElementIds.add(id);
            if (idx >= 0) {
              _elements[idx] = cloned;
            } else {
              _elements.add(cloned);
            }
          }
        }
        _elements.sort((a, b) => a.zIndex.compareTo(b.zIndex));
      }
      if (delta.strokes != null) {
        _strokes = delta.strokes!.map((s) => NoteStroke.fromJson(s.toJson())).toList();
        _strokesDirty = true;
      }
      _selectedIds.removeWhere((id) => !_elements.any((e) => e.id == id));
      _rebuildSpatialAndNotifiers();
    });
    _scheduleAutosave();
  }

  void _undo() {
    if (_undoStack.isEmpty) return;
    _applyDelta(_undoStack.removeLast(), _redoStack);
  }

  void _redo() {
    if (_redoStack.isEmpty) return;
    _applyDelta(_redoStack.removeLast(), _undoStack);
  }

  void _scheduleAutosave() {
    _dirty = true;
    if (_saveStatus != _SaveStatus.saving) {
      setState(() => _saveStatus = _SaveStatus.saving);
    }
    _autosaveTimer?.cancel();
    _autosaveTimer = Timer(const Duration(milliseconds: 1200), () {
      unawaited(_persistNow());
    });
  }

  Future<void> _persistNow({bool silent = false}) async {
    _autosaveTimer?.cancel();
    final uid = Supabase.instance.client.auth.currentUser?.id;
    if (uid == null) return;
    final allToSave = <NoteElement>[..._elements];
    final dirtyToSync = Set<String>.from(_dirtyElementIds);
    final deletedToSync = Set<String>.from(_deletedElementIds);

    if (_strokes.isNotEmpty) {
      final drawId = _drawingElementId ?? newNoteUuid();
      _drawingElementId = drawId;
      deletedToSync.remove(drawId);
      _deletedElementIds.remove(drawId);
      allToSave.add(
        NoteElement(
          id: drawId,
          noteId: _board.id,
          userId: uid,
          type: NoteElementType.drawing,
          x: 0,
          y: 0,
          width: _board.canvasWidth,
          height: _board.canvasHeight,
          zIndex: 9999,
          data: <String, dynamic>{
            'strokes': _strokes.map((s) => s.toJson()).toList(),
          },
          createdAt: _board.createdAt,
          updatedAt: DateTime.now(),
        ),
      );
      if (_strokesDirty) dirtyToSync.add(drawId);
    } else if (_drawingElementId != null) {
      // All pen strokes were undone, erased, or cleared -> delete the drawing row from Supabase & local cache!
      final obsoleteDrawId = _drawingElementId!;
      deletedToSync.add(obsoleteDrawId);
      dirtyToSync.remove(obsoleteDrawId);
      _drawingElementId = null;
    }

    try {
      final syncedOnline = await NotesRepository.syncBoardElements(
        board: _board,
        elements: allToSave,
        deletedElementIds: deletedToSync,
        dirtyElementIds: dirtyToSync,
      );
      _deletedElementIds.removeAll(deletedToSync);
      _dirtyElementIds.removeAll(dirtyToSync);
      _strokesDirty = false;
      _dirty = false;
      if (!silent && mounted) {
        setState(() => _saveStatus = syncedOnline ? _SaveStatus.saved : _SaveStatus.offline);
      }
    } catch (e) {
      if (!silent && mounted) {
        setState(() => _saveStatus = _SaveStatus.error);
      }
    }
  }

  Offset _viewportCenterInCanvas() {
    final size = MediaQuery.of(context).size;
    final screenCenter = Offset(size.width / 2, (size.height - 140) / 2);
    final inv = Matrix4.inverted(_transformCtrl.value);
    final canvasPt = MatrixUtils.transformPoint(inv, screenCenter);
    return Offset(
      canvasPt.dx.clamp(80, _board.canvasWidth - 320).toDouble(),
      canvasPt.dy.clamp(80, _board.canvasHeight - 240).toDouble(),
    );
  }

  void _resetView() {
    _transformCtrl.value = Matrix4.identity();
    _syncViewportAndMaybeExpand();
  }

  void _runCanvasSearch(String raw) {
    final q = raw.trim().toLowerCase();
    if (q.isEmpty) {
      setState(() {
        _searchMatchIds = <String>[];
        _searchMatchIndex = 0;
      });
      return;
    }
    final tokens = q.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    final matches = _elements
        .where((e) {
          final txt = e.searchableText();
          return tokens.every(txt.contains);
        })
        .map((e) => e.id)
        .toList();
    setState(() {
      _searchMatchIds = matches;
      _searchMatchIndex = 0;
    });
    if (matches.isNotEmpty) {
      _focusElementById(matches.first);
    }
  }

  void _stepCanvasSearch(int delta) {
    if (_searchMatchIds.isEmpty) return;
    DayFlowFeedback.tap();
    final nextIdx = (_searchMatchIndex + delta) % _searchMatchIds.length;
    setState(() => _searchMatchIndex = nextIdx < 0 ? _searchMatchIds.length - 1 : nextIdx);
    _focusElementById(_searchMatchIds[_searchMatchIndex]);
  }

  void _focusElementById(String id) {
    final idx = _elements.indexWhere((e) => e.id == id);
    if (idx < 0 || !mounted) return;
    final el = _elements[idx];
    final size = MediaQuery.of(context).size;
    final viewW = size.width;
    final viewH = (size.height - 150).clamp(240.0, 2000.0);
    final scale = _currentScale.clamp(0.75, 1.25).toDouble();
    final cx = el.x + el.width / 2;
    final cy = el.y + el.height / 2;
    final tx = viewW / 2 - cx * scale;
    final ty = viewH / 2 - cy * scale;
    final m = Matrix4.identity()
      ..setEntry(0, 0, scale)
      ..setEntry(1, 1, scale)
      ..setEntry(2, 2, scale)
      ..setEntry(0, 3, tx)
      ..setEntry(1, 3, ty);
    _transformCtrl.value = m;
    if (!_viewOnly) {
      setState(() {
        _mode = _CanvasMode.select;
        _selectedIds
          ..clear()
          ..add(el.id);
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncViewportAndMaybeExpand();
    });
  }

  void _syncViewportAndMaybeExpand() {
    if (!mounted) return;
    final size = MediaQuery.of(context).size;
    final viewW = size.width;
    final viewH = (size.height - 110).clamp(200.0, 4000.0);
    final inv = Matrix4.inverted(_transformCtrl.value);
    final tl = MatrixUtils.transformPoint(inv, Offset.zero);
    final br = MatrixUtils.transformPoint(inv, Offset(viewW, viewH));
    final visible = Rect.fromPoints(tl, br);

    var nextW = _board.canvasWidth;
    var nextH = _board.canvasHeight;
    if (visible.right > nextW - _expandThreshold && nextW < _maxCanvasW) {
      nextW = (nextW + _expandStepW).clamp(3200.0, _maxCanvasW).toDouble();
    }
    if (visible.bottom > nextH - _expandThreshold && nextH < _maxCanvasH) {
      nextH = (nextH + _expandStepH).clamp(2400.0, _maxCanvasH).toDouble();
    }
    final expanded = nextW != _board.canvasWidth || nextH != _board.canvasHeight;
    setState(() {
      _visibleCanvasRect = visible;
      _viewportScale = _currentScale;
      if (expanded) {
        _board = _board.copyWith(canvasWidth: nextW, canvasHeight: nextH);
      }
    });
    if (expanded) _scheduleAutosave();
  }

  void _ensureCanvasFits(double maxX, double maxY) {
    var nextW = _board.canvasWidth;
    var nextH = _board.canvasHeight;
    while (maxX + 420 > nextW && nextW < _maxCanvasW) {
      nextW = (nextW + _expandStepW).clamp(3200.0, _maxCanvasW).toDouble();
    }
    while (maxY + 420 > nextH && nextH < _maxCanvasH) {
      nextH = (nextH + _expandStepH).clamp(2400.0, _maxCanvasH).toDouble();
    }
    if (nextW != _board.canvasWidth || nextH != _board.canvasHeight) {
      _board = _board.copyWith(canvasWidth: nextW, canvasHeight: nextH);
    }
  }

  void _fitToContent({bool animate = true}) {
    final size = MediaQuery.of(context).size;
    final viewW = (size.width - (size.width >= 840 && _selectedIds.length == 1 ? 310 : 0)).clamp(240.0, 2400.0);
    final viewH = (size.height - 150).clamp(240.0, 2000.0);
    if (_elements.isEmpty && _strokes.isEmpty) {
      final m = Matrix4.identity();
      m.setEntry(0, 3, -(_board.canvasWidth / 2 - viewW / 2));
      m.setEntry(1, 3, -(_board.canvasHeight / 2 - viewH / 2));
      _transformCtrl.value = m;
      return;
    }
    var minX = double.infinity, minY = double.infinity, maxX = 0.0, maxY = 0.0;
    for (final e in _elements) {
      minX = math.min(minX, e.x);
      minY = math.min(minY, e.y);
      maxX = math.max(maxX, e.x + e.width);
      maxY = math.max(maxY, e.y + e.height);
    }
    for (final s in _strokes) {
      for (final p in s.points) {
        minX = math.min(minX, p.dx);
        minY = math.min(minY, p.dy);
        maxX = math.max(maxX, p.dx);
        maxY = math.max(maxY, p.dy);
      }
    }
    if (!minX.isFinite) return;
    const pad = 60.0;
    final contentW = math.max(240.0, (maxX - minX) + pad * 2);
    final contentH = math.max(240.0, (maxY - minY) + pad * 2);
    final scale = math.min(viewW / contentW, viewH / contentH).clamp(0.35, 1.25).toDouble();
    final tx = (viewW - contentW * scale) / 2 - (minX - pad) * scale;
    final ty = (viewH - contentH * scale) / 2 - (minY - pad) * scale;
    final m = Matrix4.identity();
    m.setEntry(0, 0, scale);
    m.setEntry(1, 1, scale);
    m.setEntry(2, 2, scale);
    m.setEntry(0, 3, tx);
    m.setEntry(1, 3, ty);
    _transformCtrl.value = m;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncViewportAndMaybeExpand();
    });
  }

  int _nextZIndex() => _elements.isEmpty ? 1 : _elements.map((e) => e.zIndex).reduce(math.max) + 1;

  void _insertElement(NoteElement element) {
    _pushUndo(affectedIds: [element.id]);
    setState(() {
      _elements.add(element);
      _dirtyElementIds.add(element.id);
      _ensureCanvasFits(element.x + element.width, element.y + element.height);
      _rebuildSpatialAndNotifiers();
      _selectedIds
        ..clear()
        ..add(element.id);
      _mode = _CanvasMode.select;
    });
    _scheduleAutosave();
  }

  Future<void> _handleAddAction(String action) async {
    final uid = Supabase.instance.client.auth.currentUser?.id;
    if (uid == null) return;
    final now = DateTime.now();
    final center = _viewportCenterInCanvas();

    if (action == 'draw_mode') {
      setState(() {
        _mode = _CanvasMode.draw;
        _selectedIds.clear();
      });
      return;
    }

    if (action == 'text') {
      _insertElement(NoteElement(
        id: newNoteUuid(),
        noteId: _board.id,
        userId: uid,
        type: NoteElementType.text,
        x: center.dx - 130,
        y: center.dy - 90,
        width: 270,
        height: 200,
        zIndex: _nextZIndex(),
        data: const {'heading': '', 'text': '', 'block_type': 'body', 'checklist': <dynamic>[]},
        createdAt: now,
        updatedAt: now,
      ));
      return;
    }

    if (action == 'sticky') {
      _insertElement(NoteElement(
        id: newNoteUuid(),
        noteId: _board.id,
        userId: uid,
        type: NoteElementType.sticky,
        x: center.dx - 105,
        y: center.dy - 105,
        width: 210,
        height: 210,
        zIndex: _nextZIndex(),
        data: {
          'text': '',
          'style': const NoteElementStyle(backgroundColor: 0xFFFFF3B0, textColor: 0xFF1E1B10, cornerRadius: 14).toJson(),
        },
        createdAt: now,
        updatedAt: now,
      ));
      return;
    }

    if (action == 'image_gallery' || action == 'image_camera') {
      await _pickAndInsertImage(source: action == 'image_camera' ? ImageSource.camera : ImageSource.gallery);
      return;
    }

    if (action == 'audio') {
      await _recordAndInsertAudio();
      return;
    }

    if (action == 'table') {
      _insertElement(NoteElement(
        id: newNoteUuid(),
        noteId: _board.id,
        userId: uid,
        type: NoteElementType.table,
        x: center.dx - 175,
        y: center.dy - 110,
        width: 350,
        height: 230,
        zIndex: _nextZIndex(),
        data: {
          'col_width': 110,
          'rows': [
            ['Item', 'Details', 'Status'],
            ['', '', ''],
            ['', '', ''],
          ],
        },
        createdAt: now,
        updatedAt: now,
      ));
      return;
    }

    if (action == 'timer') {
      _insertElement(NoteElement(
        id: newNoteUuid(),
        noteId: _board.id,
        userId: uid,
        type: NoteElementType.timer,
        x: center.dx - 115,
        y: center.dy - 95,
        width: 230,
        height: 185,
        zIndex: _nextZIndex(),
        data: const {
          'mode': 'duration',
          'label': 'Focus Timer',
          'total_seconds': 1500,
          'remaining_seconds': 1500,
          'running': false,
          'end_at': null,
        },
        createdAt: now,
        updatedAt: now,
      ));
      return;
    }

    if (action == 'countdown') {
      final target = DateTime.now().add(const Duration(days: 7));
      _insertElement(NoteElement(
        id: newNoteUuid(),
        noteId: _board.id,
        userId: uid,
        type: NoteElementType.timer,
        x: center.dx - 145,
        y: center.dy - 80,
        width: 290,
        height: 162,
        zIndex: _nextZIndex(),
        data: {
          'mode': 'date_countdown',
          'label': 'Countdown',
          'target_at': target.toUtc().toIso8601String(),
        },
        createdAt: now,
        updatedAt: now,
      ));
      return;
    }

    if (action == 'link' || action == 'youtube') {
      await _promptAndInsertUrl(expectYouTube: action == 'youtube');
    }
  }

  Future<void> _pickAndInsertImage({required ImageSource source, NoteElement? replaceTarget}) async {
    final uid = Supabase.instance.client.auth.currentUser?.id;
    if (uid == null) return;
    try {
      final picked = await _imagePicker.pickImage(source: source, maxWidth: 1920, imageQuality: 85);
      if (picked == null || !mounted) return;
      final file = File(picked.path);
      final ext = picked.path.contains('.') ? picked.path.split('.').last.toLowerCase() : 'jpg';
      final mime = ext == 'png' ? 'image/png' : ext == 'webp' ? 'image/webp' : 'image/jpeg';
      final elementId = replaceTarget?.id ?? newNoteUuid();

      final staged = await NotesRepository.stageAndUploadMedia(
        noteId: _board.id,
        elementId: elementId,
        sourceFile: file,
        assetType: 'image',
        extension: ext,
        mimeType: mime,
      );
      if (!mounted) return;
      final now = DateTime.now();
      final center = _viewportCenterInCanvas();
      final data = <String, dynamic>{
        ...(replaceTarget?.data ?? const <String, dynamic>{}),
        'local_path': staged.localPath,
        'storage_path': staged.storagePath,
        'mime_type': mime,
        'upload_status': staged.uploaded ? 'uploaded' : 'pending',
        'fit': replaceTarget?.data['fit'] ?? 'cover',
        'caption': replaceTarget?.data['caption'] ?? '',
      };

      if (replaceTarget != null) {
        _updateElement(replaceTarget.copyWith(data: data), recordUndo: true);
      } else {
        _insertElement(NoteElement(
          id: elementId,
          noteId: _board.id,
          userId: uid,
          type: NoteElementType.image,
          x: center.dx - 140,
          y: center.dy - 120,
          width: 280,
          height: 240,
          zIndex: _nextZIndex(),
          data: data,
          createdAt: now,
          updatedAt: now,
        ));
      }
      if (!staged.uploaded && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Image saved locally and queued to upload when online.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not access ${source == ImageSource.camera ? 'camera' : 'gallery'}: $e')));
      }
    }
  }

  Future<void> _recordAndInsertAudio({NoteElement? replaceTarget}) async {
    final uid = Supabase.instance.client.auth.currentUser?.id;
    if (uid == null) return;
    final rec = await showModalBottomSheet<({File file, String title, int durationMs})>(
      context: context,
      sheetAnimationStyle: DayFlowMotion.sheetAnimation(context),
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const NoteAudioRecorderSheet(),
    );
    if (rec == null || !mounted) return;
    final elementId = replaceTarget?.id ?? newNoteUuid();
    final staged = await NotesRepository.stageAndUploadMedia(
      noteId: _board.id,
      elementId: elementId,
      sourceFile: rec.file,
      assetType: 'audio',
      extension: 'm4a',
      mimeType: 'audio/mp4',
      durationMs: rec.durationMs,
    );
    if (!mounted) return;
    final now = DateTime.now();
    final center = _viewportCenterInCanvas();
    final data = <String, dynamic>{
      ...(replaceTarget?.data ?? const <String, dynamic>{}),
      'title': rec.title,
      'local_path': staged.localPath,
      'storage_path': staged.storagePath,
      'mime_type': 'audio/mp4',
      'duration_ms': rec.durationMs,
      'recorded_at': now.toUtc().toIso8601String(),
      'upload_status': staged.uploaded ? 'uploaded' : 'pending',
    };
    if (replaceTarget != null) {
      _updateElement(replaceTarget.copyWith(data: data), recordUndo: true);
    } else {
      _insertElement(NoteElement(
        id: elementId,
        noteId: _board.id,
        userId: uid,
        type: NoteElementType.audio,
        x: center.dx - 135,
        y: center.dy - 75,
        width: 270,
        height: 150,
        zIndex: _nextZIndex(),
        data: data,
        createdAt: now,
        updatedAt: now,
      ));
    }
  }

  Future<void> _promptAndInsertUrl({required bool expectYouTube}) async {
    final uid = Supabase.instance.client.auth.currentUser?.id;
    if (uid == null) return;
    final raw = await showModalBottomSheet<String>(
      context: context,
      sheetAnimationStyle: DayFlowMotion.sheetAnimation(context),
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      builder: (_) => _UrlInputSheet(expectYouTube: expectYouTube),
    );
    if (raw == null || raw.isEmpty || !mounted) return;
    final uri = parseSafeHttpUrl(raw);
    if (uri == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Please enter a valid http:// or https:// URL.')));
      return;
    }
    final ytId = extractYouTubeVideoId(raw);
    final isYouTube = ytId != null;
    if (expectYouTube && !isYouTube) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Not a YouTube video/Shorts URL — added as a standard website link instead.')));
    }

    final meta = await NotesRepository.fetchLinkMetadata(uri.toString());
    if (!mounted) return;
    final now = DateTime.now();
    final center = _viewportCenterInCanvas();

    if (isYouTube) {
      _insertElement(NoteElement(
        id: newNoteUuid(),
        noteId: _board.id,
        userId: uid,
        type: NoteElementType.youtube,
        x: center.dx - 165,
        y: center.dy - 115,
        width: 330,
        height: 235,
        zIndex: _nextZIndex(),
        data: {
          'url': uri.toString(),
          'video_id': ytId,
          'title': meta.title ?? 'YouTube Video',
          'thumbnail': meta.imageUrl ?? 'https://img.youtube.com/vi/$ytId/hqdefault.jpg',
        },
        createdAt: now,
        updatedAt: now,
      ));
    } else {
      _insertElement(NoteElement(
        id: newNoteUuid(),
        noteId: _board.id,
        userId: uid,
        type: NoteElementType.link,
        x: center.dx - 145,
        y: center.dy - 90,
        width: 290,
        height: meta.imageUrl != null ? 210 : 108,
        zIndex: _nextZIndex(),
        data: {
          'url': uri.toString(),
          'title': meta.title ?? uri.host,
          'image_url': meta.imageUrl,
        },
        createdAt: now,
        updatedAt: now,
      ));
    }
  }

  void _updateElement(NoteElement updated, {bool recordUndo = false}) {
    if (recordUndo) _pushUndo(affectedIds: [updated.id]);
    final idx = _elements.indexWhere((e) => e.id == updated.id);
    if (idx < 0) return;
    final prev = _elements[idx];
    _elements[idx] = updated;
    _dirtyElementIds.add(updated.id);
    final geometryChanged = prev.x != updated.x || prev.y != updated.y || prev.width != updated.width || prev.height != updated.height || prev.zIndex != updated.zIndex || prev.locked != updated.locked;
    final notifier = _elementNotifiers[updated.id];
    if (!geometryChanged && notifier != null) {
      // Per-card rebuild isolation: zero full-canvas setState() while typing or editing cells!
      notifier.value = updated;
    } else {
      _ensureCanvasFits(updated.x + updated.width, updated.y + updated.height);
      _rebuildSpatialAndNotifiers();
      setState(() {});
    }
    _scheduleAutosave();
  }

  void _deleteSelected() {
    if (_selectedIds.isEmpty) return;
    final doomed = Set<String>.from(_selectedIds);
    _pushUndo(affectedIds: doomed);
    setState(() {
      _deletedElementIds.addAll(doomed);
      _dirtyElementIds.removeAll(doomed);
      _elements.removeWhere((e) => doomed.contains(e.id));
      _selectedIds.clear();
      _rebuildSpatialAndNotifiers();
    });
    _scheduleAutosave();
  }

  void _duplicateElements(Iterable<String> ids) {
    final sources = _elements.where((e) => ids.contains(e.id)).toList();
    if (sources.isEmpty) return;
    _pushUndo();
    final now = DateTime.now();
    final nextSelected = <String>{};
    var z = _nextZIndex();
    setState(() {
      for (final s in sources) {
        final copy = NoteElement(
          id: newNoteUuid(),
          noteId: _board.id,
          userId: s.userId,
          type: s.type,
          x: (s.x + 28).clamp(0, _board.canvasWidth - s.width),
          y: (s.y + 28).clamp(0, _board.canvasHeight - s.height),
          width: s.width,
          height: s.height,
          zIndex: z++,
          locked: false,
          data: Map<String, dynamic>.from(jsonDecode(jsonEncode(s.data)) as Map),
          createdAt: now,
          updatedAt: now,
        );
        _elements.add(copy);
        _dirtyElementIds.add(copy.id);
        nextSelected.add(copy.id);
      }
      _rebuildSpatialAndNotifiers();
      _selectedIds
        ..clear()
        ..addAll(nextSelected);
    });
    _scheduleAutosave();
  }

  void _pasteClipboard() {
    final s = _clipboardElement;
    if (s == null) return;
    _pushUndo();
    final now = DateTime.now();
    final center = _viewportCenterInCanvas();
    final copy = NoteElement(
      id: newNoteUuid(),
      noteId: _board.id,
      userId: s.userId,
      type: s.type,
      x: (center.dx - s.width / 2).clamp(0, _board.canvasWidth - s.width),
      y: (center.dy - s.height / 2).clamp(0, _board.canvasHeight - s.height),
      width: s.width,
      height: s.height,
      zIndex: _nextZIndex(),
      locked: false,
      data: Map<String, dynamic>.from(jsonDecode(jsonEncode(s.data)) as Map),
      createdAt: now,
      updatedAt: now,
    );
    setState(() {
      _elements.add(copy);
      _dirtyElementIds.add(copy.id);
      _rebuildSpatialAndNotifiers();
      _selectedIds
        ..clear()
        ..add(copy.id);
    });
    _scheduleAutosave();
  }

  void _toggleGroupSelected() {
    if (_selectedIds.length < 2) return;
    _pushUndo();
    final selectedEls = _elements.where((e) => _selectedIds.contains(e.id)).toList();
    final shared = selectedEls.first.groupId;
    final allSameGroup = shared != null && selectedEls.every((e) => e.groupId == shared);
    final nextGroupId = allSameGroup ? null : newNoteUuid();
    setState(() {
      for (var i = 0; i < _elements.length; i++) {
        if (_selectedIds.contains(_elements[i].id)) {
          _elements[i] = allSameGroup ? _elements[i].copyWith(clearGroup: true) : _elements[i].copyWith(groupId: nextGroupId);
        }
      }
    });
    _scheduleAutosave();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(allSameGroup ? 'Elements ungrouped.' : 'Grouped ${_selectedIds.length} elements together.')));
  }

  void _selectElement(NoteElement el) {
    if (_viewOnly) return;
    if (!_selectedIds.contains(el.id)) {
      FocusScope.of(context).unfocus();
    }
    setState(() {
      if (_multiSelectMode) {
        if (_selectedIds.contains(el.id)) {
          _selectedIds.remove(el.id);
        } else {
          _selectedIds.add(el.id);
        }
      } else {
        _selectedIds.clear();
        if (el.groupId != null) {
          for (final other in _elements.where((e) => e.groupId == el.groupId)) {
            _selectedIds.add(other.id);
          }
        } else {
          _selectedIds.add(el.id);
        }
      }
    });
  }

  void _commitDragDelta(Offset deltaCanvas) {
    final movingIds = _selectedIds;
    if (movingIds.isEmpty || deltaCanvas == Offset.zero) return;
    setState(() {
      for (var i = 0; i < _elements.length; i++) {
        final el = _elements[i];
        if (!movingIds.contains(el.id) || el.locked) continue;
        var nx = (el.x + deltaCanvas.dx).clamp(0.0, _maxCanvasW - el.width);
        var ny = (el.y + deltaCanvas.dy).clamp(0.0, _maxCanvasH - el.height);
        _ensureCanvasFits(nx + el.width, ny + el.height);
        if (_snapToGrid) {
          nx = (nx / 20).round() * 20.0;
          ny = (ny / 20).round() * 20.0;
        }
        if (movingIds.length == 1) {
          for (final other in _elements) {
            if (other.id == el.id) continue;
            if ((nx - other.x).abs() < 8) nx = other.x;
            if ((ny - other.y).abs() < 8) ny = other.y;
          }
        }
        _elements[i] = el.copyWith(x: nx, y: ny);
        _dirtyElementIds.add(el.id);
      }
      _rebuildSpatialAndNotifiers();
    });
    _scheduleAutosave();
  }

  void _bringToFront(NoteElement el) {
    _updateElement(el.copyWith(zIndex: _nextZIndex()), recordUndo: true);
    setState(() => _elements.sort((a, b) => a.zIndex.compareTo(b.zIndex)));
  }

  void _sendToBack(NoteElement el) {
    final minZ = _elements.isEmpty ? 0 : _elements.map((e) => e.zIndex).reduce(math.min) - 1;
    _updateElement(el.copyWith(zIndex: minZ), recordUndo: true);
    setState(() => _elements.sort((a, b) => a.zIndex.compareTo(b.zIndex)));
  }

  void _openPropertiesSheet(NoteElement el) {
    showModalBottomSheet<void>(
      context: context,
      sheetAnimationStyle: DayFlowMotion.sheetAnimation(context),
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) {
          final current = _elements.firstWhere((e) => e.id == el.id, orElse: () => el);
          return ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * .78),
            child: NoteElementPropertiesPanel(
              element: current,
              onUpdate: (updated) {
                _updateElement(updated);
                setModal(() {});
              },
              onDuplicate: () {
                Navigator.pop(ctx);
                _duplicateElements([current.id]);
              },
              onCopy: () {
                _clipboardElement = current;
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied to clipboard.')));
              },
              onDelete: () {
                Navigator.pop(ctx);
                _deleteSelected();
              },
              onBringFront: () => _bringToFront(current),
              onSendBack: () => _sendToBack(current),
              onReplaceMedia: current.type == NoteElementType.image
                  ? () {
                      Navigator.pop(ctx);
                      _pickAndInsertImage(source: ImageSource.gallery, replaceTarget: current);
                    }
                  : current.type == NoteElementType.audio
                      ? () {
                          Navigator.pop(ctx);
                          _recordAndInsertAudio(replaceTarget: current);
                        }
                      : null,
            ),
          );
        },
      ),
    );
  }

  Future<void> _openBoardSettings() async {
    final updated = await showModalBottomSheet<NoteBoard>(
      context: context,
      sheetAnimationStyle: DayFlowMotion.sheetAnimation(context),
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      builder: (_) => _WorkspaceSettingsSheet(board: _board),
    );
    if (updated != null && mounted) {
      setState(() => _board = updated);
      _scheduleAutosave();
    }
  }

  Future<void> _openCanvasMenuSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      sheetAnimationStyle: DayFlowMotion.sheetAnimation(context),
      showDragHandle: true,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) {
          final scheme = Theme.of(ctx).colorScheme;
          final outline = scheme.onSurface.withValues(alpha: .10);
          Widget quickTile(IconData icon, String label, Color color, VoidCallback onTap) => Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(18),
                  onTap: () {
                    Navigator.pop(ctx);
                    onTap();
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
                    decoration: BoxDecoration(
                      color: scheme.surface,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: outline),
                    ),
                    child: Column(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(color: color.withValues(alpha: .15), borderRadius: BorderRadius.circular(12)),
                          child: Icon(icon, color: color, size: 20),
                        ),
                        const SizedBox(height: 8),
                        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
                      ],
                    ),
                  ),
                ),
              );

          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Canvas tools', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, letterSpacing: -.3)),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      quickTile(Icons.fit_screen_rounded, 'Fit content', scheme.primary, _fitToContent),
                      const SizedBox(width: 10),
                      quickTile(Icons.center_focus_strong_rounded, 'Reset 100%', scheme.secondary, _resetView),
                      const SizedBox(width: 10),
                      quickTile(Icons.tune_rounded, 'Settings', Colors.orange, _openBoardSettings),
                    ],
                  ),
                  if (_clipboardElement != null) ...[
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          _pasteClipboard();
                        },
                        icon: const Icon(Icons.content_paste_rounded, size: 18),
                        label: const Text('Paste copied element'),
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Container(
                    decoration: BoxDecoration(
                      color: scheme.surface,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: outline),
                    ),
                    child: Column(
                      children: [
                        SwitchListTile(
                          secondary: Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(color: Colors.amber.withValues(alpha: .16), borderRadius: BorderRadius.circular(11)),
                            child: Icon(_viewOnly ? Icons.visibility_rounded : Icons.visibility_outlined, color: Colors.amber.shade700, size: 19),
                          ),
                          value: _viewOnly,
                          title: const Text('View-only mode', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                          subtitle: Text('Prevent accidental edits, moves, or drawing', style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: .58))),
                          onChanged: (v) {
                            setModal(() {});
                            _setViewOnly(v);
                          },
                        ),
                        Divider(height: 1, indent: 64, color: outline),
                        SwitchListTile(
                          secondary: Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(color: scheme.primary.withValues(alpha: .14), borderRadius: BorderRadius.circular(11)),
                            child: Icon(Icons.grid_4x4_rounded, color: scheme.primary, size: 19),
                          ),
                          value: _snapToGrid,
                          title: const Text('Snap to grid', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                          subtitle: Text('Align elements cleanly to 20px steps', style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: .6))),
                          onChanged: (v) {
                            setState(() => _snapToGrid = v);
                            setModal(() {});
                          },
                        ),
                        Divider(height: 1, indent: 68, color: outline),
                        SwitchListTile(
                          secondary: Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(color: scheme.secondary.withValues(alpha: .14), borderRadius: BorderRadius.circular(11)),
                            child: Icon(Icons.select_all_rounded, color: scheme.secondary, size: 19),
                          ),
                          value: _multiSelectMode,
                          title: const Text('Multi-select mode', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                          subtitle: Text('Tap multiple elements to move or group', style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: .6))),
                          onChanged: (v) {
                            setState(() => _multiSelectMode = v);
                            setModal(() {});
                          },
                        ),
                      ],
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

  void _eraseAt(Offset pt) {
    final before = _strokes.length;
    _strokes.removeWhere((s) => s.points.any((p) => (p - pt).distance <= math.max(18.0, _drawWidth * 2.5)));
    if (_strokes.length != before) {
      _strokesDirty = true;
      setState(() {});
      _scheduleAutosave();
    }
  }

  Widget _buildSaveBadge() {
    final (icon, label, color) = switch (_saveStatus) {
      _SaveStatus.saved => (Icons.cloud_done_outlined, 'Saved', Theme.of(context).colorScheme.secondary),
      _SaveStatus.saving => (Icons.sync_rounded, 'Saving…', Theme.of(context).colorScheme.primary),
      _SaveStatus.offline => (Icons.cloud_off_outlined, 'Offline', Colors.orange),
      _SaveStatus.error => (Icons.error_outline_rounded, 'Retry', Theme.of(context).colorScheme.error),
    };
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: () => unawaited(_persistNow()),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(color: color.withValues(alpha: .14), borderRadius: BorderRadius.circular(999)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 4),
            Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: color)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final wide = MediaQuery.of(context).size.width >= 840;
    final canvasBg = _board.canvasBackground != null ? Color(_board.canvasBackground!) : theme.scaffoldBackgroundColor;
    final singleSelected = _selectedIds.length == 1
        ? (_elements.any((e) => e.id == _selectedIds.first) ? _elements.firstWhere((e) => e.id == _selectedIds.first) : null)
        : null;

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop && _dirty) unawaited(_persistNow(silent: true));
      },
      child: Scaffold(
        appBar: AppBar(
          titleSpacing: 4,
          title: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: _viewOnly ? null : _openBoardSettings,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_board.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w900)),
                  Text('${_board.folder} • ${_elements.length} items', style: TextStyle(fontSize: 11, color: scheme.onSurface.withValues(alpha: .6))),
                ],
              ),
            ),
          ),
          actions: [
            if (_viewOnly)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: () => _setViewOnly(false),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: Colors.amber.withValues(alpha: .16),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: Colors.amber.withValues(alpha: .35)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.visibility_rounded, size: 14, color: Colors.amber.shade700),
                        const SizedBox(width: 4),
                        Text('View only', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Colors.amber.shade700)),
                      ],
                    ),
                  ),
                ),
              )
            else ...[
              _buildSaveBadge(),
              IconButton(tooltip: 'Undo', onPressed: _undoStack.isEmpty ? null : _undo, icon: const Icon(Icons.undo_rounded, size: 20)),
              IconButton(tooltip: 'Redo', onPressed: _redoStack.isEmpty ? null : _redo, icon: const Icon(Icons.redo_rounded, size: 20)),
              IconButton(
                tooltip: 'View-only mode',
                onPressed: () => _setViewOnly(true),
                icon: const Icon(Icons.visibility_outlined, size: 20),
              ),
            ],
            IconButton(
              tooltip: 'Search inside note',
              onPressed: () {
                DayFlowFeedback.tap();
                setState(() {
                  _showCanvasSearch = !_showCanvasSearch;
                  if (!_showCanvasSearch) {
                    _canvasSearchCtrl.clear();
                    _searchMatchIds = <String>[];
                    _searchMatchIndex = 0;
                  }
                });
              },
              icon: Icon(_showCanvasSearch ? Icons.search_off_rounded : Icons.search_rounded, size: 20),
            ),
            IconButton(
              tooltip: 'Canvas tools & settings',
              onPressed: _openCanvasMenuSheet,
              icon: const Icon(Icons.more_horiz_rounded),
            ),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : Row(
                children: [
                  Expanded(
                    child: Stack(
                      children: [
                        // Main bounded pannable & zoomable visual canvas
                        InteractiveViewer(
                          transformationController: _transformCtrl,
                          constrained: false,
                          panEnabled: _mode != _CanvasMode.draw && !_draggingElement,
                          scaleEnabled: _mode != _CanvasMode.draw && !_draggingElement,
                          minScale: 0.15,
                          maxScale: 3.0,
                          boundaryMargin: const EdgeInsets.all(320),
                          onInteractionEnd: (_) => _syncViewportAndMaybeExpand(),
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _mode == _CanvasMode.draw
                                ? null
                                : () {
                                    FocusScope.of(context).unfocus();
                                    setState(() => _selectedIds.clear());
                                  },
                            child: Container(
                              width: _board.canvasWidth,
                              height: _board.canvasHeight,
                              color: canvasBg,
                              child: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  // Optional viewport-culled background grid (no giant offscreen RepaintBoundary texture!)
                                  if (_board.canvasGrid != 'none')
                                    Positioned.fill(
                                      child: CustomPaint(
                                        painter: _CanvasGridPainter(
                                          style: _board.canvasGrid,
                                          color: noteOnColor(canvasBg).withValues(alpha: .11),
                                        ),
                                      ),
                                    ),
                                  // Independent elements via 1000x1000 Spatial Grid Index (O(visible cells) culling)
                                  for (final el in _visibleElementsForBuild())
                                    Positioned(
                                      key: ValueKey(el.id),
                                      left: el.x,
                                      top: el.y,
                                      child: _buildCanvasElement(el),
                                    ),
                                  // Vector handwriting & drawing layer (lightweight without 200MB offscreen texture)
                                  Positioned.fill(
                                    child: IgnorePointer(
                                      ignoring: _mode != _CanvasMode.draw,
                                      child: GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onPanStart: (d) {
                                          if (_showDrawControls || _drawSubPanel != null) {
                                            setState(() {
                                              _showDrawControls = false;
                                              _drawSubPanel = null;
                                            });
                                          }
                                          if (_drawTool == 'eraser') {
                                            _pushUndo(affectedIds: const [], includeStrokes: true);
                                            _strokesDirty = true;
                                            _eraseAt(d.localPosition);
                                          } else {
                                            _pushUndo(affectedIds: const [], includeStrokes: true);
                                            setState(() {
                                              _activeStroke = NoteStroke(
                                                id: newNoteUuid(),
                                                tool: _drawTool,
                                                color: _drawColor,
                                                width: _drawTool == 'highlighter' ? _drawWidth * 2.6 : _drawWidth,
                                                opacity: _drawOpacity,
                                                points: [d.localPosition],
                                              );
                                            });
                                          }
                                        },
                                        onPanUpdate: (d) {
                                          if (_drawTool == 'eraser') {
                                            _eraseAt(d.localPosition);
                                          } else if (_activeStroke != null) {
                                            setState(() {
                                              _activeStroke = NoteStroke(
                                                id: _activeStroke!.id,
                                                tool: _activeStroke!.tool,
                                                color: _activeStroke!.color,
                                                width: _activeStroke!.width,
                                                opacity: _activeStroke!.opacity,
                                                points: [..._activeStroke!.points, d.localPosition],
                                              );
                                            });
                                          }
                                        },
                                        onPanEnd: (_) {
                                          if (_activeStroke != null) {
                                            setState(() {
                                              _strokes.add(_activeStroke!);
                                              _activeStroke = null;
                                              _strokesDirty = true;
                                            });
                                            _scheduleAutosave();
                                          }
                                        },
                                        child: CustomPaint(
                                          painter: NoteDrawingPainter(strokes: _strokes, activeStroke: _activeStroke),
                                          size: Size(_board.canvasWidth, _board.canvasHeight),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        // Screen-space Figma-style Selection Overlay ABOVE InteractiveViewer:
                        // Zero Gesture Arena conflict, constant handle size at any zoom, 0ms raw Listener drag & resize!
                        if (!_viewOnly && _mode == _CanvasMode.select && singleSelected != null)
                          Positioned.fill(
                            child: _buildScreenSpaceSelectionOverlay(singleSelected, wide),
                          ),
                        // Floating In-Canvas Search Bar (searches every element on this board & jumps to matches!)
                        Positioned(
                          top: 12,
                          left: 14,
                          right: 14,
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 190),
                            switchInCurve: Curves.easeOutCubic,
                            switchOutCurve: Curves.easeInCubic,
                            transitionBuilder: (child, anim) => FadeTransition(
                              opacity: anim,
                              child: SlideTransition(
                                position: Tween<Offset>(begin: const Offset(0, -0.18), end: Offset.zero).animate(anim),
                                child: child,
                              ),
                            ),
                            child: !_showCanvasSearch
                                ? const SizedBox.shrink()
                                : Center(
                                    key: const ValueKey<String>('canvas_search_bar'),
                              child: Material(
                                elevation: 8,
                                color: scheme.surface,
                                borderRadius: BorderRadius.circular(20),
                                child: Container(
                                  constraints: const BoxConstraints(maxWidth: 420),
                                  padding: const EdgeInsets.fromLTRB(12, 4, 6, 4),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(20),
                                    border: Border.all(color: scheme.primary.withValues(alpha: .30)),
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(Icons.search_rounded, size: 19, color: scheme.primary),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: TextField(
                                          controller: _canvasSearchCtrl,
                                          autofocus: widget.initialSearchQuery == null,
                                          onChanged: _runCanvasSearch,
                                          onSubmitted: (_) => _stepCanvasSearch(1),
                                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                                          decoration: const InputDecoration(
                                            hintText: 'Find text, table, link, timer…',
                                            isDense: true,
                                            filled: false,
                                            border: InputBorder.none,
                                            enabledBorder: InputBorder.none,
                                            focusedBorder: InputBorder.none,
                                          ),
                                        ),
                                      ),
                                      if (_canvasSearchCtrl.text.trim().isNotEmpty)
                                        Padding(
                                          padding: const EdgeInsets.symmetric(horizontal: 6),
                                          child: Text(
                                            _searchMatchIds.isEmpty ? '0/0' : '${_searchMatchIndex + 1}/${_searchMatchIds.length}',
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w800,
                                              color: _searchMatchIds.isEmpty ? scheme.error : scheme.primary,
                                            ),
                                          ),
                                        ),
                                      if (_searchMatchIds.length > 1) ...[
                                        IconButton(
                                          visualDensity: VisualDensity.compact,
                                          tooltip: 'Previous match',
                                          onPressed: () => _stepCanvasSearch(-1),
                                          icon: const Icon(Icons.keyboard_arrow_up_rounded, size: 20),
                                        ),
                                        IconButton(
                                          visualDensity: VisualDensity.compact,
                                          tooltip: 'Next match',
                                          onPressed: () => _stepCanvasSearch(1),
                                          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 20),
                                        ),
                                      ],
                                      IconButton(
                                        visualDensity: VisualDensity.compact,
                                        tooltip: 'Close search',
                                        onPressed: () => setState(() {
                                          _showCanvasSearch = false;
                                          _canvasSearchCtrl.clear();
                                          _searchMatchIds = <String>[];
                                          _searchMatchIndex = 0;
                                        }),
                                        icon: const Icon(Icons.close_rounded, size: 18),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        // Collapsible Pen Controls (hidden automatically when drawing, toggled by bottom Pen button)
                        Positioned(
                          bottom: 78,
                          left: 14,
                          right: 14,
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 210),
                            switchInCurve: Curves.easeOutCubic,
                            switchOutCurve: Curves.easeInCubic,
                            transitionBuilder: (child, anim) => FadeTransition(
                              opacity: anim,
                              child: SlideTransition(
                                position: Tween<Offset>(begin: const Offset(0, 0.22), end: Offset.zero).animate(anim),
                                child: child,
                              ),
                            ),
                            child: (_mode == _CanvasMode.draw && _showDrawControls)
                                ? Center(key: const ValueKey('pen_studio'), child: _buildDrawingToolbar())
                                : const SizedBox.shrink(),
                          ),
                        ),
                        // Contextual multi-select action bar
                        Positioned(
                          top: 12,
                          left: 14,
                          right: 14,
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 190),
                            switchInCurve: Curves.easeOutCubic,
                            switchOutCurve: Curves.easeInCubic,
                            transitionBuilder: (child, anim) => FadeTransition(
                              opacity: anim,
                              child: ScaleTransition(
                                scale: Tween<double>(begin: 0.92, end: 1.0).animate(anim),
                                child: child,
                              ),
                            ),
                            child: _selectedIds.length <= 1
                                ? const SizedBox.shrink()
                                : Center(
                                    key: const ValueKey('multi_select_bar'),
                              child: Material(
                                elevation: 4,
                                color: scheme.surface,
                                borderRadius: BorderRadius.circular(999),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                  child: Wrap(
                                    spacing: 6,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      Text('${_selectedIds.length} selected', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
                                      TextButton.icon(onPressed: _toggleGroupSelected, icon: const Icon(Icons.workspaces_outlined, size: 17), label: const Text('Group')),
                                      TextButton.icon(onPressed: () => _duplicateElements(_selectedIds), icon: const Icon(Icons.copy_rounded, size: 17), label: const Text('Duplicate')),
                                      IconButton(onPressed: _deleteSelected, icon: Icon(Icons.delete_outline_rounded, color: scheme.error, size: 20)),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        // Floating bottom workspace dock
                        Positioned(
                          left: 14,
                          right: 14,
                          bottom: 14,
                          child: Center(child: _buildBottomDock(singleSelected, wide)),
                        ),
                      ],
                    ),
                  ),
                  // Responsive side properties panel on tablets / wide screens
                  if (wide && singleSelected != null)
                    Container(
                      width: 310,
                      decoration: BoxDecoration(
                        color: scheme.surface,
                        border: Border(left: BorderSide(color: scheme.onSurface.withValues(alpha: .10))),
                      ),
                      child: NoteElementPropertiesPanel(
                        element: singleSelected,
                        inBottomSheet: false,
                        onUpdate: _updateElement,
                        onDuplicate: () => _duplicateElements([singleSelected.id]),
                        onCopy: () {
                          _clipboardElement = singleSelected;
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied to clipboard.')));
                        },
                        onDelete: _deleteSelected,
                        onBringFront: () => _bringToFront(singleSelected),
                        onSendBack: () => _sendToBack(singleSelected),
                        onReplaceMedia: singleSelected.type == NoteElementType.image
                            ? () => _pickAndInsertImage(source: ImageSource.gallery, replaceTarget: singleSelected)
                            : singleSelected.type == NoteElementType.audio
                                ? () => _recordAndInsertAudio(replaceTarget: singleSelected)
                                : null,
                      ),
                    ),
                ],
              ),
      ),
    );
  }

  List<NoteElement> _visibleElementsForBuild() {
    if (_visibleCanvasRect == null || _elements.length <= 24) {
      return _elements;
    }
    final queryRect = _visibleCanvasRect!.inflate(900);
    final ids = _spatialIndex.queryIds(queryRect);
    ids.addAll(_selectedIds);
    return _elements
        .where((e) => ids.contains(e.id) || e.type == NoteElementType.timer || e.type == NoteElementType.audio)
        .toList(growable: false);
  }

  Widget _buildCanvasElement(NoteElement el) {
    final isSelected = _selectedIds.contains(el.id);
    final isResizingThis = _resizingElementId == el.id;
    final simplifiedLod = _viewportScale < 0.36 && !isSelected && !isResizingThis;
    final notifier = _notifierFor(el);

    Widget buildCard(NoteElement activeEl) => GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: (_viewOnly || _mode == _CanvasMode.draw) ? null : () => _selectElement(activeEl),
          onLongPress: (_viewOnly || _mode == _CanvasMode.draw) ? null : () => _openCardLongPressMenu(activeEl),
          child: NoteElementCard(
            element: _viewOnly ? activeEl.copyWith(locked: true) : activeEl,
            selected: !_viewOnly && isSelected,
            previewMode: isResizingThis,
            simplifiedLod: simplifiedLod,
            viewOnly: _viewOnly,
            onSelect: () => _selectElement(activeEl),
            onChanged: _updateElement,
            onOpenImageFullScreen: activeEl.type == NoteElementType.image
                ? () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => NoteFullScreenImageViewer(
                          localPath: activeEl.data['local_path']?.toString(),
                          storagePath: activeEl.data['storage_path']?.toString(),
                          caption: '${activeEl.data['caption'] ?? ''}',
                        ),
                      ),
                    )
                : null,
            onReplaceImage: activeEl.type == NoteElementType.image ? () => _pickAndInsertImage(source: ImageSource.gallery, replaceTarget: activeEl) : null,
            onReplaceAudio: activeEl.type == NoteElementType.audio ? () => _recordAndInsertAudio(replaceTarget: activeEl) : null,
          ),
        );

    final Widget resizable = ValueListenableBuilder<NoteElement>(
      valueListenable: notifier,
      builder: (_, latestEl, __) => ValueListenableBuilder<Size?>(
        valueListenable: _liveResizeSize,
        builder: (_, liveSize, __) {
          final active = (isResizingThis && liveSize != null)
              ? latestEl.copyWith(width: liveSize.width, height: liveSize.height)
              : latestEl;
          return buildCard(active);
        },
      ),
    );

    return ValueListenableBuilder<Offset>(
      valueListenable: _liveDragDelta,
      child: resizable,
      builder: (_, delta, child) => (isSelected && !el.locked && delta != Offset.zero)
          ? Transform.translate(offset: delta, child: child)
          : child!,
    );
  }

  /// Figma-style screen-space selection overlay rendered ABOVE InteractiveViewer.
  /// Handles stay constant size at any zoom level and use raw Listener events (0ms latency, zero Gesture Arena fighting).
  Widget _buildScreenSpaceSelectionOverlay(NoteElement el, bool wide) {
    final scheme = Theme.of(context).colorScheme;
    final isResizingThis = _resizingElementId == el.id;

    void startMove(PointerDownEvent e) {
      FocusScope.of(context).unfocus();
      _pushUndo();
      _dragStartGlobal = e.position;
      _liveDragDelta.value = Offset.zero;
      if (!_draggingElement) setState(() => _draggingElement = true);
    }

    void moveUpdate(PointerMoveEvent e) {
      final start = _dragStartGlobal;
      if (start == null) return;
      _liveDragDelta.value = (e.position - start) / _currentScale;
    }

    void endMove({required bool commit}) {
      final delta = _liveDragDelta.value;
      _dragStartGlobal = null;
      _liveDragDelta.value = Offset.zero;
      if (commit && delta != Offset.zero) {
        _commitDragDelta(delta);
      }
      if (_draggingElement) setState(() => _draggingElement = false);
    }

    void startResize(PointerDownEvent e) {
      FocusScope.of(context).unfocus();
      _pushUndo();
      _resizeStartGlobal = e.position;
      _resizeStartW = el.width;
      _resizeStartH = el.height;
      _liveResizeSize.value = Size(el.width, el.height);
      setState(() {
        _draggingElement = true;
        _resizingElementId = el.id;
      });
    }

    void resizeUpdate(PointerMoveEvent e, {required bool resizeW, required bool resizeH}) {
      final start = _resizeStartGlobal;
      if (start == null) return;
      final delta = (e.position - start) / _currentScale;
      final minH = el.type == NoteElementType.text ? 54.0 : 80.0;
      final nextW = resizeW ? (_resizeStartW + delta.dx).clamp(110.0, 1200.0).toDouble() : _resizeStartW;
      final nextH = resizeH ? (_resizeStartH + delta.dy).clamp(minH, 1200.0).toDouble() : _resizeStartH;
      _liveResizeSize.value = Size(nextW, nextH);
    }

    void endResize({required bool save}) {
      final finalSize = _liveResizeSize.value;
      _resizeStartGlobal = null;
      _liveResizeSize.value = null;
      if (save && finalSize != null) {
        final idx = _elements.indexWhere((item) => item.id == el.id);
        if (idx != -1) {
          _elements[idx] = _elements[idx].copyWith(width: finalSize.width, height: finalSize.height);
          _dirtyElementIds.add(el.id);
          _ensureCanvasFits(_elements[idx].x + finalSize.width, _elements[idx].y + finalSize.height);
          _rebuildSpatialAndNotifiers();
        }
      }
      if (_draggingElement || _resizingElementId != null) {
        setState(() {
          _draggingElement = false;
          _resizingElementId = null;
        });
      }
      if (save && finalSize != null) _scheduleAutosave();
    }

    return LayoutBuilder(
      builder: (ctx, constraints) => AnimatedBuilder(
        animation: _overlayListenable,
        builder: (ctx, _) {
          final m = _transformCtrl.value;
          final s = m.storage[0].clamp(0.15, 3.0).toDouble();
          final drag = _liveDragDelta.value;
          final liveSize = isResizingThis ? _liveResizeSize.value : null;
          final cw = liveSize?.width ?? el.width;
          final ch = liveSize?.height ?? el.height;

          final topLeft = MatrixUtils.transformPoint(m, Offset(el.x + drag.dx, el.y + drag.dy));
          final screenLeft = topLeft.dx;
          final screenTop = topLeft.dy;
          final screenW = cw * s;
          final screenH = ch * s;

          final barLeft = screenLeft.clamp(8.0, math.max(8.0, constraints.maxWidth - 210.0)).toDouble();
          final barTop = (screenTop - 44.0).clamp(8.0, math.max(8.0, constraints.maxHeight - 110.0)).toDouble();

          return Stack(
            clipBehavior: Clip.none,
            children: [
              // Crisp screen-space selection outline (IgnorePointer so taps pass straight through to the element)
              Positioned(
                key: const ValueKey('sel_frame'),
                left: screenLeft - 1,
                top: screenTop - 1,
                width: screenW + 2,
                height: screenH + 2,
                child: IgnorePointer(
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular((el.style.cornerRadius * s).clamp(0.0, 24.0)),
                      border: Border.all(
                        color: el.locked ? Colors.orange : scheme.primary,
                        width: isResizingThis ? 2.2 : 1.6,
                      ),
                    ),
                  ),
                ),
              ),
              // Top Floating Action Pill: [Move] [Style] [Duplicate] [Delete] OR Live Size Badge when resizing
              Positioned(
                key: const ValueKey('sel_top_bar'),
                left: barLeft,
                top: barTop,
                child: el.locked
                    ? Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(color: Colors.orange, borderRadius: BorderRadius.circular(999)),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.lock_rounded, size: 13, color: Colors.white),
                            SizedBox(width: 4),
                            Text('Locked', style: TextStyle(fontSize: 11, color: Colors.white, fontWeight: FontWeight.w800)),
                          ],
                        ),
                      )
                    : isResizingThis
                        ? Container(
                            height: 30,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            decoration: BoxDecoration(
                              color: scheme.primary,
                              borderRadius: BorderRadius.circular(999),
                              boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .28), blurRadius: 10, offset: const Offset(0, 3))],
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.aspect_ratio_rounded, size: 14, color: noteOnColor(scheme.primary)),
                                const SizedBox(width: 6),
                                Text('${cw.round()} × ${ch.round()}', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900, color: noteOnColor(scheme.primary))),
                              ],
                            ),
                          )
                        : Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Listener(
                                key: const ValueKey('sel_move_handle'),
                                behavior: HitTestBehavior.opaque,
                                onPointerDown: startMove,
                                onPointerMove: moveUpdate,
                                onPointerUp: (_) => endMove(commit: true),
                                onPointerCancel: (_) => endMove(commit: false),
                                child: Container(
                                  height: 36,
                                  padding: const EdgeInsets.symmetric(horizontal: 14),
                                  decoration: BoxDecoration(
                                    color: scheme.primary,
                                    borderRadius: BorderRadius.circular(999),
                                    boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .28), blurRadius: 10, offset: const Offset(0, 3))],
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.open_with_rounded, size: 15, color: noteOnColor(scheme.primary)),
                                      const SizedBox(width: 6),
                                      Text('Move', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: noteOnColor(scheme.primary))),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Container(
                                height: 36,
                                padding: const EdgeInsets.symmetric(horizontal: 4),
                                decoration: BoxDecoration(
                                  color: scheme.surface,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(color: scheme.onSurface.withValues(alpha: .12)),
                                  boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .22), blurRadius: 10, offset: const Offset(0, 3))],
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (!wide)
                                      _overlayIconBtn(Icons.tune_rounded, scheme.onSurface, () => _openPropertiesSheet(el)),
                                    _overlayIconBtn(Icons.copy_rounded, scheme.onSurface, () => _duplicateElements([el.id])),
                                    _overlayIconBtn(Icons.delete_outline_rounded, scheme.error, _deleteSelected),
                                  ],
                                ),
                              ),
                            ],
                          ),
              ),
              // Right-edge horizontal resize pill handle
              if (!el.locked)
                Positioned(
                  key: const ValueKey('sel_resize_right'),
                  left: screenLeft + screenW - 14,
                  top: screenTop + (screenH / 2) - 22,
                  child: Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: startResize,
                    onPointerMove: (e) => resizeUpdate(e, resizeW: true, resizeH: false),
                    onPointerUp: (_) => endResize(save: true),
                    onPointerCancel: (_) => endResize(save: false),
                    child: SizedBox(
                      width: 28,
                      height: 44,
                      child: Center(
                        child: Container(
                          width: 6,
                          height: 26,
                          decoration: BoxDecoration(
                            color: scheme.primary,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: Colors.white, width: 1.5),
                            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .25), blurRadius: 6)],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              // Bottom-edge vertical resize pill handle
              if (!el.locked)
                Positioned(
                  key: const ValueKey('sel_resize_bottom'),
                  left: screenLeft + (screenW / 2) - 22,
                  top: screenTop + screenH - 14,
                  child: Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: startResize,
                    onPointerMove: (e) => resizeUpdate(e, resizeW: false, resizeH: true),
                    onPointerUp: (_) => endResize(save: true),
                    onPointerCancel: (_) => endResize(save: false),
                    child: SizedBox(
                      width: 44,
                      height: 28,
                      child: Center(
                        child: Container(
                          width: 26,
                          height: 6,
                          decoration: BoxDecoration(
                            color: scheme.primary,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: Colors.white, width: 1.5),
                            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .25), blurRadius: 6)],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              // Bottom-right corner 2D resize handle (constant 40x40 touch target at any zoom!)
              if (!el.locked)
                Positioned(
                  key: const ValueKey('sel_resize_corner'),
                  left: screenLeft + screenW - 20,
                  top: screenTop + screenH - 20,
                  child: Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: startResize,
                    onPointerMove: (e) => resizeUpdate(e, resizeW: true, resizeH: true),
                    onPointerUp: (_) => endResize(save: true),
                    onPointerCancel: (_) => endResize(save: false),
                    child: SizedBox(
                      width: 40,
                      height: 40,
                      child: Center(
                        child: Container(
                          width: isResizingThis ? 32 : 28,
                          height: isResizingThis ? 32 : 28,
                          decoration: BoxDecoration(
                            color: scheme.primary,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 2.2),
                            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .32), blurRadius: 10)],
                          ),
                          child: Icon(Icons.open_in_full_rounded, size: 14, color: noteOnColor(scheme.primary)),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _overlayIconBtn(IconData icon, Color color, VoidCallback onTap) => InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Icon(icon, size: 17, color: color),
        ),
      );

  Future<void> _openCardLongPressMenu(NoteElement el) async {
    HapticFeedback.mediumImpact();
    FocusScope.of(context).unfocus();
    setState(() {
      _mode = _CanvasMode.select;
      _showDrawControls = false;
      _drawSubPanel = null;
      _selectedIds
        ..clear()
        ..add(el.id);
    });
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
        Widget actionRow(IconData icon, String title, String sub, Color color, VoidCallback onTap) => ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              leading: Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(color: color.withValues(alpha: .14), borderRadius: BorderRadius.circular(12)),
                child: Icon(icon, color: color, size: 19),
              ),
              title: Text(title, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5, color: color == scheme.error ? scheme.error : null)),
              subtitle: Text(sub, style: TextStyle(fontSize: 12, color: scheme.onSurface.withValues(alpha: .58))),
              trailing: Icon(Icons.chevron_right_rounded, size: 20, color: scheme.onSurface.withValues(alpha: .35)),
              onTap: () {
                Navigator.pop(ctx);
                onTap();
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
                      child: Icon(el.type.icon, color: scheme.primary, size: 21),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(el.type.label, style: const TextStyle(fontSize: 17.5, fontWeight: FontWeight.w900)),
                          Text('${el.width.round()} × ${el.height.round()} px', style: TextStyle(fontSize: 12, color: scheme.onSurface.withValues(alpha: .58))),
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
                      actionRow(Icons.tune_rounded, 'Edit & Style', 'Customize colors, text, corners & size', scheme.primary, () => _openPropertiesSheet(el)),
                      Divider(height: 1, indent: 66, color: outline),
                      actionRow(Icons.open_with_rounded, 'Drag / Move', 'Use the floating Move handle above the card', scheme.secondary, () {
                        if (el.locked) _updateElement(el.copyWith(locked: false));
                      }),
                      Divider(height: 1, indent: 66, color: outline),
                      actionRow(Icons.aspect_ratio_rounded, 'Resize', 'Drag the edge or corner handles to resize', const Color(0xFF0EA5E9), () {
                        if (el.locked) _updateElement(el.copyWith(locked: false));
                      }),
                      Divider(height: 1, indent: 66, color: outline),
                      actionRow(Icons.copy_rounded, 'Duplicate', 'Create a copy on this canvas', Colors.amber.shade700, () => _duplicateElements([el.id])),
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
                  child: actionRow(Icons.delete_outline_rounded, 'Delete', 'Remove from this note', scheme.error, _deleteSelected),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  IconData get _activePenIcon => switch (_drawTool) {
        'pencil' => Icons.create_outlined,
        'highlighter' => Icons.border_color_outlined,
        _ => Icons.edit_rounded,
      };

  String get _activePenLabel => switch (_drawTool) {
        'pencil' => 'Pencil',
        'highlighter' => 'Highlight',
        _ => 'Pen',
      };

  Widget _buildDrawingToolbar() {
    final scheme = Theme.of(context).colorScheme;
    final outline = scheme.onSurface.withValues(alpha: .12);
    const palette = <int>[
      0xFF8E7CFF,
      0xFF3EE6C5,
      0xFF0EA5E9,
      0xFFE11D48,
      0xFFFF9500,
      0xFFFACC15,
      0xFF22C55E,
      0xFFEC4899,
      0xFFFFFFFF,
      0xFF94A3B8,
      0xFF334155,
      0xFF121826,
    ];

    void toggleSub(String key) {
      setState(() => _drawSubPanel = _drawSubPanel == key ? null : key);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_drawSubPanel != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Material(
              elevation: 10,
              color: scheme.surface,
              borderRadius: BorderRadius.circular(22),
              child: Container(
                constraints: const BoxConstraints(maxWidth: 340),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: outline),
                ),
                child: switch (_drawSubPanel) {
                  'pen' => Row(
                      children: [
                        for (final t in const [
                          ('pen', Icons.edit_rounded, 'Pen', 1.0),
                          ('pencil', Icons.create_outlined, 'Pencil', 0.85),
                          ('highlighter', Icons.border_color_outlined, 'Highlight', 0.38),
                        ])
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 4),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(14),
                                onTap: () => setState(() {
                                  _drawTool = t.$1;
                                  _drawOpacity = t.$4;
                                  _drawSubPanel = null;
                                }),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(vertical: 10),
                                  decoration: BoxDecoration(
                                    color: _drawTool == t.$1 ? scheme.primary.withValues(alpha: .16) : scheme.surfaceContainerLow,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(color: _drawTool == t.$1 ? scheme.primary : outline),
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(t.$2, size: 20, color: _drawTool == t.$1 ? scheme.primary : scheme.onSurface.withValues(alpha: .75)),
                                      const SizedBox(height: 5),
                                      Text(t.$3, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: _drawTool == t.$1 ? scheme.primary : scheme.onSurface)),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  'color' => Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      alignment: WrapAlignment.center,
                      children: [
                        for (final c in palette)
                          InkWell(
                            borderRadius: BorderRadius.circular(999),
                            onTap: () => setState(() {
                              _drawColor = c;
                              if (_drawTool == 'eraser') _drawTool = 'pen';
                              _drawSubPanel = null;
                            }),
                            child: Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: Color(c),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: _drawColor == c ? scheme.primary : scheme.onSurface.withValues(alpha: .25),
                                  width: _drawColor == c ? 2.8 : 1,
                                ),
                              ),
                              child: _drawColor == c ? Icon(Icons.check_rounded, size: 16, color: noteOnColor(Color(c))) : null,
                            ),
                          ),
                      ],
                    ),
                  'size' => Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          height: 34,
                          width: double.infinity,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: outline),
                          ),
                          child: Container(
                            width: 160,
                            height: _drawWidth.clamp(2.0, 18.0),
                            decoration: BoxDecoration(
                              color: Color(_drawColor).withValues(alpha: _drawOpacity),
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            const Text('Thickness', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                            const Spacer(),
                            Text('${_drawWidth.toStringAsFixed(1)} px', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: scheme.primary)),
                          ],
                        ),
                        SliderTheme(
                          data: SliderTheme.of(context).copyWith(trackHeight: 4, thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7)),
                          child: Slider(
                            value: _drawWidth.clamp(1.5, 18.0),
                            min: 1.5,
                            max: 18.0,
                            onChanged: (v) => setState(() => _drawWidth = v),
                          ),
                        ),
                        Row(
                          children: [
                            const Text('Opacity', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                            const Spacer(),
                            Text('${(_drawOpacity * 100).round()}%', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: scheme.primary)),
                          ],
                        ),
                        SliderTheme(
                          data: SliderTheme.of(context).copyWith(trackHeight: 4, thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7)),
                          child: Slider(
                            value: _drawOpacity.clamp(0.15, 1.0),
                            min: 0.15,
                            max: 1.0,
                            onChanged: (v) => setState(() => _drawOpacity = v),
                          ),
                        ),
                      ],
                    ),
                  _ => const SizedBox.shrink(),
                },
              ),
            ),
          ),
        Material(
          elevation: 8,
          color: scheme.surface,
          borderRadius: BorderRadius.circular(999),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: outline),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // 1. Pen type selector
                InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: () => toggleSub('pen'),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                    decoration: BoxDecoration(
                      color: (_drawTool != 'eraser' || _drawSubPanel == 'pen') ? scheme.primary.withValues(alpha: .16) : Colors.transparent,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(_activePenIcon, size: 17, color: _drawTool != 'eraser' ? scheme.primary : scheme.onSurface.withValues(alpha: .72)),
                        const SizedBox(width: 5),
                        Text(_activePenLabel, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: _drawTool != 'eraser' ? scheme.primary : scheme.onSurface)),
                        const SizedBox(width: 2),
                        Icon(Icons.expand_less_rounded, size: 15, color: scheme.onSurface.withValues(alpha: .55)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                // 2. Color swatch selector
                InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: () => toggleSub('color'),
                  child: Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: _drawSubPanel == 'color' ? scheme.primary.withValues(alpha: .16) : Colors.transparent,
                      shape: BoxShape.circle,
                    ),
                    child: Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        color: Color(_drawColor),
                        shape: BoxShape.circle,
                        border: Border.all(color: scheme.onSurface.withValues(alpha: .35), width: 1.6),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 2),
                // 3. Size & Opacity selector
                InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: () => toggleSub('size'),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
                    decoration: BoxDecoration(
                      color: _drawSubPanel == 'size' ? scheme.primary.withValues(alpha: .16) : Colors.transparent,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.line_weight_rounded, size: 17, color: _drawSubPanel == 'size' ? scheme.primary : scheme.onSurface.withValues(alpha: .75)),
                        const SizedBox(width: 4),
                        Text('${_drawWidth.round()}px', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: _drawSubPanel == 'size' ? scheme.primary : scheme.onSurface.withValues(alpha: .8))),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 2),
                // 4. Eraser toggle
                IconButton(
                  tooltip: 'Eraser',
                  visualDensity: VisualDensity.compact,
                  style: IconButton.styleFrom(
                    backgroundColor: _drawTool == 'eraser' ? scheme.primary.withValues(alpha: .18) : null,
                  ),
                  onPressed: () => setState(() {
                    _drawTool = _drawTool == 'eraser' ? 'pen' : 'eraser';
                    _drawSubPanel = null;
                  }),
                  icon: Icon(Icons.auto_fix_normal_outlined, size: 19, color: _drawTool == 'eraser' ? scheme.primary : scheme.onSurface.withValues(alpha: .75)),
                ),
                if (_strokes.isNotEmpty)
                  IconButton(
                    tooltip: 'Clear drawing',
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      _pushUndo(affectedIds: const [], includeStrokes: true);
                      setState(() {
                        _strokes.clear();
                        _strokesDirty = true;
                      });
                      _scheduleAutosave();
                    },
                    icon: Icon(Icons.delete_sweep_outlined, size: 19, color: scheme.error),
                  ),
                IconButton(
                  tooltip: 'Exit draw mode',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => setState(() {
                    _mode = _CanvasMode.select;
                    _showDrawControls = false;
                    _drawSubPanel = null;
                  }),
                  icon: Icon(Icons.check_rounded, size: 20, color: scheme.primary),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBottomDock(NoteElement? singleSelected, bool wide) {
    final scheme = Theme.of(context).colorScheme;
    if (_viewOnly) {
      return Material(
        elevation: 8,
        color: scheme.surface,
        borderRadius: BorderRadius.circular(26),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(26),
            border: Border.all(color: scheme.onSurface.withValues(alpha: .10)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(tooltip: 'Fit to content', onPressed: _fitToContent, icon: const Icon(Icons.fit_screen_rounded, size: 20)),
              IconButton(tooltip: 'Reset zoom (100%)', onPressed: _resetView, icon: const Icon(Icons.center_focus_strong_rounded, size: 20)),
              const SizedBox(width: 6),
              FilledButton.icon(
                onPressed: () => _setViewOnly(false),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 40), padding: const EdgeInsets.symmetric(horizontal: 14)),
                icon: const Icon(Icons.edit_rounded, size: 17),
                label: const Text('Edit note', style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ],
          ),
        ),
      );
    }
    return Material(
      elevation: 8,
      color: scheme.surface,
      borderRadius: BorderRadius.circular(26),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(26),
          border: Border.all(color: scheme.onSurface.withValues(alpha: .10)),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _modeBtn(_CanvasMode.select, Icons.near_me_outlined, 'Select'),
              _modeBtn(_CanvasMode.pan, Icons.pan_tool_alt_outlined, 'Pan'),
              _modeBtn(_CanvasMode.draw, Icons.draw_outlined, 'Draw'),
              const SizedBox(width: 6),
              FilledButton.icon(
                onPressed: () async {
                  final choice = await showAddNoteElementSheet(context);
                  if (choice != null && mounted) await _handleAddAction(choice);
                },
                style: FilledButton.styleFrom(minimumSize: const Size(0, 40), padding: const EdgeInsets.symmetric(horizontal: 14)),
                icon: const Icon(Icons.add_rounded, size: 19),
                label: const Text('Add', style: TextStyle(fontWeight: FontWeight.w800)),
              ),
              if (singleSelected != null && !wide) ...[
                const SizedBox(width: 6),
                IconButton.filledTonal(
                  tooltip: 'Customize element',
                  onPressed: () => _openPropertiesSheet(singleSelected),
                  icon: const Icon(Icons.tune_rounded, size: 19),
                ),
                IconButton(
                  tooltip: 'Delete',
                  onPressed: _deleteSelected,
                  icon: Icon(Icons.delete_outline_rounded, size: 20, color: scheme.error),
                ),
              ],
              const SizedBox(width: 4),
              IconButton(tooltip: 'Fit to content', onPressed: _fitToContent, icon: const Icon(Icons.fit_screen_rounded, size: 20)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _modeBtn(_CanvasMode target, IconData icon, String tooltip) {
    final active = _mode == target;
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: tooltip,
      style: IconButton.styleFrom(
        backgroundColor: active ? scheme.primary.withValues(alpha: .16) : null,
      ),
      onPressed: () => setState(() {
        if (target == _CanvasMode.draw) {
          if (_mode == _CanvasMode.draw) {
            _showDrawControls = !_showDrawControls;
            _drawSubPanel = null;
          } else {
            FocusScope.of(context).unfocus();
            _mode = _CanvasMode.draw;
            _selectedIds.clear();
            _showDrawControls = true;
            _drawSubPanel = null;
          }
        } else {
          _mode = target;
          _showDrawControls = false;
          _drawSubPanel = null;
        }
      }),
      icon: Icon(icon, size: 20, color: active ? scheme.primary : scheme.onSurface.withValues(alpha: .72)),
    );
  }
}

class _CanvasGridPainter extends CustomPainter {
  final String style;
  final Color color;
  const _CanvasGridPainter({required this.style, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    const step = 40.0;
    final clip = canvas.getLocalClipBounds();
    final minX = (clip.left / step).floor() * step;
    final maxX = clip.right.clamp(0.0, size.width).toDouble();
    final minY = (clip.top / step).floor() * step;
    final maxY = clip.bottom.clamp(0.0, size.height).toDouble();
    final startX = minX < 0 ? 0.0 : minX;
    final startY = minY < 0 ? 0.0 : minY;

    final paint = Paint()..color = color;
    if (style == 'lines') {
      paint.strokeWidth = 0.8;
      for (double x = startX; x <= maxX; x += step) {
        canvas.drawLine(Offset(x, startY), Offset(x, maxY), paint);
      }
      for (double y = startY; y <= maxY; y += step) {
        canvas.drawLine(Offset(startX, y), Offset(maxX, y), paint);
      }
    } else {
      for (double x = startX + step; x <= maxX; x += step) {
        for (double y = startY + step; y <= maxY; y += step) {
          canvas.drawCircle(Offset(x, y), 1.35, paint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CanvasGridPainter old) => old.style != style || old.color != color;
}

class _WorkspaceSettingsSheet extends StatefulWidget {
  final NoteBoard board;
  const _WorkspaceSettingsSheet({required this.board});

  @override
  State<_WorkspaceSettingsSheet> createState() => _WorkspaceSettingsSheetState();
}

class _WorkspaceSettingsSheetState extends State<_WorkspaceSettingsSheet> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _folderCtrl;
  final TextEditingController _tagInputCtrl = TextEditingController();
  late List<String> _tags;
  late String _grid;
  int? _canvasBg;

  static const _bgSwatches = <(int?, String)>[
    (null, 'Theme'),
    (0xFFF8FAFC, 'Paper'),
    (0xFFFFFBEB, 'Warm'),
    (0xFFF0FDF4, 'Sage'),
    (0xFF0A0D18, 'Night'),
    (0xFF0F172A, 'Slate'),
    (0xFF091514, 'Forest'),
  ];

  @override
  void initState() {
    super.initState();
    _titleCtrl = TextEditingController(text: widget.board.title);
    _folderCtrl = TextEditingController(text: widget.board.folder);
    _tags = List<String>.from(widget.board.tags);
    _grid = widget.board.canvasGrid;
    _canvasBg = widget.board.canvasBackground;
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _folderCtrl.dispose();
    _tagInputCtrl.dispose();
    super.dispose();
  }

  void _addTag() {
    final parts = _tagInputCtrl.text.split(',').map((t) => t.trim().replaceFirst(RegExp(r'^#'), '')).where((t) => t.isNotEmpty);
    if (parts.isEmpty) return;
    setState(() {
      for (final p in parts) {
        if (!_tags.contains(p)) _tags.add(p);
      }
      _tagInputCtrl.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final subtle = scheme.onSurface.withValues(alpha: .58);
    final outline = scheme.onSurface.withValues(alpha: .10);

    Widget gridCard(String id, String label, IconData icon) {
      final active = _grid == id;
      return Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => setState(() => _grid = id),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(
              color: active ? scheme.primary.withValues(alpha: .15) : scheme.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: active ? scheme.primary : outline, width: active ? 1.8 : 1),
            ),
            child: Column(
              children: [
                Icon(icon, size: 20, color: active ? scheme.primary : subtle),
                const SizedBox(height: 5),
                Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: active ? scheme.primary : scheme.onSurface)),
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .86),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 12, 10),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(color: scheme.primary.withValues(alpha: .15), borderRadius: BorderRadius.circular(13)),
                    child: Icon(Icons.tune_rounded, color: scheme.primary, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Workspace settings', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, letterSpacing: -.4)),
                        Text('Board details, grid & canvas backdrop', style: TextStyle(fontSize: 12, color: subtle, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                  IconButton.filledTonal(visualDensity: VisualDensity.compact, onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded, size: 19)),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Grouped Title & Folder Card
                    Container(
                      decoration: BoxDecoration(color: scheme.surface, borderRadius: BorderRadius.circular(22), border: Border.all(color: outline)),
                      child: Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('NOTE TITLE', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.0, color: subtle)),
                                TextField(
                                  controller: _titleCtrl,
                                  style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800),
                                  decoration: const InputDecoration(isDense: true, filled: false, contentPadding: EdgeInsets.only(top: 5, bottom: 2), border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none),
                                ),
                              ],
                            ),
                          ),
                          Divider(height: 1, indent: 16, endIndent: 16, color: outline),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('FOLDER', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.0, color: subtle)),
                                TextField(
                                  controller: _folderCtrl,
                                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                                  decoration: const InputDecoration(isDense: true, filled: false, contentPadding: EdgeInsets.only(top: 5, bottom: 2), border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text('TAGS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: 1.1, color: subtle)),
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
                            onSubmitted: (_) => _addTag(),
                            decoration: const InputDecoration(isDense: true, hintText: 'Add tag…', prefixIcon: Icon(Icons.tag_rounded, size: 18)),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.filledTonal(onPressed: _addTag, icon: Icon(Icons.add_rounded, color: scheme.primary)),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Text('CANVAS GRID', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: 1.1, color: subtle)),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        gridCard('dots', 'Dots', Icons.grain_rounded),
                        const SizedBox(width: 10),
                        gridCard('lines', 'Lines', Icons.grid_on_rounded),
                        const SizedBox(width: 10),
                        gridCard('none', 'Clean', Icons.crop_square_rounded),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Text('CANVAS BACKDROP', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: 1.1, color: subtle)),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 68,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _bgSwatches.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 10),
                        itemBuilder: (_, i) {
                          final item = _bgSwatches[i];
                          final active = _canvasBg == item.$1;
                          final col = item.$1 == null ? Theme.of(context).scaffoldBackgroundColor : Color(item.$1!);
                          return InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () => setState(() => _canvasBg = item.$1),
                            child: Column(
                              children: [
                                Container(
                                  width: 42,
                                  height: 42,
                                  decoration: BoxDecoration(
                                    color: col,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(color: active ? scheme.primary : outline, width: active ? 2.4 : 1.2),
                                  ),
                                  child: active
                                      ? Icon(Icons.check_rounded, size: 18, color: noteOnColor(col))
                                      : item.$1 == null
                                          ? Icon(Icons.auto_awesome_rounded, size: 16, color: noteOnColor(col).withValues(alpha: .7))
                                          : null,
                                ),
                                const SizedBox(height: 4),
                                Text(item.$2, style: TextStyle(fontSize: 10.5, fontWeight: active ? FontWeight.w900 : FontWeight.w600, color: active ? scheme.primary : subtle)),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              decoration: BoxDecoration(border: Border(top: BorderSide(color: outline))),
              child: Row(
                children: [
                  Expanded(child: SizedBox(height: 50, child: OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')))),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: SizedBox(
                      height: 50,
                      child: FilledButton(
                        onPressed: () {
                          if (_tagInputCtrl.text.trim().isNotEmpty) _addTag();
                          Navigator.pop(
                            context,
                            widget.board.copyWith(
                              title: _titleCtrl.text.trim().isEmpty ? 'Untitled Note' : _titleCtrl.text.trim(),
                              folder: _folderCtrl.text.trim().isEmpty ? 'General' : _folderCtrl.text.trim(),
                              tags: _tags,
                              canvasGrid: _grid,
                              canvasBackground: _canvasBg,
                              clearCanvasBackground: _canvasBg == null,
                            ),
                          );
                        },
                        style: FilledButton.styleFrom(backgroundColor: scheme.primary, foregroundColor: noteOnColor(scheme.primary)),
                        child: const Text('Save changes', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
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


class _UrlInputSheet extends StatefulWidget {
  final bool expectYouTube;
  const _UrlInputSheet({required this.expectYouTube});

  @override
  State<_UrlInputSheet> createState() => _UrlInputSheetState();
}

class _UrlInputSheetState extends State<_UrlInputSheet> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() => Navigator.pop(context, _ctrl.text.trim());

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final outline = scheme.onSurface.withValues(alpha: .10);
    final badgeColor = widget.expectYouTube ? const Color(0xFFFF3B30) : scheme.primary;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, MediaQuery.of(context).viewInsets.bottom + 24),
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
                  color: badgeColor.withValues(alpha: .15),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(
                  widget.expectYouTube ? Icons.smart_display_rounded : Icons.link_rounded,
                  color: badgeColor,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.expectYouTube ? 'Embed YouTube Video' : 'Add Website Link',
                      style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900),
                    ),
                    Text(
                      widget.expectYouTube
                          ? 'Paste a YouTube watch, share, or Shorts URL'
                          : 'Paste any http:// or https:// website link',
                      style: TextStyle(fontSize: 12.5, color: scheme.onSurface.withValues(alpha: .6)),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: outline),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('URL ADDRESS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: .8, color: scheme.onSurface.withValues(alpha: .55))),
                const SizedBox(height: 8),
                TextField(
                  controller: _ctrl,
                  autofocus: true,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _submit(),
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: widget.expectYouTube ? 'https://youtube.com/watch?v=... or Shorts' : 'https://example.com',
                    prefixIcon: Icon(widget.expectYouTube ? Icons.play_circle_outline_rounded : Icons.public_rounded, size: 20),
                    suffixIcon: _ctrl.text.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close_rounded, size: 18),
                            onPressed: () => setState(() => _ctrl.clear()),
                          ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(context),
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
                  onPressed: _submit,
                  style: FilledButton.styleFrom(
                    backgroundColor: badgeColor,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                  child: Text(widget.expectYouTube ? 'Embed Video' : 'Add Link', style: const TextStyle(fontWeight: FontWeight.w900)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}


class _CanvasDelta {
  final bool fullSnapshot;
  final Map<String, NoteElement?> elements;
  final List<NoteStroke>? strokes;
  const _CanvasDelta({
    this.fullSnapshot = false,
    required this.elements,
    this.strokes,
  });
}

class _SpatialGridIndex {
  static const double cellSize = 1000.0;
  final Map<int, List<String>> _buckets = <int, List<String>>{};

  int _key(int cx, int cy) => (cx << 16) ^ cy;

  void rebuild(List<NoteElement> elements) {
    _buckets.clear();
    for (final e in elements) {
      final minCx = (e.x / cellSize).floor();
      final maxCx = ((e.x + e.width) / cellSize).floor();
      final minCy = (e.y / cellSize).floor();
      final maxCy = ((e.y + e.height) / cellSize).floor();
      for (var cx = minCx; cx <= maxCx; cx++) {
        for (var cy = minCy; cy <= maxCy; cy++) {
          _buckets.putIfAbsent(_key(cx, cy), () => <String>[]).add(e.id);
        }
      }
    }
  }

  Set<String> queryIds(Rect viewport) {
    final result = <String>{};
    final minCx = (viewport.left / cellSize).floor();
    final maxCx = (viewport.right / cellSize).floor();
    final minCy = (viewport.top / cellSize).floor();
    final maxCy = (viewport.bottom / cellSize).floor();
    for (var cx = minCx; cx <= maxCx; cx++) {
      for (var cy = minCy; cy <= maxCy; cy++) {
        final list = _buckets[_key(cx, cy)];
        if (list != null) result.addAll(list);
      }
    }
    return result;
  }
}
