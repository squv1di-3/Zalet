import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/app_section.dart';
import '../state/providers.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../widgets/panel.dart';

class SideMenu extends ConsumerWidget {
  const SideMenu({super.key});

  static const width = 220.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(sectionProvider);
    return Container(
      width: width,
      padding: const EdgeInsets.fromLTRB(14, 24, 14, 14),
      decoration: const BoxDecoration(
        color: AppColors.panel,
        border: Border(right: BorderSide(color: AppColors.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 12),
            child: Text(
              'ZALET',
              style: headingStyle(24, color: AppColors.lime).copyWith(
                fontWeight: FontWeight.w700,
                letterSpacing: 1.5,
              ),
            ),
          ),
          const SizedBox(height: 28),
          for (final section in AppSection.values)
            if (section != AppSection.settings)
              _MenuItem(section: section, selected: section == current),
          const Spacer(),
          const _ToolsIndicator(),
          const SizedBox(height: 8),
          _MenuItem(section: AppSection.settings, selected: current == AppSection.settings),
        ],
      ),
    );
  }
}

class _MenuItem extends ConsumerWidget {
  const _MenuItem({required this.section, required this.selected});

  final AppSection section;
  final bool selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final color = selected
        ? AppColors.text
        : section.ready
            ? AppColors.text
            : AppColors.textMuted;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: selected ? AppColors.card : Colors.transparent,
        borderRadius: BorderRadius.circular(kRadius),
        child: InkWell(
          borderRadius: BorderRadius.circular(kRadius),
          onTap: () => ref.read(sectionProvider.notifier).select(section),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: Row(
              children: [
                Icon(section.icon, size: 20, color: selected ? AppColors.lime : color),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    section.label,
                    style: TextStyle(
                      color: color,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
                if (!section.ready) ...[
                  const SizedBox(width: 6),
                  const Text('скоро', style: TextStyle(fontSize: 10, color: AppColors.textMuted)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Коротко показує, чи все встановлено; клік відкриває налаштування.
class _ToolsIndicator extends ConsumerWidget {
  const _ToolsIndicator();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final statuses = ref.watch(toolStatusProvider);
    final missing = ref.watch(missingToolsProvider);
    final (color, text) = switch (statuses) {
      AsyncLoading() => (AppColors.textMuted, 'Перевіряю інструменти…'),
      AsyncError() => (AppColors.orange, 'Не вдалося перевірити інструменти'),
      _ when missing.isEmpty => (AppColors.teal, 'Інструменти готові'),
      _ => (AppColors.orange, 'Бракує: ${missing.map((t) => t.label).join(', ')}'),
    };
    return InkWell(
      borderRadius: BorderRadius.circular(kRadius),
      onTap: () => ref.read(sectionProvider.notifier).select(AppSection.settings),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(padding: const EdgeInsets.only(top: 5), child: Dot(color)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(text, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
            ),
          ],
        ),
      ),
    );
  }
}
