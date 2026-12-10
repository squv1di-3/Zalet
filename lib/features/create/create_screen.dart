import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/idea.dart';
import '../../state/create_controller.dart';
import '../../state/long_cut_controller.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';
import '../../widgets/panel.dart';
import 'idea_form.dart';
import 'long_cut_screen.dart';
import 'script_view.dart';

/// Екран «Створити»: банк ідей ліворуч, вибрана ідея праворуч.
class CreateScreen extends ConsumerWidget {
  const CreateScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(longCutControllerProvider.select((s) => s.open))) return const LongCutScreen();
    final state = ref.watch(ideaControllerProvider);
    final bank = state.value;
    if (bank == null) {
      return Center(
        child: state.hasError
            ? Text('Не вдалося відкрити банк ідей: ${state.error}')
            : const CircularProgressIndicator(),
      );
    }
    final controller = ref.read(ideaControllerProvider.notifier);
    final selected = bank.selected;
    final saved = bank.savedAt;
    String two(int n) => n.toString().padLeft(2, '0');

    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: 'Створити',
            subtitle: [
              'Ідей: ${bank.ideas.length}',
              if (saved != null)
                'збережено о ${two(saved.hour)}:${two(saved.minute)}:${two(saved.second)}',
            ].join(' · '),
            trailing: Row(
              children: [
                OutlinedButton.icon(
                  onPressed: ref.read(longCutControllerProvider.notifier).show,
                  icon: const Icon(Icons.content_cut, size: 18),
                  label: const Text('Нарізати довге відео'),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: controller.add,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Нова ідея'),
                ),
              ],
            ),
          ),
          if (bank.message != null)
            Container(
              margin: const EdgeInsets.only(top: 16),
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              decoration: BoxDecoration(
                color: AppColors.orange.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(kRadius),
                border: Border.all(color: AppColors.orange.withValues(alpha: 0.35)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.error_outline, color: AppColors.orange, size: 20),
                  const SizedBox(width: 12),
                  Expanded(child: Text(bank.message!)),
                  IconButton(
                    onPressed: controller.dismissMessage,
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close, size: 18, color: AppColors.textMuted),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 16),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(width: 260, child: _BankPanel(bank: bank)),
                const SizedBox(width: 16),
                if (selected == null)
                  const Expanded(child: _Empty())
                else ...[
                  Expanded(flex: 5, child: IdeaForm(key: ValueKey(selected.id), idea: selected)),
                  const SizedBox(width: 16),
                  Expanded(flex: 6, child: ScriptView(key: ValueKey('s${selected.id}'), idea: selected)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Empty extends ConsumerWidget {
  const _Empty();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Panel(
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.lightbulb_outline, size: 48, color: AppColors.textMuted),
          const SizedBox(height: 12),
          const Text('Запишіть першу ідею', style: TextStyle(color: AppColors.textMuted)),
          const SizedBox(height: 16),
          OutlinedButton(
            onPressed: ref.read(ideaControllerProvider.notifier).add,
            child: const Text('Записати ідею'),
          ),
        ],
      ),
    ),
  );
}

class _BankPanel extends ConsumerWidget {
  const _BankPanel({required this.bank});

  final IdeaBank bank;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Panel(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 4, 4, 10),
            child: Text('Банк ідей', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
          ),
          Expanded(
            child: bank.ideas.isEmpty
                ? const Padding(
                    padding: EdgeInsets.all(4),
                    child: Text('Поки порожньо', style: TextStyle(color: AppColors.textMuted)),
                  )
                : ListView.separated(
                    itemCount: bank.ideas.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 4),
                    itemBuilder: (context, i) => _IdeaTile(
                      idea: bank.ideas[i],
                      selected: bank.ideas[i].id == bank.selectedId,
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _IdeaTile extends ConsumerWidget {
  const _IdeaTile({required this.idea, required this.selected});

  final Idea idea;
  final bool selected;

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final controller = ref.read(ideaControllerProvider.notifier);
    if (!idea.isEmpty) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Видалити ідею?'),
          content: Text('«${idea.title}»', maxLines: 3, overflow: TextOverflow.ellipsis),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Скасувати'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Видалити'),
            ),
          ],
        ),
      );
      if (sure != true) return;
    }
    controller.delete(idea.id);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final date = idea.createdAt;
    String two(int n) => n.toString().padLeft(2, '0');
    return Material(
      color: selected ? AppColors.background : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kRadius),
        side: BorderSide(color: selected ? AppColors.lime : Colors.transparent),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(kRadius),
        onTap: () => ref.read(ideaControllerProvider.notifier).select(idea.id),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      idea.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${idea.format.label} · ${idea.tone.label} · '
                      '${two(date.day)}.${two(date.month)}',
                      style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Видалити ідею',
                visualDensity: VisualDensity.compact,
                onPressed: () => _delete(context, ref),
                icon: const Icon(Icons.close, size: 18, color: AppColors.textMuted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
