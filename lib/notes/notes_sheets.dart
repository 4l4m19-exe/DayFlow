import 'dart:io';
import 'package:flutter/material.dart';
import 'notes_models.dart';
import 'notes_repository.dart';

/// Curated card & sticky color swatches that look great in both light and dark DayFlow themes.
const noteCardColors = <int>[
  0xFFFFFFFF,
  0xFFF6F8FC,
  0xFFFFF3B0,
  0xFFFFDFD3,
  0xFFD9F7BE,
  0xFFD6E4FF,
  0xFFEFDBFF,
  0xFF171C2E,
  0xFF1D2C3A,
  0xFF1A2E28,
  0xFF3A2738,
  0xFF4A3F1B,
];

const noteInkColors = <int>[
  0xFF121826,
  0xFFFFFFFF,
  0xFF8E7CFF,
  0xFF2B59D9,
  0xFF0F9D84,
  0xFFE11D48,
  0xFFD97706,
  0xFF0EA5E9,
];

/// Central Add Element bottom sheet.
Future<String?> showAddNoteElementSheet(BuildContext context) => showModalBottomSheet<String>(
      context: context,
      sheetAnimationStyle: DayFlowMotion.sheetAnimation(context),
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        final items = <(String, String, String, IconData, Color)>[
          ('text', 'Text Card', 'Rich notes, headings & lists', Icons.article_outlined, scheme.primary),
          ('sticky', 'Sticky Note', 'Quick colorful pin note', Icons.sticky_note_2_outlined, const Color(0xFFD97706)),
          ('image_gallery', 'Image (Gallery)', 'Insert photo from device', Icons.photo_library_outlined, scheme.secondary),
          ('image_camera', 'Take Photo', 'Capture with camera now', Icons.photo_camera_outlined, const Color(0xFF0EA5E9)),
          ('audio', 'Audio Note', 'Record & play voice note', Icons.mic_none_rounded, const Color(0xFFE11D48)),
          ('table', 'Table', 'Editable rows & columns', Icons.table_chart_outlined, scheme.primary),
          ('timer', 'Timer', 'Start / pause duration timer', Icons.timer_outlined, scheme.secondary),
          ('countdown', 'Countdown', 'Count down to a target date', Icons.hourglass_bottom_rounded, const Color(0xFFD97706)),
          ('link', 'Website Link', 'URL with preview card', Icons.link_rounded, const Color(0xFF0EA5E9)),
          ('youtube', 'YouTube Video', 'Embed video or Shorts', Icons.play_circle_outline_rounded, const Color(0xFFE62117)),
        ];
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(4, 2, 4, 14),
                  child: Text('Add to canvas', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900, letterSpacing: -.4)),
                ),
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: items.length,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 10,
                    childAspectRatio: 2.35,
                  ),
                  itemBuilder: (_, i) {
                    final item = items[i];
                    return InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: () => Navigator.pop(ctx, item.$1),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHighest.withValues(alpha: .55),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: scheme.onSurface.withValues(alpha: .08)),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(color: item.$5.withValues(alpha: .16), borderRadius: BorderRadius.circular(11)),
                              child: Icon(item.$4, color: item.$5, size: 19),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(item.$2, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                                  Text(item.$3, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: scheme.onSurface.withValues(alpha: .6))),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );

/// Contextual, type-aware Element Properties Inspector (works in both mobile bottom sheet & tablet side panel).
class NoteElementPropertiesPanel extends StatelessWidget {
  final NoteElement element;
  final ValueChanged<NoteElement> onUpdate;
  final VoidCallback onDuplicate;
  final VoidCallback onCopy;
  final VoidCallback onDelete;
  final VoidCallback onBringFront;
  final VoidCallback onSendBack;
  final VoidCallback? onReplaceMedia;
  final bool inBottomSheet;

  const NoteElementPropertiesPanel({
    super.key,
    required this.element,
    required this.onUpdate,
    required this.onDuplicate,
    required this.onCopy,
    required this.onDelete,
    required this.onBringFront,
    required this.onSendBack,
    this.onReplaceMedia,
    this.inBottomSheet = true,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final outline = scheme.onSurface.withValues(alpha: .10);
    final st = element.style;
    final isText = element.type == NoteElementType.text;
    final isTable = element.type == NoteElementType.table;
    final isPlainText = isText && element.data['show_card'] == false;
    final supportsText = isText || element.type == NoteElementType.sticky || isTable;
    final supportsImageFit = element.type == NoteElementType.image;
    final showCardChromeControls = !isTable && !isPlainText;

    Widget sectionCard({required String title, required Widget child}) => Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: outline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title.toUpperCase(),
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: .85, color: scheme.onSurface.withValues(alpha: .55)),
              ),
              const SizedBox(height: 12),
              child,
            ],
          ),
        );

    Widget quickBtn(IconData icon, String label, VoidCallback onTap, {Color? color}) {
      final c = color ?? scheme.primary;
      return Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
            decoration: BoxDecoration(
              color: c.withValues(alpha: .10),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: c.withValues(alpha: .18)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 18, color: c),
                const SizedBox(height: 4),
                Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: c)),
              ],
            ),
          ),
        ),
      );
    }

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(18, inBottomSheet ? 4 : 14, 18, 26),
      child: Column(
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
                child: Icon(element.type.icon, color: scheme.primary, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${element.type.label} Properties', style: const TextStyle(fontSize: 18.5, fontWeight: FontWeight.w900)),
                    Text(
                      element.locked ? 'Locked on canvas' : 'Customize style, layout & actions',
                      style: TextStyle(fontSize: 12, color: scheme.onSurface.withValues(alpha: .58)),
                    ),
                  ],
                ),
              ),
              InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: () => onUpdate(element.copyWith(locked: !element.locked)),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                  decoration: BoxDecoration(
                    color: (element.locked ? Colors.orange : scheme.onSurface).withValues(alpha: element.locked ? .16 : .08),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(element.locked ? Icons.lock_rounded : Icons.lock_open_rounded, size: 15, color: element.locked ? Colors.orange : scheme.onSurface.withValues(alpha: .72)),
                      const SizedBox(width: 5),
                      Text(element.locked ? 'Locked' : 'Lock', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: element.locked ? Colors.orange : scheme.onSurface.withValues(alpha: .75))),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              quickBtn(Icons.copy_rounded, 'Duplicate', onDuplicate),
              const SizedBox(width: 8),
              quickBtn(Icons.content_copy_rounded, 'Copy', onCopy),
              const SizedBox(width: 8),
              quickBtn(Icons.flip_to_front_rounded, 'Front', onBringFront),
              const SizedBox(width: 8),
              quickBtn(Icons.flip_to_back_rounded, 'Back', onSendBack),
              if (onReplaceMedia != null && (element.type == NoteElementType.image || element.type == NoteElementType.audio)) ...[
                const SizedBox(width: 8),
                quickBtn(Icons.swap_horiz_rounded, 'Replace', onReplaceMedia!, color: scheme.secondary),
              ],
              const SizedBox(width: 8),
              quickBtn(Icons.delete_outline_rounded, 'Delete', onDelete, color: scheme.error),
            ],
          ),
          const SizedBox(height: 16),
          if (isText)
            sectionCard(
              title: 'Display Style',
              child: SizedBox(
                width: double.infinity,
                child: SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: true, icon: Icon(Icons.crop_square_rounded, size: 17), label: Text('Card')),
                    ButtonSegment(value: false, icon: Icon(Icons.text_fields_rounded, size: 17), label: Text('Text only')),
                  ],
                  selected: {element.data['show_card'] != false},
                  showSelectedIcon: false,
                  onSelectionChanged: (v) => onUpdate(element.copyWith(data: <String, dynamic>{...element.data, 'show_card': v.first})),
                ),
              ),
            ),
          if (showCardChromeControls || isTable || supportsText)
            sectionCard(
              title: 'Colors',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (showCardChromeControls || isTable) ...[
                    Text(isTable ? 'Cell background' : 'Card background', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 9,
                      runSpacing: 9,
                      children: [
                        _colorDot(context, null, st.backgroundColor == null, () => onUpdate(element.withStyle(st.copyWith(clearBg: true)))),
                        for (final c in noteCardColors)
                          _colorDot(context, c, st.backgroundColor == c, () => onUpdate(element.withStyle(st.copyWith(backgroundColor: c)))),
                      ],
                    ),
                  ],
                  if (supportsText) ...[
                    if (showCardChromeControls || isTable) const SizedBox(height: 14),
                    const Text('Text color', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 9,
                      runSpacing: 9,
                      children: [
                        _colorDot(context, null, st.textColor == null, () => onUpdate(element.withStyle(st.copyWith(clearText: true)))),
                        for (final c in noteInkColors)
                          _colorDot(context, c, st.textColor == c, () => onUpdate(element.withStyle(st.copyWith(textColor: c)))),
                      ],
                    ),
                  ],
                  if (showCardChromeControls || isTable) ...[
                    const SizedBox(height: 14),
                    Text(isTable ? 'Grid border color' : 'Border color', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 9,
                      runSpacing: 9,
                      children: [
                        _colorDot(context, null, st.borderColor == null, () => onUpdate(element.withStyle(st.copyWith(clearBorder: true)))),
                        for (final c in noteInkColors)
                          _colorDot(context, c, st.borderColor == c, () => onUpdate(element.withStyle(st.copyWith(borderColor: c)))),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          if (supportsText)
            sectionCard(
              title: 'Typography',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _sliderRow(context, 'Font size', '${st.fontSize.round()} pt', st.fontSize, 11, 32, (v) => onUpdate(element.withStyle(st.copyWith(fontSize: v))), divisions: 21),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: 'left', icon: Icon(Icons.format_align_left_rounded, size: 17), label: Text('Left')),
                        ButtonSegment(value: 'center', icon: Icon(Icons.format_align_center_rounded, size: 17), label: Text('Center')),
                        ButtonSegment(value: 'right', icon: Icon(Icons.format_align_right_rounded, size: 17), label: Text('Right')),
                      ],
                      selected: {st.textAlign},
                      showSelectedIcon: false,
                      onSelectionChanged: (v) => onUpdate(element.withStyle(st.copyWith(textAlign: v.first))),
                    ),
                  ),
                ],
              ),
            ),
          if (supportsImageFit)
            sectionCard(
              title: 'Image Options',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: 'cover', label: Text('Fill / Crop')),
                        ButtonSegment(value: 'contain', label: Text('Fit Full')),
                      ],
                      selected: {'${element.data['fit'] ?? 'cover'}'},
                      showSelectedIcon: false,
                      onSelectionChanged: (v) => onUpdate(element.copyWith(data: <String, dynamic>{...element.data, 'fit': v.first})),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    key: ValueKey('cap_${element.id}'),
                    initialValue: '${element.data['caption'] ?? ''}',
                    decoration: const InputDecoration(
                      labelText: 'Image caption',
                      hintText: 'Add an optional caption...',
                      prefixIcon: Icon(Icons.subtitles_outlined, size: 19),
                      isDense: true,
                    ),
                    onChanged: (v) => onUpdate(element.copyWith(data: <String, dynamic>{...element.data, 'caption': v})),
                  ),
                ],
              ),
            ),
          if (showCardChromeControls || isTable)
            sectionCard(
              title: 'Frame & Shape',
              child: Column(
                children: [
                  _sliderRow(context, 'Border width', '${st.borderWidth.toStringAsFixed(1)} px', st.borderWidth, 0, 6, (v) => onUpdate(element.withStyle(st.copyWith(borderWidth: v)))),
                  _sliderRow(context, 'Corner radius', '${st.cornerRadius.round()} px', st.cornerRadius, 0, 36, (v) => onUpdate(element.withStyle(st.copyWith(cornerRadius: v)))),
                  _sliderRow(context, 'Inner padding', '${st.padding.round()} px', st.padding, 4, 28, (v) => onUpdate(element.withStyle(st.copyWith(padding: v)))),
                  _sliderRow(context, 'Opacity', '${(st.opacity * 100).round()}%', st.opacity, 0.25, 1.0, (v) => onUpdate(element.withStyle(st.copyWith(opacity: v)))),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    value: st.shadow,
                    title: const Text('Drop shadow', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                    subtitle: Text('Soft elevation glow behind card', style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: .55))),
                    onChanged: (v) => onUpdate(element.withStyle(st.copyWith(shadow: v))),
                  ),
                ],
              ),
            ),
          sectionCard(
            title: 'Size (${element.width.round()} × ${element.height.round()})',
            child: Column(
              children: [
                _sliderRow(context, 'Width', '${element.width.round()} px', element.width.clamp(120, 900), 120, 900, (v) => onUpdate(element.copyWith(width: v))),
                _sliderRow(context, 'Height', '${element.height.round()} px', element.height.clamp(80, 900), 80, 900, (v) => onUpdate(element.copyWith(height: v))),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sliderRow(BuildContext context, String label, String val, double current, double min, double max, ValueChanged<double> onChanged, {int? divisions}) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        Row(
          children: [
            Text(label, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800)),
            const Spacer(),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: scheme.primary.withValues(alpha: .14), borderRadius: BorderRadius.circular(999)),
              child: Text(val, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: scheme.primary)),
            ),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 4,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
          ),
          child: Slider(value: current.clamp(min, max).toDouble(), min: min, max: max, divisions: divisions, onChanged: onChanged),
        ),
      ],
    );
  }

  Widget _colorDot(BuildContext context, int? colorValue, bool selected, VoidCallback onTap) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: colorValue == null ? scheme.surface : Color(colorValue),
          shape: BoxShape.circle,
          border: Border.all(
            color: selected ? scheme.primary : scheme.onSurface.withValues(alpha: .22),
            width: selected ? 2.6 : 1,
          ),
        ),
        child: colorValue == null
            ? Icon(Icons.auto_awesome_rounded, size: 15, color: selected ? scheme.primary : scheme.onSurface.withValues(alpha: .6))
            : (selected ? Icon(Icons.check_rounded, size: 16, color: (Color(colorValue).computeLuminance() > 0.5 ? const Color(0xFF111827) : Colors.white)) : null),
      ),
    );
  }
}

/// Full-screen pinch-to-zoom image viewer for image elements.
class NoteFullScreenImageViewer extends StatefulWidget {
  final String? localPath;
  final String? storagePath;
  final String caption;

  const NoteFullScreenImageViewer({
    super.key,
    this.localPath,
    this.storagePath,
    this.caption = '',
  });

  @override
  State<NoteFullScreenImageViewer> createState() => _NoteFullScreenImageViewerState();
}

class _NoteFullScreenImageViewerState extends State<NoteFullScreenImageViewer> {
  String? _signedUrl;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (widget.storagePath != null && widget.storagePath!.isNotEmpty) {
      final url = await NotesRepository.getSignedMediaUrl(widget.storagePath);
      if (mounted) setState(() => _signedUrl = url);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasLocal = widget.localPath != null && widget.localPath!.isNotEmpty && File(widget.localPath!).existsSync();
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(widget.caption.isEmpty ? 'Image Preview' : widget.caption),
      ),
      body: Center(
        child: InteractiveViewer(
          minScale: 0.5,
          maxScale: 5.0,
          child: hasLocal
              ? Image.file(File(widget.localPath!))
              : _signedUrl != null
                  ? Image.network(_signedUrl!)
                  : const CircularProgressIndicator(color: Colors.white),
        ),
      ),
    );
  }
}
