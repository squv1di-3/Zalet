import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/project.dart';
import '../../models/publication.dart';
import '../../services/cover.dart';
import '../../state/cover_controller.dart';
import '../../state/publish_controller.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';
import '../../widgets/panel.dart';

/// Вкладка «Обкладинка»: три варіанти на кадрі з відео.
class CoverTab extends ConsumerStatefulWidget {
  const CoverTab({super.key, required this.publication});

  final Publication publication;

  @override
  ConsumerState<CoverTab> createState() => _CoverTabState();
}

class _CoverTabState extends ConsumerState<CoverTab> {
  late final _text = TextEditingController(text: widget.publication.coverText);

  /// Положення повзунка, поки його тягнуть.
  double? _drag;

  @override
  void initState() {
    super.initState();
    // Перший кадр показуємо одразу.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ref.read(coverProvider).frame != null) return;
      ref.read(coverProvider.notifier).loadFrame(widget.publication.coverMs);
    });
  }

  @override
  void didUpdateWidget(CoverTab old) {
    super.didUpdateWidget(old);
    if (widget.publication.coverText != _text.text) _text.text = widget.publication.coverText;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _edit(Publication Function(Publication p) change) =>
      ref.read(publicationProvider.notifier).edit(change);

  @override
  Widget build(BuildContext context) {
    final publication = widget.publication;
    final state = ref.watch(coverProvider);
    final controller = ref.read(coverProvider.notifier);
    final texts = publication.coverTexts;
    final duration = state.durationMs;
    final at = (_drag ?? publication.coverMs.toDouble()).clamp(0.0, duration.toDouble());
    const title = TextStyle(fontWeight: FontWeight.w600);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Panel(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < (texts.isEmpty ? 1 : texts.length); i++) ...[
                  if (i > 0) const SizedBox(width: 12),
                  Flexible(
                    child: _Preview(
                      frame: state.frame,
                      text: texts.isEmpty ? '' : texts[i],
                      publication: publication,
                      selected: texts.isNotEmpty && i == publication.cover,
                      onTap: texts.isEmpty ? null : () => _edit((p) => p.copyWith(cover: i)),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(width: 16),
        SizedBox(
          width: 340,
          child: Panel(
            child: ListView(
              children: [
                if (state.writing)
                  Row(
                    children: [
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 8),
                      const Expanded(child: Text('Claude придумує…')),
                      TextButton(onPressed: controller.cancel, child: const Text('Скасувати')),
                    ],
                  )
                else
                  FilledButton.icon(
                    onPressed: controller.writeTexts,
                    icon: const Icon(Icons.auto_awesome, size: 18),
                    label: Text(texts.isEmpty ? 'Придумати тексти' : 'Згенерувати ще'),
                  ),
                if (state.error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(state.error!, style: const TextStyle(color: AppColors.orange)),
                  ),
                const SizedBox(height: 14),
                const Text('Текст вибраної', style: title),
                const SizedBox(height: 8),
                TextField(
                  key: const ValueKey('cover-text'),
                  controller: _text,
                  minLines: 1,
                  maxLines: 3,
                  onChanged: (v) => _edit((p) => p.withCoverText(v)),
                ),
                const SizedBox(height: 14),
                Text(
                  'Кадр: ${formatDuration(Duration(milliseconds: at.round()))}'
                  '${duration == 0 ? '' : ' з ${formatDuration(Duration(milliseconds: duration))}'}',
                  style: title,
                ),
                Slider(
                  value: duration == 0 ? 0 : at,
                  max: duration == 0 ? 1 : duration.toDouble(),
                  onChanged: duration == 0 ? null : (v) => setState(() => _drag = v),
                  onChangeEnd: (v) {
                    setState(() => _drag = null);
                    _edit((p) => p.copyWith(coverMs: v.round()));
                    controller.loadFrame(v.round());
                  },
                ),
                OutlinedButton.icon(
                  onPressed: state.loadingFrame
                      ? null
                      : () => controller.loadFrame(publication.coverMs),
                  icon: const Icon(Icons.image_outlined, size: 18),
                  label: Text(state.loadingFrame ? 'Беру кадр…' : 'Кадр з відео'),
                ),
                const SizedBox(height: 14),
                const Text('Розташування', style: title),
                const SizedBox(height: 8),
                SegmentedButton<CoverPosition>(
                  showSelectedIcon: false,
                  segments: [
                    for (final v in CoverPosition.values)
                      ButtonSegment(value: v, label: Text(v.label)),
                  ],
                  selected: {publication.coverPosition},
                  onSelectionChanged: (v) => _edit((p) => p.copyWith(coverPosition: v.first)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Лаймовий текст'),
                  value: publication.coverAccent,
                  onChanged: (v) => _edit((p) => p.copyWith(coverAccent: v)),
                ),
                FilledButton.icon(
                  onPressed: state.frame == null ? null : controller.save,
                  icon: const Icon(Icons.save_outlined, size: 18),
                  label: const Text('Зберегти PNG'),
                ),
                if (state.savedPath != null) ...[
                  const SizedBox(height: 8),
                  SelectableText(
                    'Збережено: ${state.savedPath}',
                    style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                  ),
                  TextButton(
                    onPressed: () => Process.start('explorer.exe', ['/select,', state.savedPath!]),
                    child: const Text('Показати в папці'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Preview extends StatelessWidget {
  const _Preview({
    required this.frame,
    required this.text,
    required this.publication,
    required this.selected,
    required this.onTap,
  });

  final ui.Image? frame;
  final String text;
  final Publication publication;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Center(
    child: AspectRatio(
      aspectRatio: 9 / 16,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(kRadius),
            border: Border.all(
              color: selected ? AppColors.lime : AppColors.border,
              width: selected ? 2 : 1,
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(kRadius - 3),
            child: CustomPaint(
              painter: _CoverPainter(
                frame: frame,
                text: text,
                position: publication.coverPosition,
                accent: publication.coverAccent,
              ),
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ),
    ),
  );
}

class _CoverPainter extends CustomPainter {
  const _CoverPainter({
    required this.frame,
    required this.text,
    required this.position,
    required this.accent,
  });

  final ui.Image? frame;
  final String text;
  final CoverPosition position;
  final bool accent;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 1080, size.height / 1920);
    paintCover(canvas, frame: frame, text: text, position: position, accent: accent);
  }

  @override
  bool shouldRepaint(_CoverPainter old) =>
      old.frame != frame || old.text != text || old.position != position || old.accent != accent;
}
