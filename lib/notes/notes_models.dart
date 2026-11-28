import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Shared tactile + subtle click-sound feedback used across Day Flow.
class DayFlowFeedback {
  DayFlowFeedback._();

  static void tap() {
    HapticFeedback.selectionClick();
  }

  static void confirm() {
    HapticFeedback.lightImpact();
    SystemSound.play(SystemSoundType.click);
  }

  static void complete() {
    HapticFeedback.mediumImpact();
    SystemSound.play(SystemSoundType.click);
  }

  static void hold() {
    HapticFeedback.heavyImpact();
  }
}

/// Shared, brief timing for modal sheets, respecting the system reduce-motion setting.
class DayFlowMotion {
  DayFlowMotion._();

  static AnimationStyle sheetAnimation(BuildContext context) => MediaQuery.of(context).disableAnimations
      ? AnimationStyle.noAnimation
      : const AnimationStyle(
          duration: Duration(milliseconds: 240),
          reverseDuration: Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
}

/// Subtle, refined press-scale wrapper (1.0 -> 0.972, 110ms easeOutCubic) for cards & action tiles.
class DayFlowPressable extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double pressedScale;
  final bool haptic;

  const DayFlowPressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.974,
    this.haptic = true,
  });

  @override
  State<DayFlowPressable> createState() => _DayFlowPressableState();
}

class _DayFlowPressableState extends State<DayFlowPressable> {
  bool _pressed = false;

  void _setPressed(bool v) {
    if (_pressed != v && mounted) setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.of(context).disableAnimations;
    return Listener(
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: AnimatedScale(
        scale: !reduceMotion && _pressed ? widget.pressedScale : 1.0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: widget.onTap == null
              ? null
              : () {
                  if (widget.haptic) DayFlowFeedback.tap();
                  widget.onTap!();
                },
          onLongPress: widget.onLongPress == null
              ? null
              : () {
                  if (widget.haptic) DayFlowFeedback.hold();
                  widget.onLongPress!();
                },
          child: widget.child,
        ),
      ),
    );
  }
}

/// Smooth, visible pop-in + upward slide entrance for cards, list items, and sheets.
class DayFlowEnter extends StatefulWidget {
  final Widget child;
  final int index;
  final Duration duration;
  final double slideY;
  final double startScale;

  const DayFlowEnter({
    super.key,
    required this.child,
    this.index = 0,
    this.duration = const Duration(milliseconds: 280),
    this.slideY = 18.0,
    this.startScale = 0.955,
  });

  @override
  State<DayFlowEnter> createState() => _DayFlowEnterState();
}

class _DayFlowEnterState extends State<DayFlowEnter> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _curved;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: widget.duration);
    _curved = CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic);
    final delayMs = (widget.index.clamp(0, 6)) * 32;
    if (delayMs == 0) {
      _ctrl.forward();
    } else {
      Future<void>.delayed(Duration(milliseconds: delayMs), () {
        if (mounted) _ctrl.forward();
      });
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.of(context).disableAnimations) return widget.child;
    return AnimatedBuilder(
      animation: _curved,
      child: widget.child,
      builder: (context, child) {
        final t = _curved.value;
        final scale = widget.startScale + (1.0 - widget.startScale) * t;
        final dy = widget.slideY * (1.0 - t);
        return Opacity(
          opacity: t.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, dy),
            child: Transform.scale(scale: scale, child: child),
          ),
        );
      },
    );
  }
}

/// All supported element types on a DayFlow visual note canvas.
enum NoteElementType {
  text,
  sticky,
  image,
  audio,
  table,
  timer,
  link,
  youtube,
  drawing,
}

extension NoteElementTypeX on NoteElementType {
  String get wire => name;

  static NoteElementType fromWire(String? raw) {
    for (final v in NoteElementType.values) {
      if (v.name == raw) return v;
    }
    return NoteElementType.text;
  }

  String get label => switch (this) {
        NoteElementType.text => 'Text Card',
        NoteElementType.sticky => 'Sticky Note',
        NoteElementType.image => 'Image',
        NoteElementType.audio => 'Audio Note',
        NoteElementType.table => 'Table',
        NoteElementType.timer => 'Timer',
        NoteElementType.link => 'Website Link',
        NoteElementType.youtube => 'YouTube',
        NoteElementType.drawing => 'Drawing',
      };

  IconData get icon => switch (this) {
        NoteElementType.text => Icons.article_outlined,
        NoteElementType.sticky => Icons.sticky_note_2_outlined,
        NoteElementType.image => Icons.image_outlined,
        NoteElementType.audio => Icons.mic_none_rounded,
        NoteElementType.table => Icons.table_chart_outlined,
        NoteElementType.timer => Icons.hourglass_bottom_rounded,
        NoteElementType.link => Icons.link_rounded,
        NoteElementType.youtube => Icons.play_circle_outline_rounded,
        NoteElementType.drawing => Icons.draw_outlined,
      };
}

/// Validates that a URL is strictly http:// or https:// with a non-empty host.
Uri? parseSafeHttpUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return null;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return null;
  if (uri.host.trim().isEmpty || !uri.host.contains('.')) return null;
  return uri;
}

/// Extracts a YouTube video ID from standard watch URLs, youtu.be links, and Shorts.
/// Returns null for non-YouTube URLs or unsupported YouTube paths (channels, home, etc.).
String? extractYouTubeVideoId(String raw) {
  final uri = parseSafeHttpUrl(raw);
  if (uri == null) return null;
  final host = uri.host.toLowerCase().replaceFirst(RegExp(r'^www\.'), '');
  String? candidate;
  if (host == 'youtu.be') {
    if (uri.pathSegments.isNotEmpty) candidate = uri.pathSegments.first;
  } else if (host == 'youtube.com' || host == 'm.youtube.com' || host == 'music.youtube.com') {
    if (uri.path == '/watch') {
      candidate = uri.queryParameters['v'];
    } else if (uri.pathSegments.length >= 2 &&
        (uri.pathSegments.first == 'shorts' ||
            uri.pathSegments.first == 'embed' ||
            uri.pathSegments.first == 'live')) {
      candidate = uri.pathSegments[1];
    }
  }
  if (candidate == null) return null;
  final cleaned = candidate.trim();
  if (!RegExp(r'^[a-zA-Z0-9_-]{11}$').hasMatch(cleaned)) return null;
  return cleaned;
}

String newNoteUuid() {
  final rand = math.Random.secure();
  final bytes = List<int>.generate(16, (_) => rand.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

/// Visual styling properties stored inside element_data['style'].
class NoteElementStyle {
  final int? backgroundColor;
  final int? textColor;
  final double fontSize;
  final bool bold;
  final bool italic;
  final bool underline;
  final bool strikethrough;
  final String textAlign; // left, center, right
  final int? borderColor;
  final double borderWidth;
  final double cornerRadius;
  final double padding;
  final double opacity;
  final bool shadow;

  const NoteElementStyle({
    this.backgroundColor,
    this.textColor,
    this.fontSize = 15,
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strikethrough = false,
    this.textAlign = 'left',
    this.borderColor,
    this.borderWidth = 1.0,
    this.cornerRadius = 18,
    this.padding = 14,
    this.opacity = 1.0,
    this.shadow = true,
  });

  TextAlign get flutterTextAlign => switch (textAlign) {
        'center' => TextAlign.center,
        'right' => TextAlign.right,
        _ => TextAlign.left,
      };

  NoteElementStyle copyWith({
    int? backgroundColor,
    bool clearBg = false,
    int? textColor,
    bool clearText = false,
    double? fontSize,
    bool? bold,
    bool? italic,
    bool? underline,
    bool? strikethrough,
    String? textAlign,
    int? borderColor,
    bool clearBorder = false,
    double? borderWidth,
    double? cornerRadius,
    double? padding,
    double? opacity,
    bool? shadow,
  }) =>
      NoteElementStyle(
        backgroundColor: clearBg ? null : (backgroundColor ?? this.backgroundColor),
        textColor: clearText ? null : (textColor ?? this.textColor),
        fontSize: fontSize ?? this.fontSize,
        bold: bold ?? this.bold,
        italic: italic ?? this.italic,
        underline: underline ?? this.underline,
        strikethrough: strikethrough ?? this.strikethrough,
        textAlign: textAlign ?? this.textAlign,
        borderColor: clearBorder ? null : (borderColor ?? this.borderColor),
        borderWidth: borderWidth ?? this.borderWidth,
        cornerRadius: cornerRadius ?? this.cornerRadius,
        padding: padding ?? this.padding,
        opacity: opacity ?? this.opacity,
        shadow: shadow ?? this.shadow,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'backgroundColor': backgroundColor,
        'textColor': textColor,
        'fontSize': fontSize,
        'bold': bold,
        'italic': italic,
        'underline': underline,
        'strikethrough': strikethrough,
        'textAlign': textAlign,
        'borderColor': borderColor,
        'borderWidth': borderWidth,
        'cornerRadius': cornerRadius,
        'padding': padding,
        'opacity': opacity,
        'shadow': shadow,
      };

  factory NoteElementStyle.fromJson(
    Map<String, dynamic>? json, {
    double defaultCornerRadius = 18,
    double defaultPadding = 14,
    bool defaultShadow = true,
  }) {
    if (json == null) {
      return NoteElementStyle(
        cornerRadius: defaultCornerRadius,
        padding: defaultPadding,
        shadow: defaultShadow,
      );
    }
    return NoteElementStyle(
      backgroundColor: (json['backgroundColor'] as num?)?.toInt(),
      textColor: (json['textColor'] as num?)?.toInt(),
      fontSize: ((json['fontSize'] as num?)?.toDouble() ?? 15).clamp(10, 42).toDouble(),
      bold: json['bold'] == true,
      italic: json['italic'] == true,
      underline: json['underline'] == true,
      strikethrough: json['strikethrough'] == true,
      textAlign: '${json['textAlign'] ?? 'left'}',
      borderColor: (json['borderColor'] as num?)?.toInt(),
      borderWidth: ((json['borderWidth'] as num?)?.toDouble() ?? 1.0).clamp(0, 8).toDouble(),
      cornerRadius: ((json['cornerRadius'] as num?)?.toDouble() ?? defaultCornerRadius).clamp(0, 40).toDouble(),
      padding: ((json['padding'] as num?)?.toDouble() ?? defaultPadding).clamp(4, 36).toDouble(),
      opacity: ((json['opacity'] as num?)?.toDouble() ?? 1.0).clamp(0.2, 1.0).toDouble(),
      shadow: json.containsKey('shadow') ? json['shadow'] == true : defaultShadow,
    );
  }
}

/// Structured vector stroke for pen, pencil, and highlighter drawings.
class NoteStroke {
  final String id;
  final String tool; // pen, pencil, highlighter
  final int color;
  final double width;
  final double opacity;
  final List<Offset> points;

  const NoteStroke({
    required this.id,
    required this.tool,
    required this.color,
    required this.width,
    required this.opacity,
    required this.points,
  });

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'tool': tool,
        'color': color,
        'width': width,
        'opacity': opacity,
        'points': [for (final p in points) [double.parse(p.dx.toStringAsFixed(1)), double.parse(p.dy.toStringAsFixed(1))]],
      };

  factory NoteStroke.fromJson(Map<String, dynamic> json) {
    final rawPoints = (json['points'] as List?) ?? const [];
    final parsed = <Offset>[];
    for (final pt in rawPoints) {
      if (pt is List && pt.length >= 2) {
        parsed.add(Offset((pt[0] as num).toDouble(), (pt[1] as num).toDouble()));
      }
    }
    return NoteStroke(
      id: '${json['id'] ?? newNoteUuid()}',
      tool: '${json['tool'] ?? 'pen'}',
      color: (json['color'] as num?)?.toInt() ?? 0xFF8E7CFF,
      width: ((json['width'] as num?)?.toDouble() ?? 3.5).clamp(1, 32).toDouble(),
      opacity: ((json['opacity'] as num?)?.toDouble() ?? 1.0).clamp(0.1, 1.0).toDouble(),
      points: parsed,
    );
  }
}

/// Visual board metadata (stored in `note_boards`).
class NoteBoard {
  final String id;
  final String userId;
  final String title;
  final String description;
  final String folder;
  final List<String> tags;
  final int? coverColor;
  final String? coverStoragePath;
  final String? coverLocalPath;
  final double canvasWidth;
  final double canvasHeight;
  final int? canvasBackground;
  final String canvasGrid; // dots, lines, none
  final bool archived;
  final DateTime createdAt;
  final DateTime updatedAt;

  const NoteBoard({
    required this.id,
    required this.userId,
    required this.title,
    this.description = '',
    this.folder = 'General',
    this.tags = const [],
    this.coverColor,
    this.coverStoragePath,
    this.coverLocalPath,
    this.canvasWidth = 3200,
    this.canvasHeight = 2400,
    this.canvasBackground,
    this.canvasGrid = 'dots',
    this.archived = false,
    required this.createdAt,
    required this.updatedAt,
  });

  NoteBoard copyWith({
    String? title,
    String? description,
    String? folder,
    List<String>? tags,
    int? coverColor,
    bool clearCoverColor = false,
    String? coverStoragePath,
    bool clearCoverStorage = false,
    String? coverLocalPath,
    double? canvasWidth,
    double? canvasHeight,
    int? canvasBackground,
    bool clearCanvasBackground = false,
    String? canvasGrid,
    bool? archived,
    DateTime? updatedAt,
  }) =>
      NoteBoard(
        id: id,
        userId: userId,
        title: title ?? this.title,
        description: description ?? this.description,
        folder: folder ?? this.folder,
        tags: tags ?? this.tags,
        coverColor: clearCoverColor ? null : (coverColor ?? this.coverColor),
        coverStoragePath: clearCoverStorage ? null : (coverStoragePath ?? this.coverStoragePath),
        coverLocalPath: clearCoverStorage ? null : (coverLocalPath ?? this.coverLocalPath),
        canvasWidth: canvasWidth ?? this.canvasWidth,
        canvasHeight: canvasHeight ?? this.canvasHeight,
        canvasBackground: clearCanvasBackground ? null : (canvasBackground ?? this.canvasBackground),
        canvasGrid: canvasGrid ?? this.canvasGrid,
        archived: archived ?? this.archived,
        createdAt: createdAt,
        updatedAt: updatedAt ?? DateTime.now(),
      );

  Map<String, dynamic> toRow() => <String, dynamic>{
        'id': id,
        'user_id': userId,
        'title': title,
        'description': description,
        'folder': folder,
        'tags': tags,
        'cover_data': <String, dynamic>{
          'color': coverColor,
          'storage_path': coverStoragePath,
          'local_path': coverLocalPath,
        },
        'canvas_width': canvasWidth,
        'canvas_height': canvasHeight,
        'canvas_background': <String, dynamic>{
          'color': canvasBackground,
          'grid': canvasGrid,
        },
        'archived': archived,
        'created_at': createdAt.toUtc().toIso8601String(),
        'updated_at': updatedAt.toUtc().toIso8601String(),
      };

  factory NoteBoard.fromRow(Map<String, dynamic> row) {
    final cover = row['cover_data'] is Map ? Map<String, dynamic>.from(row['cover_data'] as Map) : const <String, dynamic>{};
    final bgMap = row['canvas_background'] is Map ? Map<String, dynamic>.from(row['canvas_background'] as Map) : const <String, dynamic>{};
    final rawTags = row['tags'];
    final parsedTags = rawTags is List ? rawTags.map((e) => '$e'.trim()).where((e) => e.isNotEmpty).toList() : <String>[];
    return NoteBoard(
      id: '${row['id']}',
      userId: '${row['user_id'] ?? ''}',
      title: '${row['title'] ?? 'Untitled Note'}',
      description: '${row['description'] ?? ''}',
      folder: '${row['folder'] ?? 'General'}'.trim().isEmpty ? 'General' : '${row['folder']}',
      tags: parsedTags,
      coverColor: (cover['color'] as num?)?.toInt(),
      coverStoragePath: cover['storage_path']?.toString(),
      coverLocalPath: cover['local_path']?.toString(),
      canvasWidth: ((row['canvas_width'] as num?)?.toDouble() ?? 3200).clamp(1600, 32000).toDouble(),
      canvasHeight: ((row['canvas_height'] as num?)?.toDouble() ?? 2400).clamp(1200, 24000).toDouble(),
      canvasBackground: (bgMap['color'] as num?)?.toInt(),
      canvasGrid: '${bgMap['grid'] ?? 'dots'}',
      archived: row['archived'] == true,
      createdAt: DateTime.tryParse('${row['created_at']}')?.toLocal() ?? DateTime.now(),
      updatedAt: DateTime.tryParse('${row['updated_at']}')?.toLocal() ?? DateTime.now(),
    );
  }
}

/// Independent positioned, resizable element on a NoteBoard (stored in `note_elements`).
class NoteElement {
  final String id;
  final String noteId;
  final String userId;
  final NoteElementType type;
  final double x;
  final double y;
  final double width;
  final double height;
  final int zIndex;
  final bool locked;
  final String? groupId;
  final Map<String, dynamic> data;
  final DateTime createdAt;
  final DateTime updatedAt;

  const NoteElement({
    required this.id,
    required this.noteId,
    required this.userId,
    required this.type,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.zIndex = 0,
    this.locked = false,
    this.groupId,
    this.data = const <String, dynamic>{},
    required this.createdAt,
    required this.updatedAt,
  });

  NoteElementStyle get style => NoteElementStyle.fromJson(
        data['style'] is Map ? Map<String, dynamic>.from(data['style'] as Map) : null,
        defaultCornerRadius: type == NoteElementType.table ? 0 : 18,
        defaultPadding: type == NoteElementType.table ? 10 : 14,
        defaultShadow: type != NoteElementType.table,
      );

  NoteElement copyWith({
    double? x,
    double? y,
    double? width,
    double? height,
    int? zIndex,
    bool? locked,
    String? groupId,
    bool clearGroup = false,
    Map<String, dynamic>? data,
    DateTime? updatedAt,
  }) =>
      NoteElement(
        id: id,
        noteId: noteId,
        userId: userId,
        type: type,
        x: x ?? this.x,
        y: y ?? this.y,
        width: width ?? this.width,
        height: height ?? this.height,
        zIndex: zIndex ?? this.zIndex,
        locked: locked ?? this.locked,
        groupId: clearGroup ? null : (groupId ?? this.groupId),
        data: data ?? this.data,
        createdAt: createdAt,
        updatedAt: updatedAt ?? DateTime.now(),
      );

  NoteElement withStyle(NoteElementStyle nextStyle) => copyWith(
        data: <String, dynamic>{...data, 'style': nextStyle.toJson()},
      );

  Map<String, dynamic> toRow() => <String, dynamic>{
        'id': id,
        'note_id': noteId,
        'user_id': userId,
        'element_type': type.wire,
        'position_x': double.parse(x.toStringAsFixed(1)),
        'position_y': double.parse(y.toStringAsFixed(1)),
        'width': double.parse(width.toStringAsFixed(1)),
        'height': double.parse(height.toStringAsFixed(1)),
        'z_index': zIndex,
        'element_data': <String, dynamic>{
          ...data,
          '_locked': locked,
          '_group_id': groupId,
        },
        'created_at': createdAt.toUtc().toIso8601String(),
        'updated_at': updatedAt.toUtc().toIso8601String(),
      };

  factory NoteElement.fromRow(Map<String, dynamic> row) {
    final rawData = row['element_data'] is Map ? Map<String, dynamic>.from(row['element_data'] as Map) : <String, dynamic>{};
    final isLocked = rawData['_locked'] == true;
    final grp = rawData['_group_id']?.toString();
    return NoteElement(
      id: '${row['id']}',
      noteId: '${row['note_id']}',
      userId: '${row['user_id'] ?? ''}',
      type: NoteElementTypeX.fromWire(row['element_type']?.toString()),
      x: ((row['position_x'] as num?)?.toDouble() ?? 120).clamp(0, 6000).toDouble(),
      y: ((row['position_y'] as num?)?.toDouble() ?? 120).clamp(0, 4800).toDouble(),
      width: ((row['width'] as num?)?.toDouble() ?? 260).clamp(110, 2400).toDouble(),
      height: ((row['height'] as num?)?.toDouble() ?? 180).clamp(72, 2000).toDouble(),
      zIndex: (row['z_index'] as num?)?.toInt() ?? 0,
      locked: isLocked,
      groupId: (grp == null || grp.isEmpty) ? null : grp,
      data: rawData,
      createdAt: DateTime.tryParse('${row['created_at']}')?.toLocal() ?? DateTime.now(),
      updatedAt: DateTime.tryParse('${row['updated_at']}')?.toLocal() ?? DateTime.now(),
    );
  }

  /// Extracts searchable plain text from any element type for Notes homepage & in-canvas search.
  String searchableText() {
    final buf = StringBuffer();
    void add(dynamic v) {
      if (v == null) return;
      final s = '$v'.trim();
      if (s.isNotEmpty) buf.write(' $s');
    }
    for (final key in const [
      'heading',
      'text',
      'caption',
      'title',
      'subtitle',
      'description',
      'body',
      'notes',
      'url',
      'domain',
      'channel',
      'label',
      'fileName',
      'file_name',
    ]) {
      add(data[key]);
    }
    if (data['headers'] is List) {
      for (final h in data['headers'] as List) {
        add(h);
      }
    }
    if (data['columns'] is List) {
      for (final c in data['columns'] as List) {
        add(c);
      }
    }
    if (data['checklist'] is List) {
      for (final item in data['checklist'] as List) {
        if (item is Map) {
          add(item['text']);
        } else {
          add(item);
        }
      }
    }
    if (data['items'] is List) {
      for (final item in data['items'] as List) {
        if (item is Map) {
          add(item['text'] ?? item['title'] ?? item['label']);
        } else {
          add(item);
        }
      }
    }
    if (data['rows'] is List) {
      for (final r in data['rows'] as List) {
        if (r is List) {
          for (final cell in r) {
            add(cell);
          }
        } else {
          add(r);
        }
      }
    }
    return buf.toString().toLowerCase();
  }
}

/// Deep-copied canvas state snapshot for Undo / Redo.
class NoteCanvasSnapshot {
  final List<NoteElement> elements;
  final List<NoteStroke> strokes;
  const NoteCanvasSnapshot({required this.elements, required this.strokes});

  NoteCanvasSnapshot clone() => NoteCanvasSnapshot(
        elements: elements
            .map((e) => NoteElement.fromRow(jsonDecode(jsonEncode(e.toRow())) as Map<String, dynamic>))
            .toList(),
        strokes: strokes
            .map((s) => NoteStroke.fromJson(jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>))
            .toList(),
      );
}

/// Media asset metadata (stored in `note_assets`, file binary stored privately in Supabase Storage).
class NoteAsset {
  final String id;
  final String noteId;
  final String userId;
  final String? elementId;
  final String storagePath;
  final String assetType; // image, audio, cover
  final String fileName;
  final String mimeType;
  final int fileSize;
  final int? durationMs;
  final DateTime createdAt;

  const NoteAsset({
    required this.id,
    required this.noteId,
    required this.userId,
    this.elementId,
    required this.storagePath,
    required this.assetType,
    required this.fileName,
    required this.mimeType,
    this.fileSize = 0,
    this.durationMs,
    required this.createdAt,
  });

  Map<String, dynamic> toRow() => <String, dynamic>{
        'id': id,
        'note_id': noteId,
        'user_id': userId,
        'element_id': elementId,
        'storage_path': storagePath,
        'asset_type': assetType,
        'file_name': fileName,
        'mime_type': mimeType,
        'file_size': fileSize,
        'duration_ms': durationMs,
        'created_at': createdAt.toUtc().toIso8601String(),
      };

  factory NoteAsset.fromRow(Map<String, dynamic> row) => NoteAsset(
        id: '${row['id']}',
        noteId: '${row['note_id']}',
        userId: '${row['user_id'] ?? ''}',
        elementId: row['element_id']?.toString(),
        storagePath: '${row['storage_path'] ?? ''}',
        assetType: '${row['asset_type'] ?? 'image'}',
        fileName: '${row['file_name'] ?? 'file'}',
        mimeType: '${row['mime_type'] ?? 'application/octet-stream'}',
        fileSize: (row['file_size'] as num?)?.toInt() ?? 0,
        durationMs: (row['duration_ms'] as num?)?.toInt(),
        createdAt: DateTime.tryParse('${row['created_at']}')?.toLocal() ?? DateTime.now(),
      );
}
