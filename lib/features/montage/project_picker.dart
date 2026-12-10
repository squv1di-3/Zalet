import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/project.dart';
import '../../state/project_controller.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';
import '../../widgets/panel.dart';
import '../../widgets/tools_banner.dart';

/// Вибір або створення проєкту, коли жоден не відкритий.
class ProjectPicker extends ConsumerWidget {
  const ProjectPicker({super.key});

  Future<void> _run(BuildContext context, Future<void> Function() action) async {
    try {
      await action();
    } on Exception catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _createProject(BuildContext context, WidgetRef ref) async {
    final name = await showDialog<String>(context: context, builder: (_) => const _NameDialog());
    if (name == null || name.trim().isEmpty || !context.mounted) return;
    await _run(context, () => ref.read(projectControllerProvider.notifier).create(name));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final projects = ref.watch(projectListProvider);
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: 'Монтаж',
            subtitle: 'Сирі кліпи → готове відео 9:16 з субтитрами',
            trailing: FilledButton.icon(
              onPressed: () => _createProject(context, ref),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Новий проєкт'),
            ),
          ),
          const ToolsBanner(),
          const SizedBox(height: 24),
          Text('Проєкти', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          Expanded(
            child: projects.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Text('Не вдалося прочитати папку проєктів: $e',
                  style: const TextStyle(color: AppColors.orange)),
              data: (list) => list.isEmpty
                  ? const _Empty()
                  : ListView.separated(
                      itemCount: list.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, i) => _ProjectTile(
                        summary: list[i],
                        onOpen: () => _run(context,
                            () => ref.read(projectControllerProvider.notifier).open(list[i].dir)),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.movie_filter_outlined, size: 44, color: AppColors.violet),
            const SizedBox(height: 12),
            Text('Ще жодного проєкту', style: headingStyle(18)),
            const SizedBox(height: 6),
            const Text('Створіть проєкт і перетягніть у нього сирі кліпи.',
                style: TextStyle(color: AppColors.textMuted)),
          ],
        ),
      );
}

class _ProjectTile extends StatelessWidget {
  const _ProjectTile({required this.summary, required this.onOpen});

  final ProjectSummary summary;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final d = summary.updatedAt;
    String two(int n) => n.toString().padLeft(2, '0');
    final date = '${two(d.day)}.${two(d.month)}.${d.year}, ${two(d.hour)}:${two(d.minute)}';
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(kRadiusLarge),
        onTap: onOpen,
        child: Panel(
          child: Row(
            children: [
              const Icon(Icons.folder_outlined, color: AppColors.lime),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(summary.name, style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 2),
                    Text('Кліпів: ${summary.clipCount} · змінено $date',
                        style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: AppColors.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}

class _NameDialog extends StatefulWidget {
  const _NameDialog();

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() => Navigator.of(context).pop(_controller.text);

  @override
  Widget build(BuildContext context) => AlertDialog(
        backgroundColor: AppColors.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(kRadiusLarge)),
        title: Text('Новий проєкт', style: headingStyle(18)),
        content: SizedBox(
          width: 380,
          child: TextField(
            controller: _controller,
            autofocus: true,
            decoration: const InputDecoration(hintText: 'Назва, наприклад «Кава вдома»'),
            onSubmitted: (_) => _submit(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Скасувати')),
          FilledButton(onPressed: _submit, child: const Text('Створити')),
        ],
      );
}
