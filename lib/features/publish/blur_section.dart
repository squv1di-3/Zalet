import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/project.dart';
import '../../models/publication.dart';
import '../../state/blur_controller.dart';
import '../../state/publish_controller.dart';
import '../../state/render_controller.dart';
import '../../theme/app_colors.dart';

const _muted = TextStyle(fontSize: 12, color: AppColors.textMuted);

/// Розмиття облич перехожих і номерів авто.
class BlurSection extends ConsumerWidget {
  const BlurSection({super.key, required this.publication});

  final Publication publication;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final edit = ref.read(publicationProvider.notifier).edit;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Розмиття облич і номерів авто'),
          subtitle: const Text('Локально, відео нікуди не надсилається', style: _muted),
          value: publication.blur,
          onChanged: (v) => edit((p) => p.copyWith(blur: v)),
        ),
        if (publication.blur) ..._found(context, ref),
      ],
    );
  }

  List<Widget> _found(BuildContext context, WidgetRef ref) {
    final job = ref.watch(blurProvider);
    final render = ref.watch(renderControllerProvider);
    final tracks = ref.watch(blurTracksProvider).value;
    final controller = ref.read(blurProvider.notifier);
    String time(int ms) => formatDuration(Duration(milliseconds: ms));

    return [
      if (job.busy) ...[
        LinearProgressIndicator(value: render.busy ? render.progress : job.progress),
        Row(
          children: [
            Expanded(child: Text(render.busy ? render.message : job.message)),
            TextButton(onPressed: controller.cancel, child: const Text('Скасувати')),
          ],
        ),
      ] else
        OutlinedButton.icon(
          onPressed: controller.detect,
          icon: const Icon(Icons.person_search_outlined, size: 18),
          label: Text(tracks == null ? 'Знайти обличчя й номери' : 'Шукати ще раз'),
        ),
      if (job.error != null) Text(job.error!, style: const TextStyle(color: AppColors.orange)),
      const SizedBox(height: 8),
      if (tracks != null && tracks.isEmpty)
        const Text('Нічого не знайдено.', style: _muted),
      if (tracks != null && tracks.isNotEmpty) ...[
        const Text(
          'Позначене буде розмите. Своє обличчя зніміть з позначки. Простий детектор '
          'може щось пропустити, тож перегляньте готове відео.',
          style: _muted,
        ),
        for (final t in tracks)
          CheckboxListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            secondary: Image.file(
              File(t.thumb),
              width: 40,
              height: 40,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => const Icon(Icons.blur_on),
            ),
            title: Text(t.face ? 'Обличчя' : 'Номер авто'),
            subtitle: Text('${time(t.fromMs)} – ${time(t.toMs)}'),
            value: !publication.blurSkip.contains(t.id),
            onChanged: (v) => ref
                .read(publicationProvider.notifier)
                .edit(
                  (p) => p.copyWith(
                    blurSkip: v == true
                        ? p.blurSkip.difference({t.id})
                        : {...p.blurSkip, t.id},
                  ),
                ),
          ),
      ],
    ];
  }
}
