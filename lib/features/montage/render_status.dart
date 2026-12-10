import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../state/render_controller.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';

/// Рядок стану рендеру: прогрес, недороблений рендер, готове відео чи помилка.
class RenderStatus extends ConsumerWidget {
  const RenderStatus({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final job = ref.watch(renderControllerProvider);
    final render = ref.read(renderControllerProvider.notifier);

    if (job.busy) {
      return _Box(
        color: AppColors.lime,
        icon: Icons.movie_creation_outlined,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Рендер · ${job.message} · ${(job.progress * 100).floor()}%'),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                    value: job.progress,
                    minHeight: 4,
                    color: AppColors.lime,
                    backgroundColor: AppColors.border,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          TextButton(onPressed: render.cancel, child: const Text('Зупинити')),
        ],
      );
    }
    if (job.error != null) {
      return _Box(
        color: AppColors.orange,
        icon: Icons.error_outline,
        children: [
          Expanded(child: Text(job.error!)),
          IconButton(
            onPressed: render.dismiss,
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.close, size: 18, color: AppColors.textMuted),
          ),
        ],
      );
    }
    final resumable = ref.watch(resumableRenderProvider).value;
    if (resumable != null) {
      return _Box(
        color: AppColors.violet,
        icon: Icons.restore,
        children: [
          Expanded(
            child: Text(
              'Рендер цього плану не завершився: готово частин '
              '${resumable.done.length} з ${resumable.parts}. Можна продовжити з місця зупинки.',
            ),
          ),
          TextButton(onPressed: render.render, child: const Text('Продовжити')),
        ],
      );
    }
    final output = job.output;
    if (output != null) {
      return _Box(
        color: AppColors.teal,
        icon: Icons.check_circle_outline,
        children: [
          Expanded(child: Text('Відео готове: ${p.basename(output)}')),
          TextButton(
            onPressed: () => revealInExplorer(output),
            child: const Text('Показати в папці'),
          ),
          IconButton(
            onPressed: render.dismiss,
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.close, size: 18, color: AppColors.textMuted),
          ),
        ],
      );
    }
    return const SizedBox.shrink();
  }
}

class _Box extends StatelessWidget {
  const _Box({required this.color, required this.icon, required this.children});

  final Color color;
  final IconData icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(top: 12),
    padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(kRadius),
      border: Border.all(color: color.withValues(alpha: 0.35)),
    ),
    child: Row(
      children: [
        Icon(icon, color: color, size: 20),
        const SizedBox(width: 12),
        ...children,
      ],
    ),
  );
}
