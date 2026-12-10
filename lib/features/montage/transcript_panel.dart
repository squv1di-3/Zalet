import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/project.dart';
import '../../models/transcript.dart';
import '../../state/project_controller.dart';
import '../../theme/app_colors.dart';
import '../../widgets/panel.dart';
import 'player_state.dart';

String seconds(int ms) => (ms / 1000).toStringAsFixed(1).replaceAll('.', ',');

/// Праворуч від програвача: паузи й розпізнаний текст вибраного кліпу.
class TranscriptPanel extends ConsumerWidget {
  const TranscriptPanel({super.key, required this.session});

  final ProjectSession session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final clip = session.selectedClip;
    return Panel(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _PauseSettings(session: session),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Divider(height: 1, color: AppColors.border),
          ),
          Row(
            children: [
              Text('Текст', style: Theme.of(context).textTheme.titleMedium),
              const Spacer(),
              if (clip != null &&
                  clip.hasAudio &&
                  (clip.analysisState == AnalysisState.ready ||
                      clip.analysisState == AnalysisState.failed))
                IconButton(
                  tooltip: 'Розпізнати ще раз',
                  visualDensity: VisualDensity.compact,
                  onPressed: () =>
                      ref.read(projectControllerProvider.notifier).reanalyze(clip.id),
                  icon: const Icon(Icons.refresh, size: 18, color: AppColors.textMuted),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(child: _Body(session: session, clip: clip)),
        ],
      ),
    );
  }
}

class _PauseSettings extends ConsumerWidget {
  const _PauseSettings({required this.session});

  final ProjectSession session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final project = session.project;
    final controller = ref.read(projectControllerProvider.notifier);
    final clip = session.selectedClip;
    final cuts = clip == null ? const <TimeRange>[] : project.cutsFor(clip);
    const muted = TextStyle(fontSize: 12, color: AppColors.textMuted);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text('Вирізати паузи', style: Theme.of(context).textTheme.titleMedium),
            ),
            Switch(
              value: project.cutPauses,
              activeThumbColor: AppColors.onLime,
              activeTrackColor: AppColors.lime,
              onChanged: controller.setCutPauses,
            ),
          ],
        ),
        Text('Паузи від ${seconds(project.minPauseMs)} с', style: muted),
        Slider(
          value: project.minPauseMs.toDouble(),
          min: 300,
          max: 1500,
          divisions: 12,
          activeColor: AppColors.lime,
          inactiveColor: AppColors.border,
          label: '${seconds(project.minPauseMs)} с',
          onChanged: project.cutPauses ? (v) => controller.setMinPause(v.round()) : null,
        ),
        Text(
          switch (clip) {
            null => 'Виберіть кліп',
            Clip(analysisState: AnalysisState.noAudio) => 'У кліпі немає звуку',
            Clip(analysisState: AnalysisState.ready) when !project.cutPauses =>
              'Паузи лишаються як є',
            Clip(analysisState: AnalysisState.ready) => cuts.isEmpty
                ? 'Пауз для вирізання немає'
                : 'Пауз: ${cuts.length} · −${seconds(totalMs(cuts))} с у цьому кліпі',
            _ => 'Паузи з’являться після аналізу звуку',
          },
          style: muted,
        ),
      ],
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body({required this.session, required this.clip});

  final ProjectSession session;
  final Clip? clip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final clip = this.clip;
    const muted = TextStyle(color: AppColors.textMuted);
    if (clip == null) return const Text('Виберіть кліп ліворуч.', style: muted);
    switch (clip.analysisState) {
      case AnalysisState.noAudio:
        return const Text('У кліпі немає звуку: розпізнавати нічого.', style: muted);
      case AnalysisState.pending:
        return Text(
          clip.proxyState == ProxyState.failed
              ? 'Спершу треба виправити помилку з кліпом.'
              : 'У черзі. Спершу готуються proxy-копії, потім розпізнається мова.',
          style: muted,
        );
      case AnalysisState.working:
        final value = session.progress[clip.id];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              value == null || value < 0.1
                  ? 'Шукаю паузи…'
                  : 'Розпізнаю мову: ${(value * 100).round()}%',
              style: muted,
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                  value: value, minHeight: 4, backgroundColor: AppColors.border),
            ),
          ],
        );
      case AnalysisState.failed:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(clip.analysisError ?? 'Не вдалося розпізнати мову',
                style: const TextStyle(color: AppColors.orange)),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () => ref.read(projectControllerProvider.notifier).retry(clip.id),
              child: const Text('Ще раз'),
            ),
          ],
        );
      case AnalysisState.ready:
        final path = clip.transcriptPath;
        if (path == null) return const Text('Мови не знайдено.', style: muted);
        return ref.watch(transcriptProvider(session.absolute(path))).when(
              loading: () => const SizedBox.shrink(),
              error: (e, _) => Text('Не вдалося прочитати текст: $e',
                  style: const TextStyle(color: AppColors.orange)),
              data: (transcript) => transcript == null || transcript.words.isEmpty
                  ? const Text('Мови не знайдено.', style: muted)
                  : _Words(session: session, clip: clip, transcript: transcript),
            );
    }
  }
}

class _Words extends ConsumerWidget {
  const _Words({required this.session, required this.clip, required this.transcript});

  final ProjectSession session;
  final Clip clip;
  final Transcript transcript;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = previewPathFor(session, clip);
    final position = ref.watch(playerPositionProvider);
    final now = position != null && position.path == path ? position.ms : null;
    final doubtful = transcript.words.where((w) => w.doubtful).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Слів: ${transcript.words.length}'
          '${doubtful > 0 ? ' · сумнівних: $doubtful (підкреслені)' : ''}'
          ' · клік по слову перемотує відео',
          style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: SingleChildScrollView(
            child: Wrap(
              spacing: 2,
              runSpacing: 4,
              children: [
                for (final word in transcript.words)
                  _WordChip(
                    word: word,
                    playing: now != null && now >= word.startMs && now < word.endMs,
                    onTap: path == null
                        ? null
                        : () => ref.read(seekRequestProvider.notifier).seek(path, word.startMs),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _WordChip extends StatelessWidget {
  const _WordChip({required this.word, required this.playing, this.onTap});

  final Word word;
  final bool playing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: '${seconds(word.startMs)}–${seconds(word.endMs)} с'
            '${word.doubtful ? ' · whisper не впевнений' : ''}',
        waitDuration: const Duration(milliseconds: 600),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            decoration: BoxDecoration(
              color: playing ? AppColors.lime : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              word.text,
              style: TextStyle(
                fontSize: 15,
                height: 1.4,
                color: playing ? AppColors.onLime : AppColors.text,
                decoration: word.doubtful ? TextDecoration.underline : null,
                decorationColor: AppColors.orange,
                decorationThickness: 2,
              ),
            ),
          ),
        ),
      );
}
