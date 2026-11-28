import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'notes_models.dart';

/// Offline-first repository for DayFlow Visual Notes.
/// - Per-user local cache & pending operation queue (element-level granularity
///   so syncing one element never blindly wipes another element on the board).
/// - Private Supabase Storage (`note_assets` bucket) for images, covers, and audio
///   with local file staging, upload status tracking, retry queue, and cached signed URLs.
class NotesRepository {
  NotesRepository._();

  static const String storageBucket = 'note_assets';
  static const String _boardsCachePrefix = 'dayflow_notes_boards_v1_';
  static const String _elementsCachePrefix = 'dayflow_notes_elements_v1_';
  static const String _assetsCachePrefix = 'dayflow_notes_assets_v1_';
  static const String _queuePrefix = 'dayflow_notes_queue_v1_';
  static const String _uploadQueuePrefix = 'dayflow_notes_uploads_v1_';

  static final Map<String, ({String url, DateTime expiresAt})> _signedUrlCache = {};
  static bool _isFlushing = false;
  static Completer<void>? _flushCompleter;
  static Future<void> _writeGate = Future<void>.value();

  static SupabaseClient get _db => Supabase.instance.client;
  static String? get _maybeUid => _db.auth.currentUser?.id;
  static String _uid() => _maybeUid ?? (throw StateError('Sign in to access your notes.'));

  static Future<SharedPreferences> _prefs() => SharedPreferences.getInstance();

  static Future<T> _serialized<T>(Future<T> Function() action) async {
    final prev = _writeGate;
    final done = Completer<void>();
    _writeGate = done.future;
    await prev;
    try {
      return await action();
    } finally {
      done.complete();
    }
  }

  static String _boardsKey(String uid) => '$_boardsCachePrefix$uid';
  static String _elementsKey(String uid, String noteId) => '$_elementsCachePrefix${uid}_$noteId';
  static String _assetsKey(String uid) => '$_assetsCachePrefix$uid';
  static String _queueKey(String uid) => '$_queuePrefix$uid';
  static String _uploadKey(String uid) => '$_uploadQueuePrefix$uid';

  static Future<List<Map<String, dynamic>>> _readJsonList(String key) async {
    final prefs = await _prefs();
    final raw = prefs.getString(key);
    if (raw == null || raw.isEmpty) return <Map<String, dynamic>>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <Map<String, dynamic>>[];
      return decoded.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }

  static Future<void> _writeJsonList(String key, List<Map<String, dynamic>> rows) async {
    final prefs = await _prefs();
    await prefs.setString(key, jsonEncode(rows));
  }

  static Future<void> _enqueueOp(String uid, Map<String, dynamic> op) async {
    await _serialized(() async {
      final queue = await _readJsonList(_queueKey(uid));
      op['queue_id'] = newNoteUuid();
      // Coalesce repeated upserts for the same table + id to keep queue compact.
      if (op['action'] == 'upsert') {
        queue.removeWhere((q) => q['action'] == 'upsert' && q['table'] == op['table'] && '${q['id']}' == '${op['id']}');
      }
      queue.add(op);
      await _writeJsonList(_queueKey(uid), queue);
    });
  }

  static bool _isSchemaOrPermissionError(Object e) {
    final msg = '$e'.toLowerCase();
    return msg.contains('pgrst') || msg.contains('relation') || msg.contains('column') || msg.contains('permission denied');
  }

  /// Fetches all visual note boards for the current user (cache-first fallback when offline).
  static Future<List<NoteBoard>> fetchBoards() async {
    final uid = _uid();
    try {
      final res = await _db.from('note_boards').select().eq('user_id', uid).order('updated_at', ascending: false);
      var rows = (res as List).whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
      final queue = await _readJsonList(_queueKey(uid));
      for (final op in queue.where((q) => q['table'] == 'note_boards')) {
        final id = '${op['id']}';
        rows.removeWhere((r) => '${r['id']}' == id);
        if (op['action'] == 'upsert' && op['row'] is Map) {
          rows.add(Map<String, dynamic>.from(op['row'] as Map));
        }
      }
      rows.sort((a, b) => '${b['updated_at']}'.compareTo('${a['updated_at']}'));
      await _writeJsonList(_boardsKey(uid), rows);
      return rows.map(NoteBoard.fromRow).toList();
    } catch (e) {
      if (_isSchemaOrPermissionError(e)) rethrow;
      final cached = await _readJsonList(_boardsKey(uid));
      cached.sort((a, b) => '${b['updated_at']}'.compareTo('${a['updated_at']}'));
      return cached.map(NoteBoard.fromRow).toList();
    }
  }

  /// Fetches all elements for a single note board (offline-first).
  static Future<List<NoteElement>> fetchElements(String noteId) async {
    final uid = _uid();
    try {
      final res = await _db.from('note_elements').select().eq('user_id', uid).eq('note_id', noteId).order('z_index', ascending: true);
      var rows = (res as List).whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
      final queue = await _readJsonList(_queueKey(uid));
      for (final op in queue.where((q) => q['table'] == 'note_elements' && '${q['note_id']}' == noteId)) {
        final id = '${op['id']}';
        rows.removeWhere((r) => '${r['id']}' == id);
        if (op['action'] == 'upsert' && op['row'] is Map) {
          rows.add(Map<String, dynamic>.from(op['row'] as Map));
        }
      }
      rows.sort((a, b) => ((a['z_index'] as num?)?.toInt() ?? 0).compareTo((b['z_index'] as num?)?.toInt() ?? 0));
      await _writeJsonList(_elementsKey(uid, noteId), rows);
      return rows.map(NoteElement.fromRow).toList();
    } catch (e) {
      if (_isSchemaOrPermissionError(e)) rethrow;
      final cached = await _readJsonList(_elementsKey(uid, noteId));
      cached.sort((a, b) => ((a['z_index'] as num?)?.toInt() ?? 0).compareTo((b['z_index'] as num?)?.toInt() ?? 0));
      return cached.map(NoteElement.fromRow).toList();
    }
  }

  /// Loads cached preview elements for all boards so the Notes homepage shows live previews + search.
  static Future<Map<String, List<NoteElement>>> fetchAllElementsByBoard() async {
    final uid = _uid();
    final map = <String, List<NoteElement>>{};
    try {
      final res = await _db.from('note_elements').select().eq('user_id', uid).order('z_index', ascending: true);
      final rows = (res as List).whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
      final queue = await _readJsonList(_queueKey(uid));
      for (final op in queue.where((q) => q['table'] == 'note_elements')) {
        final id = '${op['id']}';
        rows.removeWhere((r) => '${r['id']}' == id);
        if (op['action'] == 'upsert' && op['row'] is Map) {
          rows.add(Map<String, dynamic>.from(op['row'] as Map));
        }
      }
      final groupedRaw = <String, List<Map<String, dynamic>>>{};
      for (final r in rows) {
        final nid = '${r['note_id']}';
        groupedRaw.putIfAbsent(nid, () => <Map<String, dynamic>>[]).add(r);
      }
      for (final entry in groupedRaw.entries) {
        await _writeJsonList(_elementsKey(uid, entry.key), entry.value);
        map[entry.key] = entry.value.map(NoteElement.fromRow).toList();
      }
      return map;
    } catch (_) {
      final boards = await _readJsonList(_boardsKey(uid));
      for (final b in boards) {
        final nid = '${b['id']}';
        final cached = await _readJsonList(_elementsKey(uid, nid));
        map[nid] = cached.map(NoteElement.fromRow).toList();
      }
      return map;
    }
  }

  static Future<NoteBoard> saveBoard(NoteBoard board) async {
    final uid = _uid();
    final updated = board.copyWith(updatedAt: DateTime.now());
    final row = updated.toRow();
    await _serialized(() async {
      final cached = await _readJsonList(_boardsKey(uid));
      cached.removeWhere((r) => '${r['id']}' == updated.id);
      cached.insert(0, row);
      await _writeJsonList(_boardsKey(uid), cached);
    });
    await _enqueueOp(uid, {'action': 'upsert', 'table': 'note_boards', 'id': updated.id, 'row': row});
    unawaited(flushPending());
    return updated;
  }

  static Future<void> _removeStoragePaths(Iterable<String> paths) async {
    final cleaned = paths.map((p) => p.trim()).where((p) => p.isNotEmpty).toSet().toList();
    if (cleaned.isEmpty) return;
    try {
      await _db.storage.from(storageBucket).remove(cleaned);
    } catch (e) {
      debugPrint('Could not remove storage files ($cleaned): $e');
    }
  }

  static Future<void> deleteBoard(String noteId) async {
    final uid = _uid();
    final storagePaths = <String>{};
    await _serialized(() async {
      final boards = await _readJsonList(_boardsKey(uid));
      for (final b in boards) {
        if ('${b['id']}' == noteId && b['cover_data'] is Map) {
          final sp = (b['cover_data'] as Map)['storage_path']?.toString();
          if (sp != null && sp.isNotEmpty) storagePaths.add(sp);
        }
      }
      boards.removeWhere((r) => '${r['id']}' == noteId);
      await _writeJsonList(_boardsKey(uid), boards);

      final cachedEls = await _readJsonList(_elementsKey(uid, noteId));
      for (final el in cachedEls) {
        final data = el['element_data'];
        if (data is Map) {
          final sp = data['storage_path']?.toString();
          if (sp != null && sp.isNotEmpty) storagePaths.add(sp);
        }
      }
      final prefs = await _prefs();
      await prefs.remove(_elementsKey(uid, noteId));

      // Drop any pending upserts for this board/elements so they never resurrect it
      final queue = await _readJsonList(_queueKey(uid));
      queue.removeWhere((q) =>
          (q['table'] == 'note_boards' && '${q['id']}' == noteId) ||
          (q['table'] == 'note_elements' && '${q['note_id']}' == noteId));
      await _writeJsonList(_queueKey(uid), queue);

      final uploads = await _readJsonList(_uploadKey(uid));
      uploads.removeWhere((u) => '${u['storage_path']}'.contains('/$noteId/'));
      await _writeJsonList(_uploadKey(uid), uploads);
    });

    // Collect any remote asset paths in Supabase before deleting the board
    try {
      final remoteAssets = await _db.from('note_assets').select('storage_path').eq('user_id', uid).eq('note_id', noteId);
      for (final row in (remoteAssets as List).whereType<Map>()) {
        final sp = row['storage_path']?.toString();
        if (sp != null && sp.isNotEmpty) storagePaths.add(sp);
      }
    } catch (_) {}

    await _removeStoragePaths(storagePaths);

    // Delete directly on Supabase immediately; only queue if offline
    try {
      await _db.from('note_assets').delete().eq('note_id', noteId).eq('user_id', uid);
      await _db.from('note_elements').delete().eq('note_id', noteId).eq('user_id', uid);
      await _db.from('note_boards').delete().eq('id', noteId).eq('user_id', uid);
    } catch (e) {
      debugPrint('Board delete queued for offline sync ($noteId): $e');
      await _enqueueOp(uid, {'action': 'delete', 'table': 'note_boards', 'id': noteId});
    }
  }

  static Future<NoteBoard> duplicateBoard(NoteBoard source) async {
    final uid = _uid();
    final now = DateTime.now();
    final newBoardId = newNoteUuid();
    final copy = NoteBoard(
      id: newBoardId,
      userId: uid,
      title: '${source.title} (Copy)',
      description: source.description,
      folder: source.folder,
      tags: List<String>.from(source.tags),
      coverColor: source.coverColor,
      coverStoragePath: source.coverStoragePath,
      coverLocalPath: source.coverLocalPath,
      canvasWidth: source.canvasWidth,
      canvasHeight: source.canvasHeight,
      canvasBackground: source.canvasBackground,
      canvasGrid: source.canvasGrid,
      archived: false,
      createdAt: now,
      updatedAt: now,
    );
    await saveBoard(copy);
    final oldElements = await fetchElements(source.id);
    for (final el in oldElements) {
      final cloned = NoteElement(
        id: newNoteUuid(),
        noteId: newBoardId,
        userId: uid,
        type: el.type,
        x: el.x,
        y: el.y,
        width: el.width,
        height: el.height,
        zIndex: el.zIndex,
        locked: el.locked,
        groupId: el.groupId,
        data: Map<String, dynamic>.from(jsonDecode(jsonEncode(el.data)) as Map),
        createdAt: now,
        updatedAt: now,
      );
      await saveElement(cloned, flushNow: false);
    }
    unawaited(flushPending());
    return copy;
  }

  static Future<void> saveElement(NoteElement element, {bool flushNow = true}) async {
    final uid = _uid();
    final row = element.copyWith(updatedAt: DateTime.now()).toRow();
    await _serialized(() async {
      final cached = await _readJsonList(_elementsKey(uid, element.noteId));
      cached.removeWhere((r) => '${r['id']}' == element.id);
      cached.add(row);
      await _writeJsonList(_elementsKey(uid, element.noteId), cached);
    });
    await _enqueueOp(uid, {'action': 'upsert', 'table': 'note_elements', 'id': element.id, 'note_id': element.noteId, 'row': row});
    if (flushNow) unawaited(flushPending());
  }

  static Future<void> deleteElement(String noteId, String elementId) async {
    final uid = _uid();
    String? storagePath;
    await _serialized(() async {
      final cached = await _readJsonList(_elementsKey(uid, noteId));
      for (final r in cached) {
        if ('${r['id']}' == elementId && r['element_data'] is Map) {
          storagePath = (r['element_data'] as Map)['storage_path']?.toString();
        }
      }
      cached.removeWhere((r) => '${r['id']}' == elementId);
      await _writeJsonList(_elementsKey(uid, noteId), cached);
      final queue = await _readJsonList(_queueKey(uid));
      queue.removeWhere((q) => q['table'] == 'note_elements' && '${q['id']}' == elementId);
      await _writeJsonList(_queueKey(uid), queue);
    });
    if (storagePath != null && storagePath!.isNotEmpty) {
      await _removeStoragePaths([storagePath!]);
    }
    try {
      await _db.from('note_assets').delete().eq('element_id', elementId).eq('user_id', uid);
      await _db.from('note_elements').delete().eq('id', elementId).eq('user_id', uid);
    } catch (e) {
      debugPrint('Element delete queued for offline sync ($elementId): $e');
      await _enqueueOp(uid, {'action': 'delete', 'table': 'note_elements', 'id': elementId, 'note_id': noteId});
    }
  }

  /// Persists a board's full element set + deleted IDs atomically into local cache
  /// and queues element-level upserts/deletes so concurrent edits on other elements
  /// are never blindly overwritten.
  static Future<bool> syncBoardElements({
    required NoteBoard board,
    required List<NoteElement> elements,
    required Set<String> deletedElementIds,
    Set<String>? dirtyElementIds,
  }) async {
    final uid = _uid();
    final now = DateTime.now();
    final updatedBoard = board.copyWith(updatedAt: now);
    final boardRow = updatedBoard.toRow();
    final elementRows = elements.map((e) => e.toRow()).toList();

    await _serialized(() async {
      final boards = await _readJsonList(_boardsKey(uid));
      boards.removeWhere((r) => '${r['id']}' == updatedBoard.id);
      boards.insert(0, boardRow);
      await _writeJsonList(_boardsKey(uid), boards);
      await _writeJsonList(_elementsKey(uid, updatedBoard.id), elementRows);
    });

    await _enqueueOp(uid, {'action': 'upsert', 'table': 'note_boards', 'id': updatedBoard.id, 'row': boardRow});
    for (final row in elementRows) {
      if (dirtyElementIds != null && !dirtyElementIds.contains('${row['id']}')) continue;
      await _enqueueOp(uid, {'action': 'upsert', 'table': 'note_elements', 'id': row['id'], 'note_id': updatedBoard.id, 'row': row});
    }
    for (final delId in deletedElementIds) {
      try {
        final assets = await _db.from('note_assets').select('storage_path').eq('user_id', uid).eq('element_id', delId);
        final paths = (assets as List).whereType<Map>().map((m) => '${m['storage_path'] ?? ''}').where((s) => s.isNotEmpty);
        await _removeStoragePaths(paths);
        await _db.from('note_assets').delete().eq('element_id', delId).eq('user_id', uid);
        await _db.from('note_elements').delete().eq('id', delId).eq('user_id', uid);
      } catch (_) {
        await _enqueueOp(uid, {'action': 'delete', 'table': 'note_elements', 'id': delId, 'note_id': updatedBoard.id});
      }
    }
    return flushPending();
  }

  /// Stages a local image or audio file into app documents so it survives cache clears,
  /// attempts upload to private Supabase Storage (`note_assets`), and queues retry if offline.
  static Future<({String localPath, String storagePath, bool uploaded, String? error})> stageAndUploadMedia({
    required String noteId,
    required String? elementId,
    required File sourceFile,
    required String assetType, // image, audio, cover
    required String extension,
    required String mimeType,
    int? durationMs,
  }) async {
    final uid = _uid();
    final docs = await getApplicationDocumentsDirectory();
    final mediaDir = Directory('${docs.path}/dayflow_note_media/$uid');
    if (!await mediaDir.exists()) await mediaDir.create(recursive: true);

    final assetId = newNoteUuid();
    final cleanExt = extension.replaceAll('.', '').toLowerCase();
    final fileName = '${assetType}_$assetId.$cleanExt';
    final stagedFile = File('${mediaDir.path}/$fileName');
    if (sourceFile.path != stagedFile.path) {
      await sourceFile.copy(stagedFile.path);
    }
    final storagePath = '$uid/$noteId/$fileName';
    final fileSize = await stagedFile.length();

    final asset = NoteAsset(
      id: assetId,
      noteId: noteId,
      userId: uid,
      elementId: elementId,
      storagePath: storagePath,
      assetType: assetType,
      fileName: fileName,
      mimeType: mimeType,
      fileSize: fileSize,
      durationMs: durationMs,
      createdAt: DateTime.now(),
    );

    final uploadJob = <String, dynamic>{
      'id': assetId,
      'local_path': stagedFile.path,
      'storage_path': storagePath,
      'mime_type': mimeType,
      'asset_row': asset.toRow(),
    };

    try {
      await _db.storage.from(storageBucket).upload(
            storagePath,
            stagedFile,
            fileOptions: FileOptions(contentType: mimeType, upsert: true),
          );
      await _db.from('note_assets').upsert(asset.toRow(), onConflict: 'id');
      return (localPath: stagedFile.path, storagePath: storagePath, uploaded: true, error: null);
    } catch (e) {
      debugPrint('Media upload queued for retry ($storagePath): $e');
      await _serialized(() async {
        final uploads = await _readJsonList(_uploadKey(uid));
        uploads.removeWhere((u) => '${u['storage_path']}' == storagePath);
        uploads.add(uploadJob);
        await _writeJsonList(_uploadKey(uid), uploads);
      });
      return (localPath: stagedFile.path, storagePath: storagePath, uploaded: false, error: '$e');
    }
  }

  /// Retries a specific failed media upload by storagePath + localPath.
  static Future<bool> retryMediaUpload({
    required String localPath,
    required String storagePath,
    required String mimeType,
    String? noteId,
    String? elementId,
    String assetType = 'image',
  }) async {
    final uid = _maybeUid;
    if (uid == null) return false;
    final file = File(localPath);
    if (!await file.exists()) return false;
    try {
      await _db.storage.from(storageBucket).upload(
            storagePath,
            file,
            fileOptions: FileOptions(contentType: mimeType, upsert: true),
          );
      if (noteId != null) {
        final asset = NoteAsset(
          id: newNoteUuid(),
          noteId: noteId,
          userId: uid,
          elementId: elementId,
          storagePath: storagePath,
          assetType: assetType,
          fileName: storagePath.split('/').last,
          mimeType: mimeType,
          fileSize: await file.length(),
          createdAt: DateTime.now(),
        );
        await _db.from('note_assets').upsert(asset.toRow(), onConflict: 'id');
      }
      await _serialized(() async {
        final uploads = await _readJsonList(_uploadKey(uid));
        uploads.removeWhere((u) => '${u['storage_path']}' == storagePath);
        await _writeJsonList(_uploadKey(uid), uploads);
      });
      return true;
    } catch (e) {
      debugPrint('Retry media upload failed: $e');
      return false;
    }
  }

  /// Resolves a private Supabase Storage path to a temporary signed URL (cached 50 min).
  static Future<String?> getSignedMediaUrl(String? storagePath) async {
    if (storagePath == null || storagePath.trim().isEmpty) return null;
    final cached = _signedUrlCache[storagePath];
    if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
      return cached.url;
    }
    try {
      final url = await _db.storage.from(storageBucket).createSignedUrl(storagePath, 3600);
      _signedUrlCache[storagePath] = (url: url, expiresAt: DateTime.now().add(const Duration(minutes: 50)));
      return url;
    } catch (e) {
      debugPrint('Could not sign URL for $storagePath: $e');
      return null;
    }
  }

  /// Flushes pending note DB operations and queued media uploads.
  /// Returns true if all queued operations synced cleanly, false if some remain queued.
  static Future<bool> flushPending() async {
    final uid = _maybeUid;
    if (uid == null) return true;
    if (_isFlushing) {
      if (_flushCompleter != null) await _flushCompleter!.future;
      return (await pendingCount()) == 0;
    }
    _isFlushing = true;
    final done = Completer<void>();
    _flushCompleter = done;
    try {
      // 1. Flush DB operations (boards before elements)
      final queue = await _readJsonList(_queueKey(uid));
      if (queue.isNotEmpty) {
        final remaining = <Map<String, dynamic>>[];
        final snapshotIds = queue.map((q) => '${q['queue_id']}').toSet();
        for (var i = 0; i < queue.length; i++) {
          final op = queue[i];
          final table = '${op['table']}';
          final action = '${op['action']}';
          final id = '${op['id']}';
          try {
            if (action == 'upsert' && op['row'] is Map) {
              await _db.from(table).upsert(Map<String, dynamic>.from(op['row'] as Map), onConflict: 'id');
            } else if (action == 'delete') {
              await _db.from(table).delete().eq('id', id).eq('user_id', uid);
            }
          } catch (e) {
            debugPrint('Notes sync paused at $table/$id: $e');
            remaining.addAll(queue.skip(i));
            break;
          }
        }
        await _serialized(() async {
          final latest = await _readJsonList(_queueKey(uid));
          final additions = latest.where((op) => !snapshotIds.contains('${op['queue_id']}')).toList();
          await _writeJsonList(_queueKey(uid), [...remaining, ...additions]);
        });
      }

      // 2. Flush pending media uploads
      final uploads = await _readJsonList(_uploadKey(uid));
      if (uploads.isNotEmpty) {
        final remainingUploads = <Map<String, dynamic>>[];
        for (final job in uploads) {
          final file = File('${job['local_path']}');
          if (!await file.exists()) continue;
          try {
            await _db.storage.from(storageBucket).upload(
                  '${job['storage_path']}',
                  file,
                  fileOptions: FileOptions(contentType: '${job['mime_type'] ?? 'application/octet-stream'}', upsert: true),
                );
            if (job['asset_row'] is Map) {
              await _db.from('note_assets').upsert(Map<String, dynamic>.from(job['asset_row'] as Map), onConflict: 'id');
            }
          } catch (e) {
            remainingUploads.add(job);
          }
        }
        await _serialized(() async {
          await _writeJsonList(_uploadKey(uid), remainingUploads);
        });
      }
      return (await pendingCount()) == 0;
    } finally {
      _isFlushing = false;
      if (identical(_flushCompleter, done)) _flushCompleter = null;
      if (!done.isCompleted) done.complete();
    }
  }

  static Future<int> pendingCount() async {
    final uid = _maybeUid;
    if (uid == null) return 0;
    final dbOps = await _readJsonList(_queueKey(uid));
    final uploads = await _readJsonList(_uploadKey(uid));
    return dbOps.length + uploads.length;
  }

  static Future<void> clearLocalNotesCache(String uid) async {
    final prefs = await _prefs();
    final boards = await _readJsonList(_boardsKey(uid));
    for (final b in boards) {
      await prefs.remove(_elementsKey(uid, '${b['id']}'));
    }
    await prefs.remove(_boardsKey(uid));
    await prefs.remove(_assetsKey(uid));
    await prefs.remove(_queueKey(uid));
    await prefs.remove(_uploadKey(uid));
    _signedUrlCache.clear();
  }

  /// Export Notes tables for DayFlow JSON backup.
  static Future<Map<String, dynamic>> exportForBackup() async {
    final uid = _uid();
    await flushPending();
    try {
      final boards = await _db.from('note_boards').select().eq('user_id', uid);
      final elements = await _db.from('note_elements').select().eq('user_id', uid);
      final assets = await _db.from('note_assets').select().eq('user_id', uid);
      return <String, dynamic>{
        'note_boards': boards,
        'note_elements': elements,
        'note_assets': assets,
      };
    } catch (_) {
      return const <String, dynamic>{'note_boards': [], 'note_elements': [], 'note_assets': []};
    }
  }

  /// Merge-restores Notes from a DayFlow JSON backup (preserves compatibility with older backups).
  static Future<({int restored, int skipped})> restoreFromBackup(Map<String, dynamic> decoded) async {
    final uid = _uid();
    var restored = 0;
    var skipped = 0;
    for (final table in const ['note_boards', 'note_elements', 'note_assets']) {
      final list = decoded[table];
      if (list is! List) continue;
      for (final raw in list) {
        if (raw is! Map) {
          skipped++;
          continue;
        }
        final row = Map<String, dynamic>.from(raw);
        row['user_id'] = uid;
        try {
          await _db.from(table).upsert(row, onConflict: 'id');
          restored++;
        } catch (e) {
          skipped++;
          debugPrint('Skipped notes backup row in $table: $e');
        }
      }
    }
    return (restored: restored, skipped: skipped);
  }

  /// Deletes all cloud + local notes data for the current user (used in Settings delete flow).
  static Future<List<String>> deleteAllNotesForUser(String uid) async {
    final failed = <String>[];
    for (final table in const ['note_assets', 'note_elements', 'note_boards']) {
      try {
        await _db.from(table).delete().eq('user_id', uid);
      } catch (_) {
        failed.add(table);
      }
    }
    if (failed.isEmpty) {
      await clearLocalNotesCache(uid);
    }
    return failed;
  }

  /// Lightweight metadata fetcher for Website Link & YouTube oEmbed cards using dart:io HttpClient.
  static Future<({String? title, String? imageUrl})> fetchLinkMetadata(String url) async {
    final uri = parseSafeHttpUrl(url);
    if (uri == null) return (title: null, imageUrl: null);
    final ytId = extractYouTubeVideoId(url);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      if (ytId != null) {
        final oembed = Uri.parse('https://www.youtube.com/oembed?url=${Uri.encodeComponent(url)}&format=json');
        final req = await client.getUrl(oembed);
        final resp = await req.close().timeout(const Duration(seconds: 6));
        if (resp.statusCode == 200) {
          final body = await resp.transform(utf8.decoder).join();
          final json = jsonDecode(body);
          if (json is Map) {
            return (
              title: json['title']?.toString(),
              imageUrl: json['thumbnail_url']?.toString() ?? 'https://img.youtube.com/vi/$ytId/hqdefault.jpg',
            );
          }
        }
        return (title: null, imageUrl: 'https://img.youtube.com/vi/$ytId/hqdefault.jpg');
      }
      final req = await client.getUrl(uri);
      req.headers.set(HttpHeaders.userAgentHeader, 'DayFlow/1.0');
      final resp = await req.close().timeout(const Duration(seconds: 6));
      if (resp.statusCode < 200 || resp.statusCode >= 400) return (title: null, imageUrl: null);
      final chunks = <int>[];
      await for (final chunk in resp) {
        chunks.addAll(chunk);
        if (chunks.length > 65536) break; // Read first 64KB only for <head> metadata
      }
      final html = utf8.decode(chunks, allowMalformed: true);
      final ogTitle = RegExp(r'<meta[^>]+property=["\x27]og:title["\x27][^>]+content=["\x27]([^"\x27]+)["\x27]', caseSensitive: false).firstMatch(html)?.group(1);
      final titleTag = RegExp(r'<title[^>]*>([^<]+)</title>', caseSensitive: false).firstMatch(html)?.group(1);
      final ogImage = RegExp(r'<meta[^>]+property=["\x27]og:image["\x27][^>]+content=["\x27]([^"\x27]+)["\x27]', caseSensitive: false).firstMatch(html)?.group(1);
      final cleanTitle = (ogTitle ?? titleTag)?.replaceAll(RegExp(r'\s+'), ' ').trim();
      final resolvedImg = (ogImage != null && ogImage.startsWith('http')) ? ogImage : null;
      return (title: cleanTitle, imageUrl: resolvedImg);
    } catch (_) {
      return (title: null, imageUrl: ytId != null ? 'https://img.youtube.com/vi/$ytId/hqdefault.jpg' : null);
    } finally {
      client.close(force: true);
    }
  }
}
