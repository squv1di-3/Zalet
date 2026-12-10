import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/edit_plan.dart';
import '../../models/project.dart';
import '../../models/timeline_track.dart';
import '../../models/transcript.dart';
import '../../state/plan_controller.dart';
import '../../state/project_controller.dart';
import '../../theme/app_colors.dart';
import '../../widgets/panel.dart';
import 'player_state.dart';

/// Таймлайн з доріжками. Два вигляди:
/// - «План» — фінальне відео: склейки, субтитри, ефекти (якщо план є);
/// - «Кліпи» — оригінали підряд, вирізані паузи затемнені.
class Timeline extends ConsumerStatefulWidget {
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
  ConsumerState<Timeline> createState() => _TimelineState();
}

class _TimelineState extends ConsumerState<Timeline> {
  bool _showClips = false;

  ProjectSession get session => widget.session;

  @override
  Widget build(BuildContext context) {
    final project = session.project;
    final plan = ref.watch(editPlanProvider).value;
    final planMode = plan != null && !_showClips;
    final rawMs = project.clips.fold<int>(0, (sum, c) => sum + c.durationMs);
    final totalMs = max(30000, planMode ? plan.durationMs : rawMs);
    final words = <String, List<Word>>{
      if (!planMode)
        for (final clip in project.clips)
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
            width: Timeline._labelWidth,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: Timeline._rulerHeight,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: plan == null
                        ? const Text('Таймлайн',
                            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13))
                        : Tooltip(
                            message: planMode ? 'Показати оригінали' : 'Показати план',
                            child: InkWell(
                              borderRadius: BorderRadius.circular(6),
                              onTap: () => setState(() => _showClips = !_showClips),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(planMode ? 'План' : 'Кліпи',
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w600, fontSize: 13)),
                                  const SizedBox(width: 4),
                                  const Icon(Icons.swap_horiz,
                                      size: 16, color: AppColors.textMuted),
                                ],
                              ),
                            ),
                          ),
                  ),
                ),
                for (final track in TimelineTrack.values)
                  Container(
                    height: Timeline._rowHeight,
                    margin: const EdgeInsets.only(top: Timeline._gap),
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
                        height: Timeline._rulerHeight,
                        child: _Ruler(totalMs: totalMs, pxPerMs: pxPerMs)),
                    for (final track in TimelineTrack.values)
                      Container(
                        height: Timeline._rowHeight,
                        margin: const EdgeInsets.only(top: Timeline._gap),
                        clipBehavior: ui.Clip.hardEdge,
                        decoration: BoxDecoration(
                          color: AppColors.background,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Stack(
                          children: planMode
                              ? _planBlocks(track, plan, pxPerMs)
                              : _clipBlocks(track, project, words, pxPerMs),
                        ),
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

  static Widget _at(int startMs, int endMs, double pxPerMs, Widget child) => Positioned(
        left: startMs * pxPerMs,
        width: max(1.0, (endMs - startMs) * pxPerMs),
        top: 2,
        bottom: 2,
        child: child,
      );

  static Widget _bar(Color color, bool selected) => Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: selected ? 0.8 : 0.45),
          borderRadius: BorderRadius.circular(2),
        ),
      );

  static Widget _label(String text, Color color, bool selected,
          {List<Widget> under = const []}) =>
      Container(
        margin: const EdgeInsets.only(right: 1),
        clipBehavior: ui.Clip.antiAlias,
        decoration: BoxDecoration(
          color: color.withValues(alpha: selected ? 0.35 : 0.18),
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: color.withValues(alpha: selected ? 1 : 0.5)),
        ),
        child: Stack(
          children: [
            ...under,
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(text,
                      maxLines: 1,
                      overflow: TextOverflow.clip,
                      style: const TextStyle(fontSize: 11, color: AppColors.text)),
                ),
              ),
            ),
          ],
        ),
      );

  // ---------- вигляд «План» ----------

  List<Widget> _planBlocks(TimelineTrack track, EditPlan plan, double pxPerMs) {
    final clips = {for (final c in session.project.clips) c.id: c};
    switch (track) {
      case TimelineTrack.video:
      case TimelineTrack.voice:
        return [
          for (final seg in plan.segments)
            _at(
              seg.outStartMs,
              seg.outEndMs,
              pxPerMs,
              GestureDetector(
                onTap: () {
                  widget.onSelect?.call(seg.clipId);
                  final path = previewPathFor(session, clips[seg.clipId]);
                  if (path != null) {
                    ref.read(seekRequestProvider.notifier).seek(path, seg.sourceStartMs);
                  }
                },
                child: track == TimelineTrack.video
                    ? _label(clips[seg.clipId]?.name ?? '', track.color,
                        seg.clipId == session.selectedClipId)
                    : clips[seg.clipId]?.hasAudio ?? false
                        ? _bar(track.color, seg.clipId == session.selectedClipId)
                        : const SizedBox.shrink(),
              ),
            ),
        ];
      case TimelineTrack.subtitles:
        return [
          for (final w in plan.subtitles)
            _at(w.startMs, max(w.endMs, w.startMs + 60), pxPerMs, _bar(track.color, true)),
        ];
      case TimelineTrack.effects:
        return [
          for (final cue in plan.effects)
            _at(cue.atMs, cue.endMs, pxPerMs, _label('', track.color, true)),
        ];
      case TimelineTrack.sfx:
        return [
          for (final cue in plan.sfx)
            _at(cue.atMs, cue.endMs, pxPerMs, _label('', track.color, true)),
        ];
      case TimelineTrack.music:
        return const [];
    }
  }

  // ---------- вигляд «Кліпи» ----------

  List<Widget> _clipBlocks(
      TimelineTrack track, Project project, Map<String, List<Word>> words, double pxPerMs) {
    final blocks = <Widget>[];
    var offset = 0;
    for (final clip in project.clips) {
      if (clip.durationMs <= 0) continue;
      final selected = clip.id == session.selectedClipId;
      Widget at(int startMs, int endMs, Widget child) =>
          _at(offset + startMs, offset + endMs, pxPerMs, child);

      switch (track) {
        case TimelineTrack.video:
          blocks.add(at(
            0,
            clip.durationMs,
            GestureDetector(
              onTap: widget.onSelect == null ? null : () => widget.onSelect!(clip.id),
              child: _label(clip.name, track.color, selected, under: [
                // Вирізані паузи затемнені; назва кліпу лишається поверх.
                for (final cut in project.cutsFor(clip))
                  Positioned(
                    left: cut.startMs * pxPerMs,
                    width: max(1.0, cut.durationMs * pxPerMs),
                    top: 0,
                    bottom: 0,
                    child: ColoredBox(color: AppColors.background.withValues(alpha: 0.78)),
                  ),
              ]),
            ),
          ));
        case TimelineTrack.voice:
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
