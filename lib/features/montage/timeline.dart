import 'dart:math';

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/project.dart';
import '../../models/timeline_track.dart';
import '../../models/transcript.dart';
import '../../state/project_controller.dart';
import '../../theme/app_colors.dart';
import '../../widgets/panel.dart';

/// Таймлайн з доріжками. Кліпи стоять підряд у часі оригіналів; вирізані паузи
/// затемнені. План монтажу від Claude з'явиться на кроці 4.
class Timeline extends ConsumerWidget {
  const Timeline({super.key, required this.session, this.onSelect});

  static const _labelWidth = 130.0;
  static const _rowHeight = 28.0;
  static const _gap = 4.0;
  static const _rulerHeight = 24.0;
  static const height =
      _rulerHeight + (_rowHeight + _gap) * 6 + 26; // 6 доріжок, відступи й рамка панелі

  final ProjectSession session;
  final ValueChanged<String>? onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final project = session.project;
    final clips = project.clips;
    final totalMs = max(30000, clips.fold<int>(0, (sum, c) => sum + c.durationMs));
    final words = <String, List<Word>>{
      for (final clip in clips)
        if (clip.transcriptPath != null)
          clip.id: ref
                  .watch(transcriptProvider(session.absolute(clip.transcriptPath!)))
                  .value
                  ?.words ??
              const [],
    };

    return Panel(
      padding: const EdgeInsets.all(12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: _labelWidth,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(
                  height: _rulerHeight,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Таймлайн',
                        style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                  ),
                ),
                for (final track in TimelineTrack.values)
                  Container(
                    height: _rowHeight,
                    margin: const EdgeInsets.only(top: _gap),
                    child: Row(
                      children: [
                        Dot(track.color),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            track.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final pxPerMs = constraints.maxWidth / totalMs;
                return Column(
                  children: [
                    SizedBox(
                        height: _rulerHeight, child: _Ruler(totalMs: totalMs, pxPerMs: pxPerMs)),
                    for (final track in TimelineTrack.values)
                      Container(
                        height: _rowHeight,
                        margin: const EdgeInsets.only(top: _gap),
                        clipBehavior: ui.Clip.hardEdge,
                        decoration: BoxDecoration(
                          color: AppColors.background,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Stack(children: _blocks(track, project, words, pxPerMs)),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _blocks(
      TimelineTrack track, Project project, Map<String, List<Word>> words, double pxPerMs) {
    final blocks = <Widget>[];
    var offset = 0;
    for (final clip in project.clips) {
      if (clip.durationMs <= 0) continue;
      final selected = clip.id == session.selectedClipId;
      Widget at(int startMs, int endMs, Widget child) => Positioned(
            left: (offset + startMs) * pxPerMs,
            width: max(1.0, (endMs - startMs) * pxPerMs),
            top: 2,
            bottom: 2,
            child: child,
          );

      switch (track) {
        case TimelineTrack.video:
          final cuts = project.cutsFor(clip);
          blocks.add(at(
            0,
            clip.durationMs,
            GestureDetector(
              onTap: onSelect == null ? null : () => onSelect!(clip.id),
              child: Container(
                margin: const EdgeInsets.only(right: 2),
                clipBehavior: ui.Clip.antiAlias,
                decoration: BoxDecoration(
                  color: track.color.withValues(alpha: selected ? 0.35 : 0.18),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: track.color.withValues(alpha: selected ? 1 : 0.5)),
                ),
                child: Stack(
                  children: [
                    // Вирізані паузи затемнені; назва кліпу лишається поверх.
                    for (final cut in cuts)
                      Positioned(
                        left: cut.startMs * pxPerMs,
                        width: max(1.0, cut.durationMs * pxPerMs),
                        top: 0,
                        bottom: 0,
                        child: ColoredBox(color: AppColors.background.withValues(alpha: 0.78)),
                      ),
                    Positioned.fill(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(clip.name,
                              maxLines: 1,
                              overflow: TextOverflow.clip,
                              style: const TextStyle(fontSize: 11, color: AppColors.text)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ));        case TimelineTrack.voice:
          if (!clip.hasAudio) break;
          final ranges = clip.analysisState == AnalysisState.ready
              ? keepRanges(clip.durationMs, project.cutsFor(clip))
              : [TimeRange(0, clip.durationMs)];
          for (final range in ranges) {
            blocks.add(at(range.startMs, range.endMs, _bar(track.color, selected)));
          }
        case TimelineTrack.subtitles:
          for (final word in words[clip.id] ?? const <Word>[]) {
            blocks.add(at(word.startMs, max(word.endMs, word.startMs + 60),
                _bar(track.color, selected)));
          }
        case TimelineTrack.music:
        case TimelineTrack.sfx:
        case TimelineTrack.effects:
          break;
      }
      offset += clip.durationMs;
    }
    return blocks;
  }

  static Widget _bar(Color color, bool selected) => Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: selected ? 0.8 : 0.45),
          borderRadius: BorderRadius.circular(2),
        ),
      );
}

class _Ruler extends StatelessWidget {
  const _Ruler({required this.totalMs, required this.pxPerMs});

  final int totalMs;
  final double pxPerMs;

  @override
  Widget build(BuildContext context) {
    // Крок шкали такий, щоб позначок було не більше восьми.
    const steps = [1, 2, 5, 10, 15, 30, 60, 120, 300];
    final stepS = steps.firstWhere((s) => totalMs / 1000 / s <= 8, orElse: () => 600);
    return Stack(
      children: [
        for (var s = 0; s * 1000 < totalMs; s += stepS)
          Positioned(
            left: s * 1000 * pxPerMs,
            top: 0,
            bottom: 0,
            child: Container(
              padding: const EdgeInsets.only(left: 4),
              alignment: Alignment.centerLeft,
              decoration: const BoxDecoration(
                border: Border(left: BorderSide(color: AppColors.border)),
              ),
              child: Text(
                formatDuration(Duration(seconds: s)),
                style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
              ),
            ),
          ),
      ],
    );
  }
}
