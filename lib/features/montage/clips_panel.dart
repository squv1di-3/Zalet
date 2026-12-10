import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/project.dart';
import '../../state/project_controller.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';

/// Відкриває вікно вибору відео й додає їх у проєкт.
Future<void> pickClips(WidgetRef ref) async {
  final files = await FilePicker.pickFiles(
    dialogTitle: 'Кліпи для монтажу',
    type: FileType.custom,
    allowedExtensions: [for (final ext in kVideoExtensions) ext.substring(1)],
  );
  final paths = [for (final f in files) ?f.path];
  if (paths.isNotEmpty) await ref.read(projectControllerProvider.notifier).addFiles(paths);
}

class ClipsPanel extends ConsumerStatefulWidget {
  const ClipsPanel({super.key, required this.session});

  final ProjectSession session;

  @override
  ConsumerState<ClipsPanel> createState() => _ClipsPanelState();
}

class _ClipsPanelState extends ConsumerState<ClipsPanel> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final clips = session.project.clips;
    final controller = ref.read(projectControllerProvider.notifier);

    return DropTarget(
      onDragEntered: (_) => setState(() => _hover = true),
      onDragExited: (_) => setState(() => _hover = false),
      onDragDone: (details) {
        setState(() => _hover = false);
        controller.addFiles([for (final f in details.files) f.path]);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: _hover ? AppColors.lime.withValues(alpha: 0.06) : AppColors.card,
          borderRadius: BorderRadius.circular(kRadiusLarge),
          border: Border.all(color: _hover ? AppColors.lime : AppColors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 2, 0, 8),
              child: Row(
                children: [
                  Text('Кліпи', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(width: 8),
                  Text('${clips.length}', style: const TextStyle(color: AppColors.textMuted)),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Додати кліпи',
                    onPressed: () => pickClips(ref),
                    icon: const Icon(Icons.add, color: AppColors.lime),
                  ),
                ],
              ),
            ),
            Expanded(
              child: clips.isEmpty
                  ? const _DropHint()
                  : ListView.separated(
                      itemCount: clips.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                      itemBuilder: (context, i) => _ClipTile(
                        clip: clips[i],
                        session: session,
                        selected: clips[i].id == session.selectedClipId,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DropHint extends StatelessWidget {
  const _DropHint();

  @override
  Widget build(BuildContext context) => const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.file_download_outlined, size: 40, color: AppColors.textMuted),
            SizedBox(height: 12),
            Text('Перетягніть сюди сирі кліпи'),
            SizedBox(height: 4),
            Text(
              'або натисніть «+». MP4, MOV, MKV…\nОригінали лишаються на місці.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ],
        ),
      );
}

class _ClipTile extends ConsumerWidget {
  const _ClipTile({required this.clip, required this.session, required this.selected});

  final Clip clip;
  final ProjectSession session;
  final bool selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(projectControllerProvider.notifier);
    final details = [
      if (clip.probed) formatDuration(clip.duration),
      if (clip.width > 0) '${clip.width}×${clip.height}',
      if (clip.fps > 0) '${clip.fps.round()} fps',
    ].join(' · ');

    return Material(
      color: selected ? AppColors.background : Colors.transparent,
      borderRadius: BorderRadius.circular(kRadius),
      child: InkWell(
        borderRadius: BorderRadius.circular(kRadius),
        onTap: () => controller.select(clip.id),
        child: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(kRadius),
            border: Border.all(color: selected ? AppColors.lime : Colors.transparent),
          ),
          child: Row(
            children: [
              _Thumb(path: clip.thumbPath == null ? null : session.absolute(clip.thumbPath!)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(clip.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    if (details.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(details,
                          style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                    ],
                    const SizedBox(height: 6),
                    _Status(clip: clip, progress: session.progress[clip.id]),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Прибрати з проєкту (оригінал лишиться)',
                visualDensity: VisualDensity.compact,
                onPressed: () => controller.removeClip(clip.id),
                icon: const Icon(Icons.close, size: 18, color: AppColors.textMuted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.path});

  final String? path;

  @override
  Widget build(BuildContext context) {
    const placeholder = Center(child: Icon(Icons.movie_outlined, color: AppColors.textMuted));
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: 48,
        height: 64,
        color: AppColors.background,
        child: path == null
            ? placeholder
            : Image.file(
                File(path!),
                fit: BoxFit.cover,
                cacheWidth: 120,
                errorBuilder: (_, _, _) => placeholder,
              ),
      ),
    );
  }
}

class _Status extends ConsumerWidget {
  const _Status({required this.clip, this.progress});

  final Clip clip;
  final double? progress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const small = TextStyle(fontSize: 11, color: AppColors.textMuted);
    void retry() => ref.read(projectControllerProvider.notifier).retry(clip.id);

    switch (clip.proxyState) {
      case ProxyState.pending:
        return const Text('У черзі', style: small);
      case ProxyState.working:
        return _Progress(value: progress, label: progress == null ? 'Аналіз…' : 'Proxy');
      case ProxyState.failed:
        return _Failure(message: clip.error ?? 'Помилка', onRetry: retry);
      case ProxyState.ready:
        break;
    }
    switch (clip.analysisState) {
      case AnalysisState.pending:
        return const Text('Proxy готова · мова в черзі', style: small);
      case AnalysisState.working:
        return _Progress(
          value: progress,
          label: progress == null || progress! < 0.1 ? 'Паузи' : 'Мова',
        );
      case AnalysisState.failed:
        return _Failure(message: clip.analysisError ?? 'Не вдалося розпізнати мову', onRetry: retry);
      case AnalysisState.noAudio:
        return const Text('Готовий · без звуку',
            style: TextStyle(fontSize: 11, color: AppColors.teal));
      case AnalysisState.ready:
        return Text('Готовий · слів: ${clip.wordCount}',
            style: const TextStyle(fontSize: 11, color: AppColors.teal));
    }
  }
}

class _Progress extends StatelessWidget {
  const _Progress({required this.value, required this.label});

  final double? value;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: value,
                minHeight: 4,
                backgroundColor: AppColors.border,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(value == null ? label : '$label ${(value! * 100).round()}%',
              style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
        ],
      );
}

class _Failure extends StatelessWidget {
  const _Failure({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Expanded(
            child: Tooltip(
              message: message,
              child: Text(message,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: AppColors.orange)),
            ),
          ),
          TextButton(
            onPressed: onRetry,
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
            child: const Text('Ще раз', style: TextStyle(fontSize: 12)),
          ),
        ],
      );
}