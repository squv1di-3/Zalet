import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../models/app_section.dart';
import '../../models/moment.dart';
import '../../models/project.dart';
import '../../state/long_cut_controller.dart';
import '../../state/project_controller.dart';
import '../../state/providers.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';
import '../../widgets/panel.dart';
import '../../widgets/tools_banner.dart';

/// «Нарізати довге відео»: вибір файлу, хід роботи, список моментів.
class LongCutScreen extends ConsumerWidget {
  const LongCutScreen({super.key});

  static Future<void> pickVideo(WidgetRef ref) async {
    final controller = ref.read(longCutControllerProvider.notifier);
    final files = await FilePicker.pickFiles(
      dialogTitle: 'Довге відео для нарізки',
      type: FileType.custom,
      allowedExtensions: [for (final ext in kVideoExtensions) ext.substring(1)],
    );
    final path = [for (final f in files) ?f.path].firstOrNull;
    if (path != null) await controller.pick(path);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(longCutControllerProvider);
    final controller = ref.read(longCutControllerProvider.notifier);
    final cut = state.cut;

    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: 'Нарізати довге відео',
            subtitle: cut == null
                ? 'Claude отримує тільки розпізнаний текст, не відео'
                : [
                    p.basename(cut.source),
                    if (cut.durationMs > 0) formatDuration(Duration(milliseconds: cut.durationMs)),
                  ].join(' · '),
            trailing: Row(
              children: [
                if (cut != null && !state.busy) ...[
                  OutlinedButton(onPressed: controller.reset, child: const Text('Інше відео')),
                  const SizedBox(width: 8),
                ],
                OutlinedButton.icon(
                  onPressed: controller.hide,
                  icon: const Icon(Icons.arrow_back, size: 18),
                  label: const Text('До ідей'),
                ),
              ],
            ),
          ),
          const ToolsBanner(),
          if (state.error != null)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(state.error!, style: const TextStyle(color: AppColors.orange)),
            ),
          const SizedBox(height: 16),
          Expanded(
            child: cut == null
                ? const _Start()
                : state.busy && state.phase != CutPhase.cutting
                ? _Working(state: state)
                : _Moments(state: state),
          ),
        ],
      ),
    );
  }
}

class _Start extends ConsumerWidget {
  const _Start();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(longCutControllerProvider.notifier);
    final earlier = ref.watch(longCutListProvider).value ?? const [];
    return DropTarget(
      onDragDone: (details) {
        final path = details.files.firstOrNull?.path;
        if (path != null) controller.pick(path);
      },
      child: Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 8),
            const Icon(Icons.content_cut, size: 40, color: AppColors.textMuted),
            const SizedBox(height: 10),
            const Text(
              'Перетягніть сюди довге відео або виберіть файл',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.textMuted),
            ),
            const SizedBox(height: 14),
            Center(
              child: FilledButton(
                onPressed: () => LongCutScreen.pickVideo(ref),
                child: const Text('Вибрати відео'),
              ),
            ),
            const SizedBox(height: 16),
            if (earlier.isNotEmpty)
              const Text('Раніше', style: TextStyle(fontWeight: FontWeight.w600)),
            Expanded(
              child: ListView(
                children: [
                  for (final item in earlier)
                    ListTile(
                      dense: true,
                      title: Text(p.basename(item.cut.source)),
                      subtitle: Text(
                        item.cut.moments.isEmpty
                            ? 'Моменти ще не підібрані'
                            : 'Моментів: ${item.cut.moments.length}',
                        style: const TextStyle(color: AppColors.textMuted),
                      ),
                      onTap: () => controller.resume(item.dir, item.cut),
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

class _Working extends ConsumerWidget {
  const _Working({required this.state});

  final LongCutState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = state.progress;
    return Panel(
      child: Center(
        child: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(switch (state.phase) {
                CutPhase.reading => 'Читаю відео…',
                CutPhase.audio => 'Витягаю звук і шукаю паузи…',
                CutPhase.transcribing =>
                  'Розпізнаю мову… ${((progress ?? 0) * 100).round()}%',
                CutPhase.asking => 'Claude вибирає найкращі моменти…',
                CutPhase.idle || CutPhase.cutting => '',
              }),
              const SizedBox(height: 14),
              LinearProgressIndicator(value: progress),
              const SizedBox(height: 14),
              const Text(
                'Для довгого відео це займає кілька хвилин. Можна перейти на інший екран.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.textMuted),
              ),
              const SizedBox(height: 10),
              TextButton(
                onPressed: ref.read(longCutControllerProvider.notifier).cancel,
                child: const Text('Скасувати'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Moments extends ConsumerWidget {
  const _Moments({required this.state});

  final LongCutState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(longCutControllerProvider.notifier);
    final moments = state.cut!.moments;
    if (moments.isEmpty) {
      return Panel(
        child: Center(
          child: FilledButton.icon(
            onPressed: controller.findMoments,
            icon: const Icon(Icons.auto_awesome, size: 18),
            label: const Text('Підібрати моменти'),
          ),
        ),
      );
    }
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Моментів: ${moments.length}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              TextButton(
                onPressed: state.busy ? null : controller.findMoments,
                child: const Text('Підібрати ще раз'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView(
              children: [
                for (final (i, moment) in moments.indexed)
                  _MomentCard(index: i, moment: moment, state: state),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MomentCard extends ConsumerWidget {
  const _MomentCard({required this.index, required this.moment, required this.state});

  final int index;
  final Moment moment;
  final LongCutState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    String at(int ms) => formatDuration(Duration(milliseconds: ms));
    final cutting = state.cutting == index;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(kRadius),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(moment.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text(
                  '${at(moment.startMs)}–${at(moment.endMs)} · '
                  '${(moment.durationMs / 1000).round()} с · оцінка ${moment.score}/10',
                  style: const TextStyle(fontSize: 12, color: AppColors.lime),
                ),
                const SizedBox(height: 4),
                Text(moment.why, style: const TextStyle(color: AppColors.textMuted)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          if (cutting)
            SizedBox(
              width: 140,
              child: Column(
                children: [
                  const Text('Вирізаю…'),
                  const SizedBox(height: 6),
                  LinearProgressIndicator(value: state.progress),
                ],
              ),
            )
          else
            OutlinedButton(
              onPressed: state.busy
                  ? null
                  : () async {
                      final section = ref.read(sectionProvider.notifier);
                      final opened = await ref
                          .read(longCutControllerProvider.notifier)
                          .openMoment(index);
                      if (opened) section.select(AppSection.montage);
                    },
              child: Text(moment.projectDir == null ? 'У монтаж' : 'Відкрити проєкт'),
            ),
        ],
      ),
    );
  }
}
