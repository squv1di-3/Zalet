import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/app_section.dart';
import '../../models/idea.dart';
import '../../models/script.dart';
import '../../state/create_controller.dart';
import '../../state/project_controller.dart';
import '../../state/providers.dart';
import '../../state/script_controller.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';
import '../../widgets/panel.dart';
import 'shot_list.dart';
import 'teleprompter.dart';

/// Права панель: кнопка генерації та сценарій вибраної ідеї.
class ScriptView extends ConsumerWidget {
  const ScriptView({super.key, required this.idea});

  final Idea idea;

  /// Новий сценарій замінює старий, тому питаємо.
  Future<void> _generate(BuildContext context, WidgetRef ref) async {
    final controller = ref.read(scriptControllerProvider.notifier);
    if (idea.script != null) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Написати новий сценарій?'),
          content: const Text('Поточний сценарій цієї ідеї буде замінено.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Лишити'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Замінити'),
            ),
          ],
        ),
      );
      if (sure != true) return;
    }
    await controller.generate(idea.id);
  }

  Future<void> _openFile(BuildContext context, WidgetRef ref, {required bool bible}) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final files = await ref.read(promptFilesProvider.future);
      await files.ensureAll();
      final path = bible ? files.biblePath : files.formatPath(idea.format);
      await Process.start('notepad.exe', [path]);
    } on Exception catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Не вдалося відкрити файл: $e')));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final job = ref.watch(scriptControllerProvider);
    final busy = job.busyId == idea.id;
    final script = idea.script;

    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (busy)
            Row(
              children: [
                const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text('Claude пише сценарій…', style: TextStyle(color: AppColors.textMuted)),
                ),
                TextButton(
                  onPressed: ref.read(scriptControllerProvider.notifier).cancel,
                  child: const Text('Скасувати'),
                ),
              ],
            )
          else
            FilledButton.icon(
              onPressed: job.busyId != null ? null : () => _generate(context, ref),
              icon: const Icon(Icons.auto_awesome, size: 18),
              label: Text(script == null ? 'Згенерувати сценарій' : 'Згенерувати заново'),
            ),
          const SizedBox(height: 4),
          Wrap(
            children: [
              TextButton(
                onPressed: () => _openFile(context, ref, bible: true),
                child: const Text('Біблія каналу'),
              ),
              TextButton(
                onPressed: () => _openFile(context, ref, bible: false),
                child: Text('Шаблон «${idea.format.label}»'),
              ),
            ],
          ),
          if (job.error != null && job.errorId == idea.id)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
              decoration: BoxDecoration(
                color: AppColors.orange.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(kRadius),
                border: Border.all(color: AppColors.orange.withValues(alpha: 0.35)),
              ),
              child: Row(
                children: [
                  Expanded(child: Text(job.error!)),
                  IconButton(
                    onPressed: ref.read(scriptControllerProvider.notifier).dismissError,
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close, size: 18, color: AppColors.textMuted),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          Expanded(
            child: script == null
                ? const Center(
                    child: Text(
                      'Тут з’явиться сценарій:\nназва, три хуки, сцени й заклик.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.textMuted),
                    ),
                  )
                : _Tabs(idea: idea, script: script),
          ),
        ],
      ),
    );
  }
}

/// «Сценарій» і «Шот-лист» під однією кнопкою телесуфлера.
class _Tabs extends ConsumerStatefulWidget {
  const _Tabs({required this.idea, required this.script});

  final Idea idea;
  final Script script;

  @override
  ConsumerState<_Tabs> createState() => _TabsState();
}

class _TabsState extends ConsumerState<_Tabs> {
  var _shots = false;
  var _opening = false;

  /// Проєкт монтажу зі сценарієм усередині.
  Future<void> _montage() async {
    final messenger = ScaffoldMessenger.of(context);
    final idea = widget.idea;
    final ideas = ref.read(ideaControllerProvider.notifier);
    final section = ref.read(sectionProvider.notifier);
    final projects = ref.read(projectControllerProvider.notifier);
    final script = widget.script;
    setState(() => _opening = true);
    try {
      final dir = await projects.openForScript(
        idea.projectDir,
        script.title.isEmpty ? idea.title : script.title,
        script,
      );
      ideas.edit(idea.id, (i) => i.copyWith(projectDir: dir));
      section.select(AppSection.montage);
    } on Exception catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Не вдалося відкрити монтаж: $e')));
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final script = widget.script;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: [
                const ButtonSegment(value: false, label: Text('Сценарій')),
                ButtonSegment(
                  value: true,
                  label: Text('Шот-лист ${script.done.length}/${script.scenes.length}'),
                ),
              ],
              selected: {_shots},
              onSelectionChanged: (v) => setState(() => _shots = v.first),
            ),
            OutlinedButton.icon(
              onPressed: () => Teleprompter.open(context, script),
              icon: const Icon(Icons.slideshow_outlined, size: 18),
              label: const Text('Телесуфлер'),
            ),
            OutlinedButton.icon(
              onPressed: _opening ? null : _montage,
              icon: const Icon(Icons.movie_creation_outlined, size: 18),
              label: const Text('Змонтувати'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: _shots
              ? ShotList(idea: widget.idea, script: script)
              : _ScriptBody(idea: widget.idea, script: script),
        ),
      ],
    );
  }
}

class _ScriptBody extends ConsumerWidget {
  const _ScriptBody({required this.idea, required this.script});

  final Idea idea;
  final Script script;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SelectableText(script.title, style: headingStyle(18)),
          const SizedBox(height: 14),
          const Text('Хук, 0–2 с', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          for (final (i, hook) in script.hooks.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Material(
                color: i == script.hook ? AppColors.lime.withValues(alpha: 0.12) : AppColors.background,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(kRadius),
                  side: BorderSide(color: i == script.hook ? AppColors.lime : AppColors.border),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(kRadius),
                  onTap: () => ref
                      .read(ideaControllerProvider.notifier)
                      .edit(idea.id, (x) => x.copyWith(script: script.copyWith(hook: i))),
                  child: Padding(padding: const EdgeInsets.all(12), child: Text(hook)),
                ),
              ),
            ),
          const SizedBox(height: 8),
          for (final scene in script.scenes) _SceneCard(scene: scene),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.violet.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(kRadius),
              border: Border.all(color: AppColors.violet.withValues(alpha: 0.45)),
            ),
            child: SelectableText('CTA: ${script.cta}'),
          ),
        ],
      ),
    );
  }
}

class _SceneCard extends StatelessWidget {
  const _SceneCard({required this.scene});

  final Scene scene;

  @override
  Widget build(BuildContext context) {
    const muted = TextStyle(fontSize: 12, color: AppColors.textMuted);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(kRadius),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Сцена ${scene.number} · ${scene.timing}',
            style: const TextStyle(fontWeight: FontWeight.w600, color: AppColors.lime),
          ),
          if (scene.shot.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(scene.shot, style: muted),
          ],
          if (scene.action.isNotEmpty) ...[
            const SizedBox(height: 6),
            SelectableText(scene.action),
          ],
          if (scene.screenText.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text('На екрані: ${scene.screenText}', style: const TextStyle(color: AppColors.orange)),
          ],
          if (scene.aiPrompt.isNotEmpty) ...[
            const SizedBox(height: 6),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: SelectableText(scene.aiPrompt, style: muted)),
                IconButton(
                  tooltip: 'Копіювати промпт для AI',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => Clipboard.setData(ClipboardData(text: scene.aiPrompt)),
                  icon: const Icon(Icons.copy, size: 16, color: AppColors.textMuted),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
