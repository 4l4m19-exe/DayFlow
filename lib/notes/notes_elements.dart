import 'dart:async';
import 'dart:io';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'notes_models.dart';
import 'notes_repository.dart';

Color noteOnColor(Color c) => c.computeLuminance() > 0.44 ? const Color(0xFF121826) : Colors.white;

Future<void> launchExternalSafeUrl(BuildContext context, String rawUrl) async {
  final uri = parseSafeHttpUrl(rawUrl);
  if (uri == null) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Invalid link. Only http:// and https:// URLs are supported.')));
    }
    return;
  }
  try {
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not open this link on your device.')));
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not open link: $e')));
    }
  }
}

/// Vector drawing painter supporting pen, pencil, and highlighter strokes.
class NoteDrawingPainter extends CustomPainter {
  final List<NoteStroke> strokes;
  final NoteStroke? activeStroke;

  static final Map<String, ({Path path, Rect bounds, int pointCount})> _strokeCache = {};

  const NoteDrawingPainter({required this.strokes, this.activeStroke});

  ({Path path, Rect bounds, int pointCount}) _resolveStroke(NoteStroke s) {
    final existing = _strokeCache[s.id];
    if (existing != null && existing.pointCount == s.points.length) {
      return existing;
    }
    var minX = s.points.first.dx;
    var maxX = minX;
    var minY = s.points.first.dy;
    var maxY = minY;
    final path = Path()..moveTo(s.points.first.dx, s.points.first.dy);
    if (s.points.length > 1) {
      for (var i = 1; i < s.points.length - 1; i++) {
        final p = s.points[i];
        if (p.dx < minX) minX = p.dx;
        if (p.dx > maxX) maxX = p.dx;
        if (p.dy < minY) minY = p.dy;
        if (p.dy > maxY) maxY = p.dy;
        final mid = Offset((p.dx + s.points[i + 1].dx) / 2, (p.dy + s.points[i + 1].dy) / 2);
        path.quadraticBezierTo(p.dx, p.dy, mid.dx, mid.dy);
      }
      final last = s.points.last;
      if (last.dx < minX) minX = last.dx;
      if (last.dx > maxX) maxX = last.dx;
      if (last.dy < minY) minY = last.dy;
      if (last.dy > maxY) maxY = last.dy;
      path.lineTo(last.dx, last.dy);
    }
    final pad = s.width + 8;
    final entry = (path: path, bounds: Rect.fromLTRB(minX - pad, minY - pad, maxX + pad, maxY + pad), pointCount: s.points.length);
    if (_strokeCache.length > 600) _strokeCache.clear();
    _strokeCache[s.id] = entry;
    return entry;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final clip = canvas.getLocalClipBounds().inflate(64);
    for (final s in strokes) {
      _paintStroke(canvas, s, clip);
    }
    if (activeStroke != null) {
      _paintStroke(canvas, activeStroke!, clip);
    }
  }

  void _paintStroke(Canvas canvas, NoteStroke s, Rect clip) {
    if (s.points.isEmpty) return;
    final cached = _resolveStroke(s);
    if (!cached.bounds.overlaps(clip)) return;
    final paint = Paint()
      ..color = Color(s.color).withValues(alpha: s.opacity)
      ..strokeWidth = s.width
      ..style = PaintingStyle.stroke
      ..strokeCap = s.tool == 'highlighter' ? StrokeCap.square : StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    if (s.tool == 'pencil') {
      paint.color = Color(s.color).withValues(alpha: (s.opacity * 0.72).clamp(0.15, 0.85));
    }
    if (s.points.length == 1) {
      canvas.drawCircle(s.points.first, s.width / 2, paint..style = PaintingStyle.fill);
      return;
    }
    canvas.drawPath(cached.path, paint);
  }

  @override
  bool shouldRepaint(covariant NoteDrawingPainter oldDelegate) =>
      oldDelegate.strokes != strokes || oldDelegate.activeStroke != activeStroke;
}

/// Master dispatcher rendering any NoteElement inside its styled frame.
class NoteElementCard extends StatelessWidget {
  final NoteElement element;
  final bool selected;
  final bool previewMode;
  final bool simplifiedLod;
  final bool viewOnly;
  final ValueChanged<NoteElement> onChanged;
  final VoidCallback onSelect;
  final VoidCallback? onOpenImageFullScreen;
  final VoidCallback? onReplaceImage;
  final VoidCallback? onReplaceAudio;

  const NoteElementCard({
    super.key,
    required this.element,
    required this.selected,
    this.previewMode = false,
    this.simplifiedLod = false,
    this.viewOnly = false,
    required this.onChanged,
    required this.onSelect,
    this.onOpenImageFullScreen,
    this.onReplaceImage,
    this.onReplaceAudio,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final st = element.style;
    final isSticky = element.type == NoteElementType.sticky;
    final isPlainTable = element.type == NoteElementType.table;
    final isPlainText = element.type == NoteElementType.text && element.data['show_card'] == false;
    final hideChrome = isPlainTable || isPlainText;
    final defaultBg = isSticky
        ? (theme.brightness == Brightness.light ? const Color(0xFFFFF3B0) : const Color(0xFF4A3F1B))
        : scheme.surface;
    final cardBg = hideChrome
        ? Colors.transparent
        : (st.backgroundColor != null ? Color(st.backgroundColor!) : defaultBg);
    final textCol = st.textColor != null
        ? Color(st.textColor!)
        : (hideChrome ? scheme.onSurface : noteOnColor(cardBg));
    final borderCol = selected
        ? scheme.primary
        : st.borderColor != null
            ? Color(st.borderColor!)
            : scheme.onSurface.withValues(alpha: theme.brightness == Brightness.light ? .12 : .10);

    return Opacity(
      opacity: st.opacity,
      child: Container(
        width: element.width,
        height: element.height,
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(hideChrome ? 12 : st.cornerRadius),
          border: hideChrome
              ? (selected ? Border.all(color: scheme.primary, width: 1.8) : null)
              : Border.all(
                  color: borderCol,
                  width: selected ? 2.2 : st.borderWidth,
                ),
          boxShadow: (!hideChrome && st.shadow)
              ? [
                  BoxShadow(
                    color: (selected ? scheme.primary : Colors.black).withValues(alpha: selected ? .24 : (theme.brightness == Brightness.light ? .08 : .30)),
                    blurRadius: selected ? 18 : 12,
                    offset: const Offset(0, 5),
                  ),
                ]
              : null,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(isPlainTable ? 0 : (st.cornerRadius - 1).clamp(0, 40).toDouble()),
          child: simplifiedLod
              ? _buildLodShell(scheme, textCol)
              : switch (element.type) {
            NoteElementType.text => _NoteTextCardBody(
                element: element,
                selected: selected,
                previewMode: previewMode,
                textColor: textCol,
                onChanged: onChanged,
                onSelect: onSelect,
              ),
            NoteElementType.sticky => _NoteStickyBody(
                element: element,
                selected: selected,
                previewMode: previewMode,
                textColor: textCol,
                onChanged: onChanged,
                onSelect: onSelect,
              ),
            NoteElementType.image => _NoteImageBody(
                element: element,
                textColor: textCol,
                onChanged: onChanged,
                onOpenFullScreen: onOpenImageFullScreen,
                onReplace: onReplaceImage,
              ),
            NoteElementType.audio => _NoteAudioBody(
                element: element,
                textColor: textCol,
                onChanged: onChanged,
                onReplace: onReplaceAudio,
              ),
            NoteElementType.table => _NoteTableBody(
                element: element,
                selected: selected,
                previewMode: previewMode,
                textColor: textCol,
                onChanged: onChanged,
                onSelect: onSelect,
              ),
            NoteElementType.timer => _NoteTimerBody(
                element: element,
                textColor: textCol,
                onChanged: onChanged,
              ),
            NoteElementType.link => _NoteLinkBody(
                element: element,
                selected: selected || viewOnly,
                textColor: textCol,
                onSelect: onSelect,
              ),
            NoteElementType.youtube => _NoteYouTubeBody(
                element: element,
                textColor: textCol,
              ),
            NoteElementType.drawing => Center(
                child: Icon(Icons.draw_outlined, color: textCol.withValues(alpha: .5)),
              ),
          },
        ),
      ),
    );
  }

  Widget _buildLodShell(ColorScheme scheme, Color textCol) {
    final title = '${element.data['heading'] ?? element.data['label'] ?? element.data['title'] ?? element.data['text'] ?? element.type.label}'.trim();
    return Container(
      color: element.type == NoteElementType.table ? scheme.surface.withValues(alpha: .85) : null,
      padding: const EdgeInsets.all(14),
      alignment: Alignment.topLeft,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(element.type.icon, size: 22, color: scheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title.isEmpty ? element.type.label : title,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: textCol, fontWeight: FontWeight.w800, fontSize: 16),
            ),
          ),
        ],
      ),
    );
  }
}

/// A. Rich Text Card with inline editing, heading/subheading/body, lists, checklists & clickable links.
class _NoteTextCardBody extends StatefulWidget {
  final NoteElement element;
  final bool selected;
  final bool previewMode;
  final Color textColor;
  final ValueChanged<NoteElement> onChanged;
  final VoidCallback onSelect;

  const _NoteTextCardBody({
    required this.element,
    required this.selected,
    this.previewMode = false,
    required this.textColor,
    required this.onChanged,
    required this.onSelect,
  });

  @override
  State<_NoteTextCardBody> createState() => _NoteTextCardBodyState();
}

class _NoteTextCardBodyState extends State<_NoteTextCardBody> {
  late final TextEditingController _headingCtrl;
  late final TextEditingController _bodyCtrl;
  late final TextEditingController _newCheckCtrl;

  @override
  void initState() {
    super.initState();
    _headingCtrl = TextEditingController(text: '${widget.element.data['heading'] ?? ''}');
    _bodyCtrl = TextEditingController(text: '${widget.element.data['text'] ?? ''}');
    _newCheckCtrl = TextEditingController();
  }

  @override
  void didUpdateWidget(covariant _NoteTextCardBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextHeading = '${widget.element.data['heading'] ?? ''}';
    final nextBody = '${widget.element.data['text'] ?? ''}';
    if (_headingCtrl.text != nextHeading) _headingCtrl.text = nextHeading;
    if (_bodyCtrl.text != nextBody) _bodyCtrl.text = nextBody;
    if (oldWidget.selected && !widget.selected) {
      FocusManager.instance.primaryFocus?.unfocus();
    }
  }

  @override
  void dispose() {
    _headingCtrl.dispose();
    _bodyCtrl.dispose();
    _newCheckCtrl.dispose();
    super.dispose();
  }

  void _emit(Map<String, dynamic> patch, {bool autoGrow = false}) {
    final nextData = <String, dynamic>{...widget.element.data, ...patch};
    if (!autoGrow) {
      widget.onChanged(widget.element.copyWith(data: nextData));
      return;
    }
    final nextHeight = _estimateRequiredHeight(
      heading: '${nextData['heading'] ?? ''}',
      body: '${nextData['text'] ?? ''}',
      checklistCount: ((nextData['checklist'] as List?) ?? const []).length,
      showCard: nextData['show_card'] != false,
    );
    widget.onChanged(widget.element.copyWith(
      height: nextHeight > widget.element.height ? nextHeight : widget.element.height,
      data: nextData,
    ));
  }

  double _estimateRequiredHeight({
    required String heading,
    required String body,
    required int checklistCount,
    required bool showCard,
  }) {
    final st = widget.element.style;
    final mode = '${widget.element.data['block_type'] ?? 'body'}';
    final bodySize = mode == 'heading' ? st.fontSize + 6 : mode == 'subheading' ? st.fontSize + 3 : st.fontSize;
    final hPad = showCard ? st.padding * 2 : 12.0;
    final vPad = showCard ? st.padding * 2 : 8.0;
    final maxW = (widget.element.width - hPad - 4).clamp(80.0, 1200.0);

    final tp = TextPainter(
      text: TextSpan(
        text: body.isEmpty ? ' ' : body,
        style: TextStyle(fontSize: bodySize, height: 1.4, fontWeight: st.bold ? FontWeight.w800 : FontWeight.w500),
      ),
      textDirection: Directionality.of(context),
    )..layout(maxWidth: maxW);

    var h = vPad + tp.height + 18.0;
    if (widget.selected && !widget.previewMode && !widget.element.locked) h += 34.0;
    if (heading.trim().isNotEmpty || (widget.selected && !widget.previewMode)) h += (st.fontSize + 14.0);
    if (checklistCount > 0) h += 10.0 + checklistCount * 38.0;
    return h.clamp(68.0, 1400.0).toDouble();
  }

  void _insertListPrefix(String prefix) {
    final current = _bodyCtrl.text;
    final next = current.isEmpty ? prefix : '$current\n$prefix';
    _bodyCtrl.text = next;
    _bodyCtrl.selection = TextSelection.collapsed(offset: next.length);
    _emit({'text': next}, autoGrow: true);
  }

  void _insertNumberedList() {
    final current = _bodyCtrl.text;
    var nextNum = 1;
    if (current.isNotEmpty) {
      final lines = current.split('\n');
      for (var i = lines.length - 1; i >= 0; i--) {
        final m = RegExp(r'^\s*(\d+)\.\s').firstMatch(lines[i]);
        if (m != null) {
          nextNum = (int.tryParse(m.group(1) ?? '0') ?? 0) + 1;
          break;
        }
        if (lines[i].trim().isNotEmpty) break;
      }
    }
    _insertListPrefix('$nextNum. ');
  }

  void _handleBodyTextChanged(String next) {
    final prev = '${widget.element.data['text'] ?? ''}';
    final sel = _bodyCtrl.selection.baseOffset;
    if (next.length == prev.length + 1 && sel > 0 && sel <= next.length && next[sel - 1] == '\n') {
      final beforeNewline = next.substring(0, sel - 1);
      final lastLineStart = beforeNewline.lastIndexOf('\n') + 1;
      final lastLine = beforeNewline.substring(lastLineStart);

      final numMatch = RegExp(r'^(\d+)\.\s(.*)$').firstMatch(lastLine);
      if (numMatch != null) {
        final n = int.tryParse(numMatch.group(1) ?? '1') ?? 1;
        final rest = numMatch.group(2) ?? '';
        if (rest.trim().isEmpty) {
          // Pressed Enter on empty numbered line -> exit list
          final cleaned = next.substring(0, lastLineStart) + next.substring(sel);
          _bodyCtrl.value = TextEditingValue(text: cleaned, selection: TextSelection.collapsed(offset: lastLineStart));
          _emit({'text': cleaned}, autoGrow: true);
          return;
        }
        final ins = '${n + 1}. ';
        final updated = next.substring(0, sel) + ins + next.substring(sel);
        _bodyCtrl.value = TextEditingValue(text: updated, selection: TextSelection.collapsed(offset: sel + ins.length));
        _emit({'text': updated}, autoGrow: true);
        return;
      }

      if (lastLine.startsWith('• ')) {
        final rest = lastLine.substring(2);
        if (rest.trim().isEmpty) {
          final cleaned = next.substring(0, lastLineStart) + next.substring(sel);
          _bodyCtrl.value = TextEditingValue(text: cleaned, selection: TextSelection.collapsed(offset: lastLineStart));
          _emit({'text': cleaned}, autoGrow: true);
          return;
        }
        const ins = '• ';
        final updated = next.substring(0, sel) + ins + next.substring(sel);
        _bodyCtrl.value = TextEditingValue(text: updated, selection: TextSelection.collapsed(offset: sel + ins.length));
        _emit({'text': updated}, autoGrow: true);
        return;
      }
    }
    _emit({'text': next}, autoGrow: true);
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.element.style;
    final mode = '${widget.element.data['block_type'] ?? 'body'}'; // heading, subheading, body
    final checklist = ((widget.element.data['checklist'] as List?) ?? const [])
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList();
    final decorations = <TextDecoration>[
      if (st.underline) TextDecoration.underline,
      if (st.strikethrough) TextDecoration.lineThrough,
    ];
    final bodySize = mode == 'heading' ? st.fontSize + 6 : mode == 'subheading' ? st.fontSize + 3 : st.fontSize;
    final bodyWeight = mode == 'heading' ? FontWeight.w900 : mode == 'subheading' ? FontWeight.w800 : (st.bold ? FontWeight.w800 : FontWeight.w500);
    final urlMatches = RegExp(r'https?://[^\s]+').allMatches(_bodyCtrl.text).map((m) => m.group(0)!).toList();

    final isPlainText = widget.element.data['show_card'] == false;
    final isEditingView = widget.selected && !widget.previewMode && !widget.element.locked;
    final showTitle = isEditingView || _headingCtrl.text.trim().isNotEmpty;

    return Padding(
      padding: isPlainText ? const EdgeInsets.symmetric(horizontal: 6, vertical: 4) : EdgeInsets.all(st.padding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (isEditingView)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _miniFmtBtn('H1', mode == 'heading', () => _emit({'block_type': mode == 'heading' ? 'body' : 'heading'})),
                    _miniFmtBtn('H2', mode == 'subheading', () => _emit({'block_type': mode == 'subheading' ? 'body' : 'subheading'})),
                    _miniFmtBtn('B', st.bold, () => widget.onChanged(widget.element.withStyle(st.copyWith(bold: !st.bold)))),
                    _miniFmtBtn('I', st.italic, () => widget.onChanged(widget.element.withStyle(st.copyWith(italic: !st.italic)))),
                    _miniFmtBtn('U', st.underline, () => widget.onChanged(widget.element.withStyle(st.copyWith(underline: !st.underline)))),
                    _miniFmtBtn('S', st.strikethrough, () => widget.onChanged(widget.element.withStyle(st.copyWith(strikethrough: !st.strikethrough)))),
                    _miniFmtIcon(Icons.format_list_bulleted_rounded, () => _insertListPrefix('• ')),
                    _miniFmtIcon(Icons.format_list_numbered_rounded, _insertNumberedList),
                    _miniFmtIcon(Icons.check_box_outlined, () {
                      final next = [...checklist, {'id': newNoteUuid(), 'text': 'New item', 'done': false}];
                      _emit({'checklist': next}, autoGrow: true);
                    }),
                    _miniFmtBtn(
                      isPlainText ? 'Plain' : 'Card',
                      !isPlainText,
                      () => _emit({'show_card': isPlainText}),
                    ),
                  ],
                ),
              ),
            ),
          if (showTitle)
            isEditingView
                ? TextField(
                    controller: _headingCtrl,
                    readOnly: widget.element.locked,
                    onTap: widget.onSelect,
                    textAlign: st.flutterTextAlign,
                    style: TextStyle(
                      color: widget.textColor,
                      fontSize: st.fontSize + 3,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -.3,
                    ),
                    onChanged: (v) => _emit({'heading': v}, autoGrow: true),
                    decoration: InputDecoration(
                      isDense: true,
                      filled: false,
                      hintText: 'Title (optional)',
                      hintStyle: TextStyle(color: widget.textColor.withValues(alpha: .38), fontWeight: FontWeight.w700),
                      contentPadding: const EdgeInsets.only(bottom: 4),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                    ),
                  )
                : Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      _headingCtrl.text,
                      textAlign: st.flutterTextAlign,
                      style: TextStyle(
                        color: widget.textColor,
                        fontSize: st.fontSize + 3,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -.3,
                      ),
                    ),
                  ),
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (isEditingView)
                    TextField(
                      controller: _bodyCtrl,
                      readOnly: widget.element.locked,
                      onTap: widget.onSelect,
                      maxLines: null,
                      textAlign: st.flutterTextAlign,
                      style: TextStyle(
                        color: widget.textColor.withValues(alpha: .92),
                        fontSize: bodySize,
                        fontWeight: bodyWeight,
                        fontStyle: st.italic ? FontStyle.italic : FontStyle.normal,
                        decoration: TextDecoration.combine(decorations),
                        height: 1.4,
                      ),
                      onChanged: _handleBodyTextChanged,
                      decoration: InputDecoration(
                        isDense: true,
                        filled: false,
                        hintText: 'Write your note…',
                        hintStyle: TextStyle(color: widget.textColor.withValues(alpha: .40)),
                        contentPadding: EdgeInsets.zero,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                      ),
                    )
                  else
                    Text(
                      _bodyCtrl.text.isEmpty ? 'Write your note…' : _bodyCtrl.text,
                      textAlign: st.flutterTextAlign,
                      style: TextStyle(
                        color: _bodyCtrl.text.isEmpty ? widget.textColor.withValues(alpha: .40) : widget.textColor.withValues(alpha: .92),
                        fontSize: bodySize,
                        fontWeight: bodyWeight,
                        fontStyle: st.italic ? FontStyle.italic : FontStyle.normal,
                        decoration: TextDecoration.combine(decorations),
                        height: 1.4,
                      ),
                    ),
                  if (checklist.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    for (var i = 0; i < checklist.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: widget.element.locked
                                  ? null
                                  : () {
                                      final next = [...checklist];
                                      final wasDone = next[i]['done'] == true;
                                      next[i] = {...next[i], 'done': !wasDone};
                                      _emit({'checklist': next});
                                    },
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 160),
                                width: 20,
                                height: 20,
                                decoration: BoxDecoration(
                                  color: checklist[i]['done'] == true
                                      ? Theme.of(context).colorScheme.primary
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: checklist[i]['done'] == true
                                        ? Theme.of(context).colorScheme.primary
                                        : widget.textColor.withValues(alpha: .42),
                                    width: 1.8,
                                  ),
                                ),
                                child: checklist[i]['done'] == true
                                    ? Icon(
                                        Icons.check_rounded,
                                        size: 14,
                                        color: noteOnColor(Theme.of(context).colorScheme.primary),
                                      )
                                    : null,
                              ),
                            ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: isEditingView
                                  ? TextFormField(
                                      key: ValueKey('${widget.element.id}_chk_${checklist[i]['id'] ?? i}_${checklist.length}'),
                                      initialValue: '${checklist[i]['text'] ?? ''}',
                                      readOnly: widget.element.locked,
                                      onTap: widget.onSelect,
                                      style: TextStyle(
                                        fontSize: (st.fontSize - 0.5).clamp(11.0, 26.0),
                                        fontWeight: checklist[i]['done'] == true ? FontWeight.w500 : FontWeight.w600,
                                        color: checklist[i]['done'] == true ? widget.textColor.withValues(alpha: .46) : widget.textColor.withValues(alpha: .94),
                                        decoration: checklist[i]['done'] == true ? TextDecoration.lineThrough : null,
                                        decorationColor: widget.textColor.withValues(alpha: .46),
                                      ),
                                      decoration: const InputDecoration(
                                        isDense: true,
                                        filled: false,
                                        contentPadding: EdgeInsets.symmetric(vertical: 5),
                                        border: InputBorder.none,
                                        enabledBorder: InputBorder.none,
                                        focusedBorder: InputBorder.none,
                                      ),
                                      onChanged: (v) {
                                        final next = [...checklist];
                                        next[i] = {...next[i], 'text': v};
                                        _emit({'checklist': next});
                                      },
                                    )
                                  : Padding(
                                      padding: const EdgeInsets.symmetric(vertical: 5),
                                      child: Text(
                                        '${checklist[i]['text'] ?? ''}',
                                        style: TextStyle(
                                          fontSize: (st.fontSize - 0.5).clamp(11.0, 26.0),
                                          fontWeight: checklist[i]['done'] == true ? FontWeight.w500 : FontWeight.w600,
                                          color: checklist[i]['done'] == true ? widget.textColor.withValues(alpha: .46) : widget.textColor.withValues(alpha: .94),
                                          decoration: checklist[i]['done'] == true ? TextDecoration.lineThrough : null,
                                          decorationColor: widget.textColor.withValues(alpha: .46),
                                        ),
                                      ),
                                    ),
                            ),
                            if (isEditingView)
                              InkWell(
                                borderRadius: BorderRadius.circular(999),
                                onTap: () {
                                  final next = [...checklist]..removeAt(i);
                                  _emit({'checklist': next});
                                },
                                child: Padding(
                                  padding: const EdgeInsets.all(4),
                                  child: Icon(Icons.close_rounded, size: 15, color: widget.textColor.withValues(alpha: .48)),
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                  if (urlMatches.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final u in urlMatches.take(3))
                          InkWell(
                            onTap: () => launchExternalSafeUrl(context, u),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: Theme.of(context).colorScheme.primary.withValues(alpha: .15),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.open_in_new_rounded, size: 12, color: Theme.of(context).colorScheme.primary),
                                  const SizedBox(width: 4),
                                  Text(
                                    Uri.tryParse(u)?.host ?? 'Open link',
                                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.primary),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _miniFmtBtn(String label, bool active, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(right: 4),
        child: InkWell(
          borderRadius: BorderRadius.circular(7),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: active ? Theme.of(context).colorScheme.primary.withValues(alpha: .22) : widget.textColor.withValues(alpha: .08),
              borderRadius: BorderRadius.circular(7),
            ),
            child: Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: active ? Theme.of(context).colorScheme.primary : widget.textColor)),
          ),
        ),
      );

  Widget _miniFmtIcon(IconData icon, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(right: 4),
        child: InkWell(
          borderRadius: BorderRadius.circular(7),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(color: widget.textColor.withValues(alpha: .08), borderRadius: BorderRadius.circular(7)),
            child: Icon(icon, size: 14, color: widget.textColor),
          ),
        ),
      );
}

/// B. Sticky Note element.
class _NoteStickyBody extends StatefulWidget {
  final NoteElement element;
  final bool selected;
  final bool previewMode;
  final Color textColor;
  final ValueChanged<NoteElement> onChanged;
  final VoidCallback onSelect;

  const _NoteStickyBody({
    required this.element,
    required this.selected,
    this.previewMode = false,
    required this.textColor,
    required this.onChanged,
    required this.onSelect,
  });

  @override
  State<_NoteStickyBody> createState() => _NoteStickyBodyState();
}

class _NoteStickyBodyState extends State<_NoteStickyBody> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: '${widget.element.data['text'] ?? ''}');
  }

  @override
  void didUpdateWidget(covariant _NoteStickyBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = '${widget.element.data['text'] ?? ''}';
    if (_ctrl.text != next) _ctrl.text = next;
    if (oldWidget.selected && !widget.selected) {
      FocusManager.instance.primaryFocus?.unfocus();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  static const _quickColors = <int>[
    0xFFFFF3B0,
    0xFFD8F3DC,
    0xFFFFD6E0,
    0xFFD6ECFF,
    0xFFE9D8FD,
    0xFF4A3F1B,
  ];

  @override
  Widget build(BuildContext context) {
    final st = widget.element.style;
    final showColorBar = widget.selected && !widget.previewMode && !widget.element.locked;
    return Stack(
      children: [
        Padding(
          padding: EdgeInsets.all(st.padding),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showColorBar)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      for (final c in _quickColors)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(999),
                            onTap: () => widget.onChanged(widget.element.withStyle(st.copyWith(backgroundColor: c))),
                            child: Container(
                              width: 18,
                              height: 18,
                              decoration: BoxDecoration(
                                color: Color(c),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: st.backgroundColor == c ? Theme.of(context).colorScheme.primary : Colors.black.withValues(alpha: .22),
                                  width: st.backgroundColor == c ? 2.2 : 1,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              Expanded(
                child: showColorBar
                    ? TextField(
                        controller: _ctrl,
                        readOnly: widget.element.locked,
                        onTap: widget.onSelect,
                        maxLines: null,
                        expands: true,
                        textAlign: st.flutterTextAlign,
                        style: TextStyle(
                          color: widget.textColor,
                          fontSize: st.fontSize,
                          fontWeight: st.bold ? FontWeight.w800 : FontWeight.w600,
                          fontStyle: st.italic ? FontStyle.italic : FontStyle.normal,
                          height: 1.35,
                        ),
                        onChanged: (v) => widget.onChanged(widget.element.copyWith(data: <String, dynamic>{...widget.element.data, 'text': v})),
                        decoration: InputDecoration(
                          filled: false,
                          hintText: 'Sticky note…',
                          hintStyle: TextStyle(color: widget.textColor.withValues(alpha: .42)),
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          contentPadding: EdgeInsets.zero,
                        ),
                      )
                    : SingleChildScrollView(
                        child: Text(
                          _ctrl.text.isEmpty ? 'Sticky note…' : _ctrl.text,
                          textAlign: st.flutterTextAlign,
                          style: TextStyle(
                            color: _ctrl.text.isEmpty ? widget.textColor.withValues(alpha: .42) : widget.textColor,
                            fontSize: st.fontSize,
                            fontWeight: st.bold ? FontWeight.w800 : FontWeight.w600,
                            fontStyle: st.italic ? FontStyle.italic : FontStyle.normal,
                            height: 1.35,
                          ),
                        ),
                      ),
              ),
            ],
          ),
        ),
        Positioned(
          top: 0,
          right: 0,
          child: Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: .08),
              borderRadius: const BorderRadius.only(bottomLeft: Radius.circular(8)),
            ),
          ),
        ),
      ],
    );
  }
}

/// C & D. Image / Camera Attachment element backed by private Supabase Storage.
class _NoteImageBody extends StatefulWidget {
  final NoteElement element;
  final Color textColor;
  final ValueChanged<NoteElement> onChanged;
  final VoidCallback? onOpenFullScreen;
  final VoidCallback? onReplace;

  const _NoteImageBody({
    required this.element,
    required this.textColor,
    required this.onChanged,
    this.onOpenFullScreen,
    this.onReplace,
  });

  @override
  State<_NoteImageBody> createState() => _NoteImageBodyState();
}

class _NoteImageBodyState extends State<_NoteImageBody> {
  String? _signedUrl;
  bool _retrying = false;

  @override
  void initState() {
    super.initState();
    _resolveUrl();
  }

  @override
  void didUpdateWidget(covariant _NoteImageBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.element.data['storage_path'] != widget.element.data['storage_path']) {
      _resolveUrl();
    }
  }

  Future<void> _resolveUrl() async {
    final path = widget.element.data['storage_path']?.toString();
    if (path == null || path.isEmpty) return;
    final url = await NotesRepository.getSignedMediaUrl(path);
    if (mounted) setState(() => _signedUrl = url);
  }

  Future<void> _retryUpload() async {
    final localPath = widget.element.data['local_path']?.toString();
    final storagePath = widget.element.data['storage_path']?.toString();
    if (localPath == null || storagePath == null || _retrying) return;
    setState(() => _retrying = true);
    final ok = await NotesRepository.retryMediaUpload(
      localPath: localPath,
      storagePath: storagePath,
      mimeType: '${widget.element.data['mime_type'] ?? 'image/jpeg'}',
      noteId: widget.element.noteId,
      elementId: widget.element.id,
      assetType: 'image',
    );
    if (mounted) {
      setState(() => _retrying = false);
      if (ok) {
        widget.onChanged(widget.element.copyWith(data: <String, dynamic>{...widget.element.data, 'upload_status': 'uploaded'}));
        _resolveUrl();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final localPath = widget.element.data['local_path']?.toString();
    final hasLocal = localPath != null && localPath.isNotEmpty && File(localPath).existsSync();
    final uploadStatus = '${widget.element.data['upload_status'] ?? 'uploaded'}';
    final caption = '${widget.element.data['caption'] ?? ''}';
    final fitMode = '${widget.element.data['fit'] ?? 'cover'}';
    final boxFit = fitMode == 'contain' ? BoxFit.contain : BoxFit.cover;

    final decodeW = (widget.element.width * 2).round().clamp(220, 960);
    Widget imageView;
    if (hasLocal) {
      imageView = Image.file(File(localPath), fit: boxFit, width: double.infinity, height: double.infinity, cacheWidth: decodeW);
    } else if (_signedUrl != null) {
      imageView = Image.network(
        _signedUrl!,
        fit: boxFit,
        width: double.infinity,
        height: double.infinity,
        cacheWidth: decodeW,
        errorBuilder: (_, __, ___) => Center(child: Icon(Icons.broken_image_outlined, color: widget.textColor.withValues(alpha: .5), size: 32)),
      );
    } else {
      imageView = Center(child: Icon(Icons.image_outlined, color: widget.textColor.withValues(alpha: .4), size: 34));
    }

    return Column(
      children: [
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              GestureDetector(onDoubleTap: widget.onOpenFullScreen, child: imageView),
              Positioned(
                top: 8,
                right: 8,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (uploadStatus != 'uploaded')
                      InkWell(
                        onTap: _retryUpload,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(color: Colors.black.withValues(alpha: .72), borderRadius: BorderRadius.circular(999)),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _retrying
                                  ? const SizedBox(width: 11, height: 11, child: CircularProgressIndicator(strokeWidth: 1.8, color: Colors.white))
                                  : const Icon(Icons.cloud_upload_outlined, size: 13, color: Colors.amberAccent),
                              const SizedBox(width: 4),
                              Text(_retrying ? 'Syncing' : 'Retry', style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w700)),
                            ],
                          ),
                        ),
                      ),
                    const SizedBox(width: 4),
                    if (widget.onOpenFullScreen != null)
                      InkWell(
                        onTap: widget.onOpenFullScreen,
                        child: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(color: Colors.black.withValues(alpha: .58), shape: BoxShape.circle),
                          child: const Icon(Icons.fullscreen_rounded, size: 15, color: Colors.white),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (caption.isNotEmpty || widget.onReplace != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            color: widget.textColor.withValues(alpha: .04),
            child: Text(
              caption.isEmpty ? 'Double-tap to view full screen' : caption,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, color: widget.textColor.withValues(alpha: caption.isEmpty ? .45 : .82), fontWeight: FontWeight.w600),
            ),
          ),
      ],
    );
  }
}

/// E. Audio Note Playback Element backed by private Supabase Storage + local offline fallback.
class _NoteAudioBody extends StatefulWidget {
  final NoteElement element;
  final Color textColor;
  final ValueChanged<NoteElement> onChanged;
  final VoidCallback? onReplace;

  const _NoteAudioBody({
    required this.element,
    required this.textColor,
    required this.onChanged,
    this.onReplace,
  });

  @override
  State<_NoteAudioBody> createState() => _NoteAudioBodyState();
}

class _NoteAudioBodyState extends State<_NoteAudioBody> {
  final AudioPlayer _player = AudioPlayer();
  bool _playing = false;
  bool _loadingAudio = false;
  bool _retrying = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  StreamSubscription<PlayerState>? _stateSub;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;
  StreamSubscription<void>? _completeSub;

  @override
  void initState() {
    super.initState();
    final savedMs = (widget.element.data['duration_ms'] as num?)?.toInt() ?? 0;
    if (savedMs > 0) _duration = Duration(milliseconds: savedMs);
    _stateSub = _player.onPlayerStateChanged.listen((s) {
      if (mounted) setState(() => _playing = s == PlayerState.playing);
    });
    _posSub = _player.onPositionChanged.listen((p) {
      if (mounted) setState(() => _position = p);
    });
    _durSub = _player.onDurationChanged.listen((d) {
      if (mounted && d.inMilliseconds > 0) setState(() => _duration = d);
    });
    _completeSub = _player.onPlayerComplete.listen((_) {
      if (mounted) setState(() { _playing = false; _position = Duration.zero; });
    });
  }

  @override
  void dispose() {
    _stateSub?.cancel();
    _posSub?.cancel();
    _durSub?.cancel();
    _completeSub?.cancel();
    _player.dispose();
    super.dispose();
  }

  Future<void> _togglePlay() async {
    if (_playing) {
      await _player.pause();
      return;
    }
    setState(() => _loadingAudio = true);
    try {
      final localPath = widget.element.data['local_path']?.toString();
      if (localPath != null && localPath.isNotEmpty && File(localPath).existsSync()) {
        await _player.play(DeviceFileSource(localPath));
      } else {
        final storagePath = widget.element.data['storage_path']?.toString();
        final signed = await NotesRepository.getSignedMediaUrl(storagePath);
        if (signed == null) throw Exception('Audio file is unavailable offline.');
        await _player.play(UrlSource(signed));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not play audio: $e')));
      }
    } finally {
      if (mounted) setState(() => _loadingAudio = false);
    }
  }

  Future<void> _retryUpload() async {
    final localPath = widget.element.data['local_path']?.toString();
    final storagePath = widget.element.data['storage_path']?.toString();
    if (localPath == null || storagePath == null || _retrying) return;
    setState(() => _retrying = true);
    final ok = await NotesRepository.retryMediaUpload(
      localPath: localPath,
      storagePath: storagePath,
      mimeType: '${widget.element.data['mime_type'] ?? 'audio/mp4'}',
      noteId: widget.element.noteId,
      elementId: widget.element.id,
      assetType: 'audio',
    );
    if (mounted) {
      setState(() => _retrying = false);
      if (ok) {
        widget.onChanged(widget.element.copyWith(data: <String, dynamic>{...widget.element.data, 'upload_status': 'uploaded'}));
      }
    }
  }

  String _fmt(Duration d) {
    final m = d.inMinutes.toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final title = '${widget.element.data['title'] ?? 'Audio Note'}';
    final recordedAt = DateTime.tryParse('${widget.element.data['recorded_at']}')?.toLocal();
    final uploadStatus = '${widget.element.data['upload_status'] ?? 'uploaded'}';
    final totalMs = _duration.inMilliseconds > 0 ? _duration.inMilliseconds : 1;
    final progress = (_position.inMilliseconds / totalMs).clamp(0.0, 1.0).toDouble();

    return Padding(
      padding: EdgeInsets.all(widget.element.style.padding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: _loadingAudio ? null : _togglePlay,
                child: Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
                  child: _loadingAudio
                      ? Padding(padding: const EdgeInsets.all(11), child: CircularProgressIndicator(strokeWidth: 2, color: noteOnColor(accent)))
                      : Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: noteOnColor(accent)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: widget.textColor, fontWeight: FontWeight.w800, fontSize: 13.5)),
                    Text(
                      recordedAt != null ? DateFormat('d MMM, h:mm a').format(recordedAt) : 'Voice recording',
                      style: TextStyle(color: widget.textColor.withValues(alpha: .58), fontSize: 11),
                    ),
                  ],
                ),
              ),
              if (uploadStatus != 'uploaded')
                InkWell(
                  onTap: _retryUpload,
                  child: Icon(_retrying ? Icons.sync_rounded : Icons.cloud_upload_outlined, size: 18, color: Colors.amber),
                ),
            ],
          ),
          Column(
            children: [
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 4,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                ),
                child: Slider(
                  value: progress,
                  onChanged: (v) async {
                    if (_duration.inMilliseconds > 0) {
                      await _player.seek(Duration(milliseconds: (_duration.inMilliseconds * v).round()));
                    }
                  },
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(_fmt(_position), style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: widget.textColor.withValues(alpha: .65))),
                  Text(_fmt(_duration), style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: widget.textColor.withValues(alpha: .65))),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// F. Editable Table Element with dynamic rows, columns, cell editing, alignment & column width.
class _NoteTableBody extends StatelessWidget {
  final NoteElement element;
  final bool selected;
  final bool previewMode;
  final Color textColor;
  final ValueChanged<NoteElement> onChanged;
  final VoidCallback onSelect;

  const _NoteTableBody({
    required this.element,
    required this.selected,
    this.previewMode = false,
    required this.textColor,
    required this.onChanged,
    required this.onSelect,
  });

  List<List<String>> _rows() {
    final raw = element.data['rows'];
    if (raw is List && raw.isNotEmpty) {
      final parsed = raw.map((r) => r is List ? r.map((c) => '$c').toList() : <String>['$r']).where((r) => r.isNotEmpty).toList();
      if (parsed.isNotEmpty) {
        final cols = parsed.first.length;
        return parsed.map((r) => r.length == cols ? r : (r.length > cols ? r.sublist(0, cols) : [...r, ...List<String>.filled(cols - r.length, '')])).toList();
      }
    }
    return <List<String>>[
      ['Column 1', 'Column 2', 'Column 3'],
      ['', '', ''],
      ['', '', ''],
    ];
  }

  void _updateRows(List<List<String>> rows, {bool autoResize = false, double? nextColWidth}) {
    final colCount = rows.isNotEmpty ? rows.first.length : 1;
    final colW = (nextColWidth ?? ((element.data['col_width'] as num?)?.toDouble() ?? 116)).clamp(76.0, 240.0).toDouble();
    final nextData = <String, dynamic>{...element.data, 'rows': rows, 'col_width': colW};
    if (!autoResize) {
      onChanged(element.copyWith(data: nextData));
      return;
    }
    final neededW = (colCount * colW + 4).clamp(180.0, 1200.0).toDouble();
    final neededH = (rows.length * 44.0 + (selected ? 40.0 : 4.0)).clamp(110.0, 1200.0).toDouble();
    onChanged(element.copyWith(
      width: neededW,
      height: neededH,
      data: nextData,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows();
    final colCount = rows.first.length;
    final colWidth = ((element.data['col_width'] as num?)?.toDouble() ?? 116).clamp(76, 240).toDouble();
    final st = element.style;
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final headerBg = Color.alphaBlend(scheme.primary.withValues(alpha: isDark ? .26 : .14), scheme.surface);
    final cellBg = st.backgroundColor != null ? Color(st.backgroundColor!) : (isDark ? const Color(0xFF121626) : scheme.surface);
    final altCellBg = Color.alphaBlend(scheme.onSurface.withValues(alpha: isDark ? .035 : .025), cellBg);
    final outerBorderCol = st.borderColor != null ? Color(st.borderColor!) : scheme.onSurface.withValues(alpha: isDark ? .20 : .16);
    final innerBorderCol = st.borderColor != null ? Color(st.borderColor!).withValues(alpha: .55) : scheme.onSurface.withValues(alpha: isDark ? .11 : .10);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (selected && !previewMode && !element.locked)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _tblBtn(context, '+ Row', () {
                    _updateRows([...rows, List<String>.filled(colCount, '')], autoResize: true);
                  }),
                  _tblBtn(context, '- Row', () {
                    if (rows.length > 2) _updateRows(rows.sublist(0, rows.length - 1), autoResize: true);
                  }),
                  _tblBtn(context, '+ Col', () {
                    _updateRows([
                      for (var i = 0; i < rows.length; i++) [...rows[i], i == 0 ? 'Col ${colCount + 1}' : ''],
                    ], autoResize: true);
                  }),
                  _tblBtn(context, '- Col', () {
                    if (colCount > 1) {
                      _updateRows([for (final r in rows) r.sublist(0, r.length - 1)], autoResize: true);
                    }
                  }),
                  _tblBtn(context, 'W-', () {
                    _updateRows(rows, autoResize: true, nextColWidth: (colWidth - 16).clamp(76.0, 240.0).toDouble());
                  }),
                  _tblBtn(context, 'W+', () {
                    _updateRows(rows, autoResize: true, nextColWidth: (colWidth + 16).clamp(76.0, 240.0).toDouble());
                  }),
                ],
              ),
            ),
          ),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.vertical,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Container(
                decoration: BoxDecoration(
                  color: cellBg,
                  borderRadius: BorderRadius.circular(st.cornerRadius),
                  border: st.borderWidth > 0 ? Border.all(color: outerBorderCol, width: st.borderWidth.clamp(0.5, 6.0)) : null,
                  boxShadow: st.shadow
                      ? [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: isDark ? .28 : .10),
                            blurRadius: 12,
                            offset: const Offset(0, 4),
                          ),
                        ]
                      : null,
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular((st.cornerRadius - st.borderWidth).clamp(0.0, 40.0)),
                  child: Table(
                    defaultColumnWidth: FixedColumnWidth(colWidth),
                    border: TableBorder.symmetric(
                      inside: BorderSide(color: innerBorderCol, width: st.borderWidth > 0 ? (st.borderWidth * 0.8).clamp(0.6, 3.0) : 0.8),
                    ),
                    children: [
                      for (var r = 0; r < rows.length; r++)
                        TableRow(
                          decoration: BoxDecoration(
                            color: r == 0 ? headerBg : (r.isOdd ? cellBg : altCellBg),
                            border: r == 0
                                ? Border(bottom: BorderSide(color: scheme.primary.withValues(alpha: .32), width: 1.2))
                                : null,
                          ),
                          children: [
                            for (var c = 0; c < rows[r].length; c++)
                              Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: st.padding.clamp(4.0, 24.0),
                                  vertical: (st.padding * 0.65).clamp(4.0, 18.0),
                                ),
                                child: (selected && !previewMode && !element.locked)
                                    ? TextFormField(
                                        key: ValueKey('${element.id}_${r}_${c}_${rows.length}_$colCount'),
                                        initialValue: rows[r][c],
                                        readOnly: element.locked,
                                        onTap: onSelect,
                                        textAlign: st.flutterTextAlign,
                                        style: TextStyle(
                                          fontSize: (r == 0 ? st.fontSize - 1.5 : st.fontSize - 1).clamp(11, 20).toDouble(),
                                          fontWeight: r == 0 ? FontWeight.w900 : FontWeight.w500,
                                          letterSpacing: r == 0 ? .2 : 0,
                                          color: r == 0 ? textColor : textColor.withValues(alpha: .9),
                                        ),
                                        decoration: InputDecoration(
                                          isDense: true,
                                          filled: false,
                                          hintText: r == 0 ? 'Header' : '',
                                          hintStyle: TextStyle(color: textColor.withValues(alpha: .3)),
                                          contentPadding: const EdgeInsets.symmetric(vertical: 3),
                                          border: InputBorder.none,
                                          enabledBorder: InputBorder.none,
                                          focusedBorder: InputBorder.none,
                                        ),
                                        onChanged: (val) {
                                          final copy = [for (final row in rows) [...row]];
                                          copy[r][c] = val;
                                          _updateRows(copy);
                                        },
                                      )
                                    : Padding(
                                        padding: const EdgeInsets.symmetric(vertical: 3),
                                        child: Text(
                                          rows[r][c].isEmpty && r == 0 ? 'Header' : rows[r][c],
                                          textAlign: st.flutterTextAlign,
                                          style: TextStyle(
                                            fontSize: (r == 0 ? st.fontSize - 1.5 : st.fontSize - 1).clamp(11, 20).toDouble(),
                                            fontWeight: r == 0 ? FontWeight.w900 : FontWeight.w500,
                                            letterSpacing: r == 0 ? .2 : 0,
                                            color: rows[r][c].isEmpty && r == 0
                                                ? textColor.withValues(alpha: .3)
                                                : (r == 0 ? textColor : textColor.withValues(alpha: .9)),
                                          ),
                                        ),
                                      ),
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _tblBtn(BuildContext context, String label, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(right: 5),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(color: Theme.of(context).colorScheme.primary.withValues(alpha: .14), borderRadius: BorderRadius.circular(8)),
            child: Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.primary)),
          ),
        ),
      );
}

/// G. Self-contained Timer & Target-Date Countdown Element.
/// Supports two modes inside `element_data['mode']`:
/// - `duration` (default): Start / Pause / Reset duration timer using persisted `end_at`.
/// - `date_countdown`: Live Days / Hours / Mins / Secs countdown to a target date (`target_at`).
/// Manages its own local 1-second Timer so ticking NEVER rebuilds the parent canvas!
class _NoteTimerBody extends StatefulWidget {
  final NoteElement element;
  final Color textColor;
  final ValueChanged<NoteElement> onChanged;

  const _NoteTimerBody({
    required this.element,
    required this.textColor,
    required this.onChanged,
  });

  @override
  State<_NoteTimerBody> createState() => _NoteTimerBodyState();
}

class _NoteTimerBodyState extends State<_NoteTimerBody> {
  Timer? _ticker;
  int _remainingSeconds = 1500;

  bool get _isDateCountdown => widget.element.data['mode'] == 'date_countdown';
  bool get _isRunning => widget.element.data['running'] == true && widget.element.data['end_at'] != null;
  int get _totalSeconds => ((widget.element.data['total_seconds'] as num?)?.toInt() ?? 1500).clamp(5, 86400).toInt();

  @override
  void initState() {
    super.initState();
    _syncFromElement();
  }

  @override
  void didUpdateWidget(covariant _NoteTimerBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.element.data['mode'] != widget.element.data['mode'] ||
        oldWidget.element.data['target_at'] != widget.element.data['target_at'] ||
        oldWidget.element.data['end_at'] != widget.element.data['end_at'] ||
        oldWidget.element.data['remaining_seconds'] != widget.element.data['remaining_seconds'] ||
        oldWidget.element.data['total_seconds'] != widget.element.data['total_seconds']) {
      _syncFromElement();
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  void _syncFromElement() {
    _ticker?.cancel();
    if (_isDateCountdown) {
      final target = DateTime.tryParse('${widget.element.data['target_at']}')?.toLocal();
      if (target != null) {
        _remainingSeconds = target.difference(DateTime.now()).inSeconds.clamp(0, 315360000).toInt();
        if (_remainingSeconds > 0) {
          _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
            if (!mounted) return;
            final left = target.difference(DateTime.now()).inSeconds;
            if (left <= 0) {
              _ticker?.cancel();
              HapticFeedback.heavyImpact();
              setState(() => _remainingSeconds = 0);
            } else {
              setState(() => _remainingSeconds = left);
            }
          });
        }
      } else {
        _remainingSeconds = 0;
      }
      return;
    }

    if (_isRunning) {
      final endAt = DateTime.tryParse('${widget.element.data['end_at']}')?.toLocal();
      if (endAt != null) {
        _remainingSeconds = endAt.difference(DateTime.now()).inSeconds.clamp(0, _totalSeconds).toInt();
        if (_remainingSeconds > 0) {
          _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
            if (!mounted) return;
            final left = endAt.difference(DateTime.now()).inSeconds;
            if (left <= 0) {
              _ticker?.cancel();
              HapticFeedback.heavyImpact();
              setState(() => _remainingSeconds = 0);
              widget.onChanged(widget.element.copyWith(data: <String, dynamic>{
                ...widget.element.data,
                'running': false,
                'end_at': null,
                'remaining_seconds': 0,
              }));
            } else {
              setState(() => _remainingSeconds = left);
            }
          });
        }
        return;
      }
    }
    _remainingSeconds = ((widget.element.data['remaining_seconds'] as num?)?.toInt() ?? _totalSeconds).clamp(0, _totalSeconds).toInt();
  }

  void _startOrPause() {
    if (_isRunning) {
      _ticker?.cancel();
      widget.onChanged(widget.element.copyWith(data: <String, dynamic>{
        ...widget.element.data,
        'running': false,
        'end_at': null,
        'remaining_seconds': _remainingSeconds,
      }));
    } else {
      final secs = _remainingSeconds <= 0 ? _totalSeconds : _remainingSeconds;
      final endAt = DateTime.now().add(Duration(seconds: secs));
      widget.onChanged(widget.element.copyWith(data: <String, dynamic>{
        ...widget.element.data,
        'running': true,
        'end_at': endAt.toUtc().toIso8601String(),
        'remaining_seconds': secs,
      }));
    }
  }

  void _reset() {
    _ticker?.cancel();
    setState(() => _remainingSeconds = _totalSeconds);
    widget.onChanged(widget.element.copyWith(data: <String, dynamic>{
      ...widget.element.data,
      'running': false,
      'end_at': null,
      'remaining_seconds': _totalSeconds,
    }));
  }

  Future<void> _editConfig() async {
    if (_isDateCountdown) {
      final initialTarget = DateTime.tryParse('${widget.element.data['target_at']}')?.toLocal() ?? DateTime.now().add(const Duration(days: 7));
      final picked = await showModalBottomSheet<({String label, DateTime target, bool alarmOnEnd, bool notify1h, bool notify1d})>(
        context: context,
        sheetAnimationStyle: DayFlowMotion.sheetAnimation(context),
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        builder: (_) => _CountdownEditorSheet(
          initialLabel: '${widget.element.data['label'] ?? 'Event Countdown'}',
          initialTarget: initialTarget,
          initialAlarmOnEnd: widget.element.data['alarm_on_end'] == true,
          initialNotify1h: widget.element.data['notify_1h'] == true,
          initialNotify1d: widget.element.data['notify_1d'] == true,
        ),
      );
      if (picked == null) return;
      widget.onChanged(widget.element.copyWith(data: <String, dynamic>{
        ...widget.element.data,
        'mode': 'date_countdown',
        'label': picked.label,
        'target_at': picked.target.toUtc().toIso8601String(),
        'alarm_on_end': picked.alarmOnEnd,
        'notify_1h': picked.notify1h,
        'notify_1d': picked.notify1d,
      }));
      Future<void>.delayed(const Duration(milliseconds: 350), () {
        NotesRepository.onCountdownAlertsChanged?.call();
      });
      return;
    }

    final picked = await showModalBottomSheet<({String label, int secs})>(
      context: context,
      sheetAnimationStyle: DayFlowMotion.sheetAnimation(context),
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      builder: (_) => _TimerEditorSheet(
        initialLabel: '${widget.element.data['label'] ?? 'Focus Timer'}',
        initialSeconds: _totalSeconds,
      ),
    );
    if (picked == null) return;
    widget.onChanged(widget.element.copyWith(data: <String, dynamic>{
      ...widget.element.data,
      'mode': 'duration',
      'label': picked.label,
      'total_seconds': picked.secs,
      'remaining_seconds': picked.secs,
      'running': false,
      'end_at': null,
    }));
  }

  String _fmt(int secs) {
    final h = secs ~/ 3600;
    final m = (secs % 3600) ~/ 60;
    final s = secs % 60;
    return h > 0
        ? '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}'
        : '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  Widget _unitBox(String val, String unit, Color accent, {bool highlight = false}) => Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          decoration: BoxDecoration(
            color: highlight ? accent.withValues(alpha: .16) : widget.textColor.withValues(alpha: .06),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: highlight ? accent.withValues(alpha: .38) : widget.textColor.withValues(alpha: .09),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                val,
                style: TextStyle(
                  fontSize: 21,
                  height: 1.05,
                  fontWeight: FontWeight.w900,
                  color: highlight ? accent : widget.textColor,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 4),
              Text(
                unit,
                style: TextStyle(
                  fontSize: 9,
                  letterSpacing: .9,
                  fontWeight: FontWeight.w800,
                  color: (highlight ? accent : widget.textColor).withValues(alpha: .62),
                ),
              ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final mint = Theme.of(context).colorScheme.secondary;
    final label = '${widget.element.data['label'] ?? (_isDateCountdown ? 'Countdown' : 'Focus Timer')}';

    if (_isDateCountdown) {
      final target = DateTime.tryParse('${widget.element.data['target_at']}')?.toLocal();
      final days = _remainingSeconds ~/ 86400;
      final hours = (_remainingSeconds % 86400) ~/ 3600;
      final mins = (_remainingSeconds % 3600) ~/ 60;
      final secs = _remainingSeconds % 60;
      return Padding(
        padding: EdgeInsets.all(widget.element.style.padding),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: .15),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(Icons.event_available_rounded, size: 15, color: accent),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: widget.textColor, fontWeight: FontWeight.w900, fontSize: 14.5, letterSpacing: -.2),
                  ),
                ),
                if (widget.element.data['alarm_on_end'] == true)
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Tooltip(
                      message: 'Alarm set when countdown ends',
                      child: Icon(Icons.alarm_on_rounded, size: 15, color: Colors.orange.shade400),
                    ),
                  ),
                if (widget.element.data['notify_1h'] == true || widget.element.data['notify_1d'] == true)
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Tooltip(
                      message: 'Countdown reminders active',
                      child: Icon(Icons.notifications_active_outlined, size: 15, color: accent),
                    ),
                  ),
                if (!widget.element.locked)
                  InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: _editConfig,
                    child: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: widget.textColor.withValues(alpha: .08),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(Icons.edit_rounded, size: 14, color: widget.textColor.withValues(alpha: .72)),
                    ),
                  ),
              ],
            ),
            if (_remainingSeconds <= 0)
              Container(
                padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
                decoration: BoxDecoration(
                  color: mint.withValues(alpha: .15),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: mint.withValues(alpha: .35)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.celebration_rounded, size: 18, color: mint),
                    const SizedBox(width: 8),
                    Text('TIME REACHED', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: mint, letterSpacing: .8)),
                  ],
                ),
              )
            else
              Row(
                children: [
                  _unitBox('$days', 'DAYS', accent, highlight: true),
                  const SizedBox(width: 6),
                  _unitBox(hours.toString().padLeft(2, '0'), 'HRS', accent),
                  const SizedBox(width: 6),
                  _unitBox(mins.toString().padLeft(2, '0'), 'MIN', accent),
                  const SizedBox(width: 6),
                  _unitBox(secs.toString().padLeft(2, '0'), 'SEC', accent),
                ],
              ),
            Align(
              alignment: Alignment.center,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: widget.textColor.withValues(alpha: .06),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.schedule_rounded, size: 12, color: accent),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        target != null ? DateFormat('EEE, d MMM • h:mm a').format(target) : 'Tap edit to set target date',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: widget.textColor.withValues(alpha: .7)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    final progress = (_totalSeconds <= 0 ? 0.0 : _remainingSeconds / _totalSeconds).clamp(0.0, 1.0).toDouble();
    final activeTone = _isRunning ? mint : accent;
    return Padding(
      padding: EdgeInsets.all(widget.element.style.padding),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: activeTone.withValues(alpha: .15),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(Icons.timer_rounded, size: 15, color: activeTone),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: widget.textColor, fontWeight: FontWeight.w900, fontSize: 14, letterSpacing: -.2),
                ),
              ),
              if (!widget.element.locked)
                InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: _editConfig,
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(color: widget.textColor.withValues(alpha: .08), shape: BoxShape.circle),
                    child: Icon(Icons.edit_rounded, size: 14, color: widget.textColor.withValues(alpha: .72)),
                  ),
                ),
            ],
          ),
          Center(
            child: Text(
              _fmt(_remainingSeconds),
              style: TextStyle(
                fontSize: 34,
                height: 1.05,
                fontWeight: FontWeight.w900,
                letterSpacing: -1.0,
                color: _remainingSeconds == 0 ? Colors.orange : widget.textColor,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 6,
              backgroundColor: widget.textColor.withValues(alpha: .10),
              color: activeTone,
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              FilledButton.tonalIcon(
                onPressed: _startOrPause,
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  minimumSize: const Size(96, 36),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
                ),
                icon: Icon(_isRunning ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 18),
                label: Text(_isRunning ? 'Pause' : 'Start', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800)),
              ),
              const SizedBox(width: 8),
              InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: _reset,
                child: Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(color: widget.textColor.withValues(alpha: .08), shape: BoxShape.circle),
                  child: Icon(Icons.restart_alt_rounded, size: 18, color: widget.textColor.withValues(alpha: .75)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// H. Website Link Card with metadata preview & external launch.
class _NoteLinkBody extends StatelessWidget {
  final NoteElement element;
  final bool selected;
  final Color textColor;
  final VoidCallback onSelect;

  const _NoteLinkBody({
    required this.element,
    required this.selected,
    required this.textColor,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final url = '${element.data['url'] ?? ''}';
    final title = '${element.data['title'] ?? ''}'.trim();
    final imageUrl = element.data['image_url']?.toString();
    final host = Uri.tryParse(url)?.host ?? url;
    final accent = Theme.of(context).colorScheme.primary;
    final isCompact = element.height < 110;

    return InkWell(
      onTap: () {
        if (!selected) {
          onSelect();
        } else {
          launchExternalSafeUrl(context, url);
        }
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!isCompact && imageUrl != null && imageUrl.startsWith('http'))
            Expanded(
              child: Image.network(
                imageUrl,
                fit: BoxFit.cover,
                cacheWidth: 640,
                errorBuilder: (_, __, ___) => Container(
                  color: accent.withValues(alpha: .10),
                  child: Center(child: Icon(Icons.public_rounded, color: accent, size: 30)),
                ),
              ),
            ),
          Padding(
            padding: EdgeInsets.all(isCompact ? 8 : 12),
            child: Row(
              children: [
                Container(
                  width: isCompact ? 28 : 34,
                  height: isCompact ? 28 : 34,
                  decoration: BoxDecoration(color: accent.withValues(alpha: .14), borderRadius: BorderRadius.circular(10)),
                  child: Icon(Icons.link_rounded, color: accent, size: isCompact ? 15 : 18),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title.isEmpty ? host : title,
                        maxLines: isCompact ? 1 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: textColor, fontWeight: FontWeight.w800, fontSize: isCompact ? 12.5 : 13.5),
                      ),
                      const SizedBox(height: 2),
                      Text(host, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: textColor.withValues(alpha: .6), fontSize: 11)),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => launchExternalSafeUrl(context, url),
                  child: Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(color: accent.withValues(alpha: .12), borderRadius: BorderRadius.circular(8)),
                    child: Icon(Icons.open_in_new_rounded, size: 15, color: accent),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// I. YouTube Embed Element (thumbnail preview -> tap to play embedded in WebView, plus Open in YouTube fallback).
class _NoteYouTubeBody extends StatefulWidget {
  final NoteElement element;
  final Color textColor;

  const _NoteYouTubeBody({required this.element, required this.textColor});

  @override
  State<_NoteYouTubeBody> createState() => _NoteYouTubeBodyState();
}

class _NoteYouTubeBodyState extends State<_NoteYouTubeBody> {
  static final ValueNotifier<String?> _activePlayerId = ValueNotifier<String?>(null);
  bool _playingInline = false;
  bool _embedFailed = false;
  WebViewController? _webCtrl;

  @override
  void initState() {
    super.initState();
    _activePlayerId.addListener(_onGlobalPlayerChanged);
  }

  @override
  void dispose() {
    _activePlayerId.removeListener(_onGlobalPlayerChanged);
    if (_activePlayerId.value == widget.element.id) {
      _activePlayerId.value = null;
    }
    super.dispose();
  }

  void _onGlobalPlayerChanged() {
    if (_playingInline && _activePlayerId.value != widget.element.id && mounted) {
      setState(() {
        _playingInline = false;
        _webCtrl = null;
      });
    }
  }

  void _startInlinePlay(String videoId) {
    _activePlayerId.value = widget.element.id;
    final embedUrl = 'https://www.youtube-nocookie.com/embed/$videoId?autoplay=1&playsinline=1&rel=0&modestbranding=1&enablejsapi=1&origin=https://www.youtube-nocookie.com';
    final html = '''
<!DOCTYPE html>
<html>
<head>
  <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0">
  <style>
    html, body { margin: 0; padding: 0; width: 100%; height: 100%; background: #000; overflow: hidden; }
    iframe { position: fixed; inset: 0; width: 100%; height: 100%; border: 0; }
  </style>
</head>
<body>
  <iframe
    src="$embedUrl"
    referrerpolicy="strict-origin-when-cross-origin"
    allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share"
    allowfullscreen>
  </iframe>
</body>
</html>
''';
    final ctrl = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..setNavigationDelegate(
        NavigationDelegate(
          onWebResourceError: (err) {
            if (err.isForMainFrame == true && mounted) {
              setState(() => _embedFailed = true);
            }
          },
        ),
      )
      ..loadHtmlString(html, baseUrl: 'https://www.youtube-nocookie.com');
    setState(() {
      _webCtrl = ctrl;
      _playingInline = true;
      _embedFailed = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final url = '${widget.element.data['url'] ?? ''}';
    final videoId = '${widget.element.data['video_id'] ?? extractYouTubeVideoId(url) ?? ''}';
    final title = '${widget.element.data['title'] ?? 'YouTube Video'}';
    final thumb = '${widget.element.data['thumbnail'] ?? (videoId.isNotEmpty ? 'https://img.youtube.com/vi/$videoId/hqdefault.jpg' : '')}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: _playingInline && _webCtrl != null && !_embedFailed
              ? WebViewWidget(controller: _webCtrl!)
              : _embedFailed
                  ? Container(
                      color: Colors.black87,
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.play_disabled_rounded, color: Colors.white70, size: 30),
                          const SizedBox(height: 8),
                          const Text('Embedded playback unavailable', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12.5)),
                          const SizedBox(height: 8),
                          FilledButton.tonalIcon(
                            onPressed: () => launchExternalSafeUrl(context, url),
                            icon: const Icon(Icons.open_in_new_rounded, size: 16),
                            label: const Text('Open in YouTube'),
                          ),
                        ],
                      ),
                    )
              : Stack(
                  fit: StackFit.expand,
                  children: [
                    if (thumb.startsWith('http'))
                      Image.network(
                        thumb,
                        fit: BoxFit.cover,
                        cacheWidth: 720,
                        errorBuilder: (_, __, ___) => Container(color: Colors.black87),
                      )
                    else
                      Container(color: Colors.black87),
                    Container(color: Colors.black.withValues(alpha: .28)),
                    Center(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: videoId.isEmpty ? () => launchExternalSafeUrl(context, url) : () => _startInlinePlay(videoId),
                        child: Container(
                          width: 54,
                          height: 54,
                          decoration: const BoxDecoration(color: Color(0xFFE62117), shape: BoxShape.circle),
                          child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 34),
                        ),
                      ),
                    ),
                  ],
                ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            children: [
              const Icon(Icons.play_circle_filled_rounded, color: Color(0xFFE62117), size: 18),
              const SizedBox(width: 7),
              Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: widget.textColor, fontWeight: FontWeight.w800, fontSize: 12.5))),
              if (_playingInline)
                InkWell(
                  onTap: () => setState(() => _playingInline = false),
                  child: Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: Icon(Icons.stop_circle_outlined, size: 18, color: widget.textColor.withValues(alpha: .7))),
                ),
              InkWell(
                onTap: () => launchExternalSafeUrl(context, url),
                child: Padding(padding: const EdgeInsets.only(left: 4), child: Icon(Icons.open_in_new_rounded, size: 16, color: widget.textColor.withValues(alpha: .7))),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Modal Audio Recorder sheet using `record` (supports Start, Pause, Resume, Stop, mic permission handling).
class NoteAudioRecorderSheet extends StatefulWidget {
  const NoteAudioRecorderSheet({super.key});
  @override
  State<NoteAudioRecorderSheet> createState() => _NoteAudioRecorderSheetState();
}

class _NoteAudioRecorderSheetState extends State<NoteAudioRecorderSheet> {
  final AudioRecorder _recorder = AudioRecorder();
  final TextEditingController _titleCtrl = TextEditingController(text: 'Voice note');
  bool _recording = false;
  bool _paused = false;
  int _elapsedSeconds = 0;
  Timer? _timer;
  String? _filePath;
  String? _error;

  @override
  void dispose() {
    _timer?.cancel();
    if (_recording) {
      unawaited(_recorder.stop().catchError((_) => null));
    }
    _titleCtrl.dispose();
    _recorder.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    setState(() => _error = null);
    try {
      final ok = await _recorder.hasPermission();
      if (!ok) {
        setState(() => _error = 'Microphone permission was denied. Enable it in Android App Settings.');
        return;
      }
      final dir = await getTemporaryDirectory();
      final outPath = '${dir.path}/dayflow_audio_${DateTime.now().millisecondsSinceEpoch}.m4a';
      await _recorder.start(const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 96000, sampleRate: 44100), path: outPath);
      _filePath = outPath;
      _elapsedSeconds = 0;
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted && _recording && !_paused) setState(() => _elapsedSeconds++);
      });
      setState(() {
        _recording = true;
        _paused = false;
      });
    } catch (e) {
      setState(() => _error = 'Could not start recording: $e');
    }
  }

  Future<void> _pauseOrResume() async {
    try {
      if (_paused) {
        await _recorder.resume();
        setState(() => _paused = false);
      } else {
        await _recorder.pause();
        setState(() => _paused = true);
      }
    } catch (e) {
      setState(() => _error = 'Could not ${_paused ? 'resume' : 'pause'}: $e');
    }
  }

  Future<void> _stopAndSave() async {
    _timer?.cancel();
    try {
      final path = await _recorder.stop() ?? _filePath;
      if (path == null || !File(path).existsSync()) {
        setState(() => _error = 'Recording file could not be saved.');
        return;
      }
      if (!mounted) return;
      Navigator.pop(context, (
        file: File(path),
        title: _titleCtrl.text.trim().isEmpty ? 'Voice note' : _titleCtrl.text.trim(),
        durationMs: (_elapsedSeconds * 1000).clamp(1000, 36000000),
      ));
    } catch (e) {
      setState(() => _error = 'Could not finish recording: $e');
    }
  }

  String _fmt(int s) => '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 4, 20, MediaQuery.of(context).viewInsets.bottom + 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Record Audio Note', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
            const SizedBox(height: 14),
            TextField(controller: _titleCtrl, decoration: const InputDecoration(labelText: 'Recording label', prefixIcon: Icon(Icons.mic_none_rounded))),
            const SizedBox(height: 20),
            Text(_fmt(_elapsedSeconds), style: const TextStyle(fontSize: 42, fontWeight: FontWeight.w900, letterSpacing: -1.2)),
            const SizedBox(height: 6),
            Text(_recording ? (_paused ? 'Paused' : 'Recording…') : 'Tap Start to begin recording', style: TextStyle(color: scheme.onSurface.withValues(alpha: .65))),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: scheme.error, fontWeight: FontWeight.w700, fontSize: 12.5)),
            ],
            const SizedBox(height: 20),
            if (!_recording)
              SizedBox(
                width: double.infinity,
                height: 50,
                child: FilledButton.icon(
                  onPressed: _start,
                  icon: const Icon(Icons.fiber_manual_record_rounded),
                  label: const Text('Start recording'),
                ),
              )
            else
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _pauseOrResume,
                      icon: Icon(_paused ? Icons.play_arrow_rounded : Icons.pause_rounded),
                      label: Text(_paused ? 'Resume' : 'Pause'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _stopAndSave,
                      icon: const Icon(Icons.stop_rounded),
                      label: const Text('Stop & Insert'),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}


class _CountdownEditorSheet extends StatefulWidget {
  final String initialLabel;
  final DateTime initialTarget;
  final bool initialAlarmOnEnd;
  final bool initialNotify1h;
  final bool initialNotify1d;
  const _CountdownEditorSheet({
    required this.initialLabel,
    required this.initialTarget,
    this.initialAlarmOnEnd = false,
    this.initialNotify1h = false,
    this.initialNotify1d = false,
  });

  @override
  State<_CountdownEditorSheet> createState() => _CountdownEditorSheetState();
}

class _CountdownEditorSheetState extends State<_CountdownEditorSheet> {
  late final TextEditingController _labelCtrl;
  late DateTime _target;
  late bool _alarmOnEnd;
  late bool _notify1h;
  late bool _notify1d;

  @override
  void initState() {
    super.initState();
    _labelCtrl = TextEditingController(text: widget.initialLabel);
    _target = widget.initialTarget;
    _alarmOnEnd = widget.initialAlarmOnEnd;
    _notify1h = widget.initialNotify1h;
    _notify1d = widget.initialNotify1d;
  }

  @override
  void dispose() {
    _labelCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _target,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (d != null && mounted) {
      setState(() => _target = DateTime(d.year, d.month, d.day, _target.hour, _target.minute));
    }
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_target),
    );
    if (t != null && mounted) {
      setState(() => _target = DateTime(_target.year, _target.month, _target.day, t.hour, t.minute));
    }
  }

  void _applyOffset(Duration delta) {
    final now = DateTime.now().add(delta);
    setState(() => _target = DateTime(now.year, now.month, now.day, _target.hour, _target.minute));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final outline = scheme.onSurface.withValues(alpha: .10);
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, MediaQuery.of(context).viewInsets.bottom + 24),
      child: SingleChildScrollView(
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
                    color: scheme.primary.withValues(alpha: .15),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(Icons.event_available_rounded, color: scheme.primary, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Edit Countdown', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
                      Text(
                        'Track days, hours, and minutes to a target date',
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
                  Text('COUNTDOWN TITLE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: .8, color: scheme.onSurface.withValues(alpha: .55))),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _labelCtrl,
                    textCapitalization: TextCapitalization.sentences,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                    decoration: const InputDecoration(
                      hintText: 'e.g. Launch day, Final exam, Trip',
                      prefixIcon: Icon(Icons.flag_outlined, size: 20),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Text('TARGET DATE & TIME', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: .8, color: scheme.onSurface.withValues(alpha: .55))),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  flex: 6,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(18),
                    onTap: _pickDate,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: outline),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: scheme.primary.withValues(alpha: .14),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(Icons.calendar_today_rounded, color: scheme.primary, size: 17),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Date', style: TextStyle(fontSize: 11, color: scheme.onSurface.withValues(alpha: .55), fontWeight: FontWeight.w700)),
                                Text(
                                  DateFormat('EEE, d MMM yyyy').format(_target),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 4,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(18),
                    onTap: _pickTime,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: outline),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: scheme.primary.withValues(alpha: .14),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(Icons.schedule_rounded, color: scheme.primary, size: 17),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Time', style: TextStyle(fontSize: 11, color: scheme.onSurface.withValues(alpha: .55), fontWeight: FontWeight.w700)),
                                Text(
                                  DateFormat('h:mm a').format(_target),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ActionChip(label: const Text('Tomorrow'), onPressed: () => _applyOffset(const Duration(days: 1))),
                ActionChip(label: const Text('+3 days'), onPressed: () => _applyOffset(const Duration(days: 3))),
                ActionChip(label: const Text('+1 week'), onPressed: () => _applyOffset(const Duration(days: 7))),
                ActionChip(label: const Text('+1 month'), onPressed: () => _applyOffset(const Duration(days: 30))),
              ],
            ),
            const SizedBox(height: 16),
            Text('ALERTS & REMINDERS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: .8, color: scheme.onSurface.withValues(alpha: .55))),
            const SizedBox(height: 8),
            Container(
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: outline),
              ),
              child: Column(
                children: [
                  SwitchListTile.adaptive(
                    dense: true,
                    secondary: Icon(Icons.alarm_on_rounded, color: _alarmOnEnd ? Colors.orange.shade400 : scheme.onSurface.withValues(alpha: .55), size: 20),
                    title: const Text('Alarm when countdown ends', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
                    subtitle: Text('Ring full-screen alarm at target time', style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: .58))),
                    value: _alarmOnEnd,
                    onChanged: (v) {
                      HapticFeedback.selectionClick();
                      setState(() => _alarmOnEnd = v);
                    },
                  ),
                  Divider(height: 1, indent: 52, color: outline),
                  SwitchListTile.adaptive(
                    dense: true,
                    secondary: Icon(Icons.notifications_active_outlined, color: _notify1h ? scheme.primary : scheme.onSurface.withValues(alpha: .55), size: 20),
                    title: const Text('Notify 1 hour before', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
                    value: _notify1h,
                    onChanged: (v) {
                      HapticFeedback.selectionClick();
                      setState(() => _notify1h = v);
                    },
                  ),
                  Divider(height: 1, indent: 52, color: outline),
                  SwitchListTile.adaptive(
                    dense: true,
                    secondary: Icon(Icons.event_note_outlined, color: _notify1d ? scheme.primary : scheme.onSurface.withValues(alpha: .55), size: 20),
                    title: const Text('Notify 1 day before', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
                    value: _notify1d,
                    onChanged: (v) {
                      HapticFeedback.selectionClick();
                      setState(() => _notify1d = v);
                    },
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
                    onPressed: () {
                      HapticFeedback.lightImpact();
                      Navigator.pop(context, (
                        label: _labelCtrl.text.trim().isEmpty ? 'Event Countdown' : _labelCtrl.text.trim(),
                        target: _target,
                        alarmOnEnd: _alarmOnEnd,
                        notify1h: _notify1h,
                        notify1d: _notify1d,
                      ));
                    },
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    ),
                    child: const Text('Save Countdown', style: TextStyle(fontWeight: FontWeight.w900)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _TimerEditorSheet extends StatefulWidget {
  final String initialLabel;
  final int initialSeconds;
  const _TimerEditorSheet({required this.initialLabel, required this.initialSeconds});

  @override
  State<_TimerEditorSheet> createState() => _TimerEditorSheetState();
}

class _TimerEditorSheetState extends State<_TimerEditorSheet> {
  late final TextEditingController _labelCtrl;
  late final TextEditingController _minCtrl;
  late final TextEditingController _secCtrl;

  static const _presets = <int>[1, 5, 10, 15, 25, 45, 60];

  @override
  void initState() {
    super.initState();
    _labelCtrl = TextEditingController(text: widget.initialLabel);
    _minCtrl = TextEditingController(text: '${widget.initialSeconds ~/ 60}');
    _secCtrl = TextEditingController(text: '${widget.initialSeconds % 60}');
  }

  @override
  void dispose() {
    _labelCtrl.dispose();
    _minCtrl.dispose();
    _secCtrl.dispose();
    super.dispose();
  }

  void _selectPreset(int mins) {
    setState(() {
      _minCtrl.text = '$mins';
      _secCtrl.text = '0';
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final outline = scheme.onSurface.withValues(alpha: .10);
    final curM = int.tryParse(_minCtrl.text.trim()) ?? 0;
    final curS = int.tryParse(_secCtrl.text.trim()) ?? 0;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, MediaQuery.of(context).viewInsets.bottom + 24),
      child: SingleChildScrollView(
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
                    color: scheme.primary.withValues(alpha: .15),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(Icons.timer_rounded, color: scheme.primary, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Edit Timer', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
                      Text(
                        'Pick a quick preset or set a custom duration',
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
                  Text('TIMER LABEL', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: .8, color: scheme.onSurface.withValues(alpha: .55))),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _labelCtrl,
                    textCapitalization: TextCapitalization.sentences,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                    decoration: const InputDecoration(
                      hintText: 'e.g. Focus sprint, Break, Reading',
                      prefixIcon: Icon(Icons.label_outline_rounded, size: 20),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Text('QUICK PRESETS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: .8, color: scheme.onSurface.withValues(alpha: .55))),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final p in _presets)
                  ChoiceChip(
                    label: Text('${p}m'),
                    selected: curM == p && curS == 0,
                    onSelected: (_) => _selectPreset(p),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Text('CUSTOM DURATION', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: .8, color: scheme.onSurface.withValues(alpha: .55))),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: outline),
                    ),
                    child: TextField(
                      controller: _minCtrl,
                      keyboardType: TextInputType.number,
                      onChanged: (_) => setState(() {}),
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
                      decoration: const InputDecoration(
                        labelText: 'Minutes',
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: outline),
                    ),
                    child: TextField(
                      controller: _secCtrl,
                      keyboardType: TextInputType.number,
                      onChanged: (_) => setState(() {}),
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
                      decoration: const InputDecoration(
                        labelText: 'Seconds',
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ),
                ),
              ],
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
                    onPressed: () {
                      final m = int.tryParse(_minCtrl.text.trim()) ?? 0;
                      final s = int.tryParse(_secCtrl.text.trim()) ?? 0;
                      final total = (m * 60 + s).clamp(5, 86400);
                      Navigator.pop(context, (
                        label: _labelCtrl.text.trim().isEmpty ? 'Focus Timer' : _labelCtrl.text.trim(),
                        secs: total,
                      ));
                    },
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    ),
                    child: const Text('Save Timer', style: TextStyle(fontWeight: FontWeight.w900)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
