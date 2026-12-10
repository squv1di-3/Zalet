import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/idea.dart';
import '../../models/script.dart';
import '../../state/create_controller.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';

/// Чекліст кадрів: що зняти, з галочками. Галочки зберігаються разом з ідеєю.
class ShotList extends ConsumerWidget {
  const ShotList({super.key, required this.idea, required this.script});

  final Idea idea;
  final Script script;

  void _save(WidgetRef ref, Set<int> done) => ref
      .read(ideaControllerProvider.notifier)
      .edit(idea.id, (i) => i.copyWith(script: i.script?.copyWith(done: done)));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final done = script.done;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Знято ${done.length} з ${script.scenes.length}',
                style: const TextStyle(color: AppColors.textMuted),
              ),
            ),
            TextButton(
              onPressed: done.isEmpty ? null : () => _save(ref, const {}),
              child: const Text('Зняти галочки'),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Expanded(
          child: ListView(
            children: [
              for (final scene in script.scenes)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _ShotTile(
                    scene: scene,
                    done: done.contains(scene.number),
                    onChanged: (checked) => _save(
                      ref,
                      checked ? {...done, scene.number} : done.difference({scene.number}),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ShotTile extends StatelessWidget {
  const _ShotTile({required this.scene, required this.done, required this.onChanged});

  final Scene scene;
  final bool done;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final strike = done ? TextDecoration.lineThrough : null;
    return Material(
      color: AppColors.background,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kRadius),
        side: BorderSide(color: done ? AppColors.teal : AppColors.border),
      ),
      child: CheckboxListTile(
        value: done,
        onChanged: (v) => onChanged(v ?? false),
        controlAffinity: ListTileControlAffinity.leading,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(kRadius)),
        title: Text(
          'Сцена ${scene.number} · ${scene.timing}',
          style: TextStyle(fontWeight: FontWeight.w600, decoration: strike),
        ),
        subtitle: Text(
          [scene.shot, scene.action].where((t) => t.isNotEmpty).join('\n'),
          maxLines: 5,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12, color: AppColors.textMuted, decoration: strike),
        ),
      ),
    );
  }
}
