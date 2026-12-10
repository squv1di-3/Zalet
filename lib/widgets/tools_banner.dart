import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/app_section.dart';
import '../state/providers.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';

/// Попередження, якщо якогось інструмента бракує.
class ToolsBanner extends ConsumerWidget {
  const ToolsBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final missing = ref.watch(missingToolsProvider);
    if (missing.isEmpty) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      decoration: BoxDecoration(
        color: AppColors.orange.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(kRadius),
        border: Border.all(color: AppColors.orange.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          const Icon(Icons.warning_amber_rounded, color: AppColors.orange, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Бракує інструментів: ${missing.map((t) => t.label).join(', ')}. '
              'Без них монтаж не запрацює.',
            ),
          ),
          TextButton(
            onPressed: () => ref.read(sectionProvider.notifier).select(AppSection.settings),
            child: const Text('Відкрити налаштування'),
          ),
        ],
      ),
    );
  }
}
