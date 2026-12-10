import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/edit_plan.dart';
import '../../state/plan_controller.dart';
import '../../state/project_controller.dart';
import '../../state/render_controller.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';
import 'render_status.dart';

/// Темп і кнопки плану над робочою зоною.
class PlanBar extends ConsumerWidget {
  const PlanBar({super.key, required this.session});

  final ProjectSession session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final job = ref.watch(planControllerProvider);
    final plan = ref.read(planControllerProvider.notifier);
    final hasPlan = ref.watch(editPlanProvider).value != null;
    final rendering = ref.watch(renderControllerProvider.select((r) => r.busy));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Text('Темп', style: TextStyle(color: AppColors.textMuted)),
            const SizedBox(width: 12),
            SegmentedButton<Tempo>(
              showSelectedIcon: false,
              style: SegmentedButton.styleFrom(
                selectedBackgroundColor: AppColors.lime,
                selectedForegroundColor: AppColors.onLime,
                foregroundColor: AppColors.text,
                side: const BorderSide(color: AppColors.border),
                textStyle: const TextStyle(fontFamily: kTextFont, fontWeight: FontWeight.w600),
              ),
              segments: [
                for (final t in Tempo.values) ButtonSegment(value: t, label: Text(t.label)),
              ],
              selected: {session.project.tempo},
              onSelectionChanged: job.busy || rendering
                  ? null
                  : (s) => ref.read(projectControllerProvider.notifier).setTempo(s.first),
            ),
            const Spacer(),
            if (job.busy) ...[
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 10),
              Text(
                job.byClaude ? 'Claude складає план…' : 'Складаю план…',
                style: const TextStyle(color: AppColors.textMuted),
              ),
              const SizedBox(width: 8),
              TextButton(onPressed: plan.cancel, child: const Text('Скасувати')),
            ] else if (!hasPlan) ...[
              Tooltip(
                message: 'Усі кліпи підряд, паузи вирізані. Без запиту до Claude.',
                child: OutlinedButton(
                  onPressed: () => plan.generate(useClaude: false),
                  child: const Text('Без Claude'),
                ),
              ),
              const SizedBox(width: 8),
              Tooltip(
                message:
                    'Claude отримає тільки текст кліпів і вибере дублі, '
                    'виправлення й ефекти. Відео не надсилається.',
                child: FilledButton.icon(
                  onPressed: () => plan.generate(useClaude: true),
                  icon: const Icon(Icons.auto_awesome, size: 18),
                  label: const Text('План з Claude'),
                ),
              ),
            ] else ...[
              // План уже є: головна дія — відео, новий план — у меню.
              MenuAnchor(
                alignmentOffset: const Offset(0, 4),
                menuChildren: [
                  MenuItemButton(
                    leadingIcon: const Icon(Icons.auto_awesome, size: 18),
                    onPressed: () => plan.generate(useClaude: true),
                    child: const Text('Новий план з Claude'),
                  ),
                  MenuItemButton(
                    leadingIcon: const Icon(Icons.format_list_bulleted, size: 18),
                    onPressed: () => plan.generate(useClaude: false),
                    child: const Text('Новий план без Claude'),
                  ),
                ],
                builder: (context, menu, _) => OutlinedButton.icon(
                  onPressed: rendering ? null : () => menu.isOpen ? menu.close() : menu.open(),
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('Новий план'),
                ),
              ),
              const SizedBox(width: 8),
              Tooltip(
                message: '1080×1920, 30 кадрів/с, з оригіналів. Субтитри й ефекти вшиті.',
                child: FilledButton.icon(
                  onPressed: rendering
                      ? null
                      : () => ref.read(renderControllerProvider.notifier).render(),
                  icon: const Icon(Icons.movie_creation_outlined, size: 18),
                  label: const Text('Зробити відео'),
                ),
              ),
            ],
          ],
        ),
        if (job.error != null)
          Container(
            margin: const EdgeInsets.only(top: 12),
            padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
            decoration: BoxDecoration(
              color: AppColors.orange.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(kRadius),
              border: Border.all(color: AppColors.orange.withValues(alpha: 0.35)),
            ),
            child: Row(
              children: [
                Icon(
                  job.limited ? Icons.hourglass_bottom : Icons.error_outline,
                  color: AppColors.orange,
                  size: 20,
                ),
                const SizedBox(width: 12),
                Expanded(child: Text(job.error!)),
                if (job.limited)
                  TextButton(
                    onPressed: () => plan.generate(useClaude: false),
                    child: const Text('Зробити без Claude'),
                  ),
                IconButton(
                  onPressed: plan.dismissError,
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close, size: 18, color: AppColors.textMuted),
                ),
              ],
            ),
          ),
        const RenderStatus(),
      ],
    );
  }
}
