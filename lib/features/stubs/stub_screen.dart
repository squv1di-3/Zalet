import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/app_section.dart';
import '../../state/providers.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';
import '../../widgets/panel.dart';

class StubScreen extends ConsumerWidget {
  const StubScreen({super.key, required this.section});

  final AppSection section;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Center(
      child: SizedBox(
        width: 420,
        child: Panel(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(section.icon, size: 40, color: AppColors.violet),
              const SizedBox(height: 16),
              Text(section.label, style: headingStyle(20)),
              const SizedBox(height: 8),
              const Text(
                'Цей розділ з’явиться пізніше. Зараз працює «Монтаж».',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.textMuted),
              ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: () => ref.read(sectionProvider.notifier).select(AppSection.montage),
                child: const Text('Перейти до монтажу'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
