import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/app_section.dart';
import '../../models/project.dart';
import '../../state/project_controller.dart';
import '../../state/providers.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';
import '../../widgets/panel.dart';
import '../../widgets/tools_banner.dart';
import 'clips_panel.dart';
import 'plan_bar.dart';
import 'project_picker.dart';
import 'script_hint.dart';
import 'timeline.dart';
import 'transcript_panel.dart';
import 'player_state.dart';
import 'video_view.dart';

class MontageScreen extends ConsumerWidget {
  const MontageScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(projectControllerProvider);
    if (session == null) return const ProjectPicker();
    final controller = ref.read(projectControllerProvider.notifier);
    final project = session.project;

    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: project.name,
            subtitle: _subtitle(session),
            trailing: Row(
              children: [
                if (project.script case final script?) ...[
                  ScriptHintButton(script: script),
                  const SizedBox(width: 8),
                ],
                FilledButton.icon(
                  onPressed: () => pickClips(ref),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Додати кліпи'),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: project.clips.isEmpty
                      ? null
                      : () => ref.read(sectionProvider.notifier).select(AppSection.publish),
                  icon: const Icon(Icons.send_outlined, size: 18),
                  label: const Text('Опублікувати'),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: () => controller.close(forget: true),
                  child: const Text('Закрити проєкт'),
                ),
              ],
            ),
          ),
          const ToolsBanner(),
          if (session.recovered)
            _Notice(
              color: AppColors.teal,
              icon: Icons.restore,
              text: 'Проєкт відновлено після аварійного завершення. '
                  'Недороблені proxy-копії й розпізнавання мови доробляються.',
              onClose: controller.dismissMessage,
            ),
          if (session.message != null)
            _Notice(
              color: AppColors.orange,
              icon: Icons.info_outline,
              text: session.message!,
              onClose: controller.dismissMessage,
            ),
          const SizedBox(height: 16),
          PlanBar(session: session),
          const SizedBox(height: 16),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(width: 320, child: ClipsPanel(session: session)),
                const SizedBox(width: 16),
                Expanded(child: _PlayerPanel(session: session)),
                const SizedBox(width: 16),
                SizedBox(width: 360, child: SidePanel(session: session)),
              ],
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: Timeline.heightFor(context),
            child: Timeline(session: session, onSelect: controller.select),
          ),
        ],
      ),
    );
  }

  String _subtitle(ProjectSession session) {
    final project = session.project;
    final saved = session.savedAt;
    String two(int n) => n.toString().padLeft(2, '0');
    return [
      'Кліпів: ${project.clips.length}',
      formatDuration(project.totalDuration),
      if (project.cutPauses && project.editedDuration < project.totalDuration)
        'без пауз ${formatDuration(project.editedDuration)}',
      if (saved != null) 'збережено о ${two(saved.hour)}:${two(saved.minute)}:${two(saved.second)}',
    ].join(' · ');
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.color, required this.icon, required this.text, this.onClose});

  final Color color;
  final IconData icon;
  final String text;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(top: 16),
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
            Expanded(child: Text(text)),
            if (onClose != null)
              IconButton(
                onPressed: onClose,
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.close, size: 18, color: AppColors.textMuted),
              ),
          ],
        ),
      );
}

class _PlayerPanel extends ConsumerWidget {
  const _PlayerPanel({required this.session});

  final ProjectSession session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final clip = session.selectedClip;
    final path = previewPathFor(session, clip);
    final proxyReady = clip != null && path != null && path != clip.sourcePath;
    return Panel(
      child: Column(
        children: [
          Expanded(
            child: Center(
              child: AspectRatio(
                aspectRatio: 9 / 16,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(kRadius),
                  child: Container(
                    decoration: BoxDecoration(
                      color: AppColors.background,
                      border: Border.all(color: AppColors.border),
                      borderRadius: BorderRadius.circular(kRadius),
                    ),
                    child: path == null
                        ? const Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.play_circle_outline, size: 48, color: AppColors.textMuted),
                              SizedBox(height: 8),
                              Text('9:16 · 1080×1920', style: TextStyle(color: AppColors.textMuted)),
                            ],
                          )
                        : ref.watch(videoViewBuilderProvider)(path),
                  ),
                ),
              ),
            ),
          ),
          if (clip != null) ...[
            const SizedBox(height: 10),
            Text(
              proxyReady ? '${clip.name} · proxy 540p' : '${clip.name} · оригінал (proxy ще готується)',
              style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ],
        ],
      ),
    );
  }
}
