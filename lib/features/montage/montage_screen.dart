import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/app_section.dart';
import '../../state/providers.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';
import '../../widgets/panel.dart';
import 'timeline.dart';

class MontageScreen extends StatelessWidget {
  const MontageScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(title: 'Монтаж', subtitle: 'Сирі кліпи → готове відео 9:16 з субтитрами'),
          _ToolsBanner(),
          SizedBox(height: 16),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(width: 320, child: _ClipsPanel()),
                SizedBox(width: 16),
                Expanded(child: _PlayerPanel()),
              ],
            ),
          ),
          SizedBox(height: 16),
          SizedBox(height: Timeline.height, child: Timeline()),
        ],
      ),
    );
  }
}

class _ToolsBanner extends ConsumerWidget {
  const _ToolsBanner();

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

class _ClipsPanel extends StatelessWidget {
  const _ClipsPanel();

  @override
  Widget build(BuildContext context) {
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('Кліпи', style: Theme.of(context).textTheme.titleMedium),
              const Spacer(),
              const Text('0', style: TextStyle(color: AppColors.textMuted)),
            ],
          ),
          const Expanded(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.video_library_outlined, size: 40, color: AppColors.textMuted),
                  SizedBox(height: 12),
                  Text('Тут будуть ваші сирі кліпи'),
                  SizedBox(height: 4),
                  Text(
                    'Імпорт перетягуванням — у наступному оновленні',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlayerPanel extends StatelessWidget {
  const _PlayerPanel();

  @override
  Widget build(BuildContext context) {
    return Panel(
      child: Center(
        child: AspectRatio(
          aspectRatio: 9 / 16,
          child: Container(
            decoration: BoxDecoration(
              color: AppColors.background,
              borderRadius: BorderRadius.circular(kRadius),
              border: Border.all(color: AppColors.border),
            ),
            child: const Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.play_circle_outline, size: 48, color: AppColors.textMuted),
                SizedBox(height: 8),
                Text('9:16 · 1080×1920', style: TextStyle(color: AppColors.textMuted)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
