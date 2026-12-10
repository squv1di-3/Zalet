import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/edit_plan.dart';
import '../../models/project.dart';
import '../../services/plan_builder.dart';
import '../../state/plan_controller.dart';
import '../../state/project_controller.dart';
import '../../theme/app_colors.dart';
import 'player_state.dart';
import 'transcript_panel.dart';

/// Вкладка «План»: паузи, підсумок плану, пояснення Claude, викинуті дублі.
class PlanView extends ConsumerWidget {
  const PlanView({super.key, required this.session});

  final ProjectSession session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final plan = ref.watch(editPlanProvider);
    const muted = TextStyle(fontSize: 12, color: AppColors.textMuted);
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PauseSettings(session: session),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Divider(height: 1, color: AppColors.border),
          ),
          ...plan.when(
            loading: () => [const Text('Збираю план…', style: muted)],
            error: (e, _) => [
              Text(
                'План не збирається: $e',
                style: const TextStyle(color: AppColors.orange),
              ),
            ],
            data: (plan) => plan == null
                ? [
                    const Text(
                      'Плану ще немає. Натисніть «План з Claude», щоб Claude вибрав дублі '
                      'й акценти, або «Без Claude», щоб просто склеїти кліпи без пауз.',
                      style: muted,
                    ),
                  ]
                : _plan(context, ref, plan),
          ),
        ],
      ),
    );
  }

  List<Widget> _plan(BuildContext context, WidgetRef ref, EditPlan plan) {
    final project = session.project;
    final source = plan.source;
    final d = source.createdAt;
    String two(int n) => n.toString().padLeft(2, '0');
    const muted = TextStyle(fontSize: 12, color: AppColors.textMuted);
    final title = Theme.of(context).textTheme.titleSmall;
    Clip? clip(String id) => project.clips.where((c) => c.id == id).firstOrNull;

    void jump(String clipId, int ms) {
      final c = clip(clipId);
      if (c == null) return;
      ref.read(projectControllerProvider.notifier).select(clipId);
      final path = previewPathFor(session, c);
      if (path != null) ref.read(seekRequestProvider.notifier).seek(path, ms);
    }

    return [
      Text(
        source.byClaude ? 'План від Claude' : 'План без Claude',
        style: Theme.of(context).textTheme.titleMedium,
      ),
      const SizedBox(height: 4),
      Text(
        [
          '${two(d.day)}.${two(d.month)} ${two(d.hour)}:${two(d.minute)}',
          'темп «${source.tempo.label}»',
          ?source.model,
        ].join(' · '),
        style: muted,
      ),
      const SizedBox(height: 10),
      Text(
        'Відео ${formatDuration(Duration(milliseconds: plan.durationMs))} '
        'із ${formatDuration(project.totalDuration)} · склейок ${plan.segments.length} · '
        'ефектів ${plan.effects.length}',
      ),
      for (final notice in planNotices(source, project))
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text(
            notice,
            style: const TextStyle(fontSize: 13, color: AppColors.orange),
          ),
        ),
      if (source.decisions.notes.isNotEmpty) ...[
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppColors.violet.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppColors.violet.withValues(alpha: 0.3)),
          ),
          child: Text(
            source.decisions.notes,
            style: const TextStyle(fontSize: 13, height: 1.4),
          ),
        ),
      ],
      if (plan.dropped.isNotEmpty) ...[
        const SizedBox(height: 14),
        Text('Викинуто', style: title),
        const SizedBox(height: 4),
        for (final drop in plan.dropped)
          _Row(
            time:
                '${clip(drop.clipId)?.name ?? drop.clipId} · '
                '${seconds(drop.startMs)}–${seconds(drop.endMs)} с',
            text: drop.reason ?? '',
            onTap: () => jump(drop.clipId, drop.startMs),
          ),
      ],
      if (plan.effects.isNotEmpty) ...[
        const SizedBox(height: 14),
        Text('Ефекти', style: title),
        const SizedBox(height: 4),
        for (final cue in plan.effects)
          _Row(
            time: seconds(cue.atMs),
            text:
                ref.watch(catalogProvider).value?.byId(cue.id)?.name ?? cue.id,
          ),
      ],
      if (source.decisions.fixes.isNotEmpty) ...[
        const SizedBox(height: 14),
        Text(
          'Виправлені слова: ${source.decisions.fixes.length}',
          style: title,
        ),
        const SizedBox(height: 4),
        Text(
          source.decisions.fixes.map((f) => f.text).join(', '),
          style: muted,
        ),
      ],
      if (plan.warnings.isNotEmpty) ...[
        const SizedBox(height: 14),
        Text('Пропущено з відповіді', style: title),
        const SizedBox(height: 4),
        for (final w in plan.warnings) Text('• $w', style: muted),
      ],
    ];
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.time, required this.text, this.onTap});

  final String time;
  final String text;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(6),
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            time,
            style: const TextStyle(fontSize: 12, color: AppColors.lime),
          ),
          if (text.isNotEmpty) Text(text, style: const TextStyle(fontSize: 13)),
        ],
      ),
    ),
  );
}
