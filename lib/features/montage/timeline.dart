import 'dart:math';

import 'package:flutter/material.dart';

import '../../models/project.dart';
import '../../models/timeline_track.dart';
import '../../theme/app_colors.dart';
import '../../widgets/panel.dart';

/// Таймлайн з доріжками. Поки показує кліпи підряд; план монтажу з'явиться на кроці 4.
class Timeline extends StatelessWidget {
  const Timeline({super.key, this.clips = const [], this.selectedClipId, this.onSelect});

  static const _labelWidth = 130.0;
  static const _rowHeight = 28.0;
  static const _gap = 4.0;
  static const _rulerHeight = 24.0;
  static const height =
      _rulerHeight + (_rowHeight + _gap) * 6 + 26; // 6 доріжок, відступи й рамка панелі

  final List<Clip> clips;
  final String? selectedClipId;
  final ValueChanged<String>? onSelect;

  @override
  Widget build(BuildContext context) {
    final totalMs = max(30000, clips.fold<int>(0, (sum, c) => sum + c.durationMs));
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
                    SizedBox(height: _rulerHeight, child: _Ruler(totalMs: totalMs, pxPerMs: pxPerMs)),
                    for (final track in TimelineTrack.values)
                      Container(
                        height: _rowHeight,
                        margin: const EdgeInsets.only(top: _gap),
                        decoration: BoxDecoration(
                          color: AppColors.background,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Stack(children: _blocks(track, pxPerMs)),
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

  List<Widget> _blocks(TimelineTrack track, double pxPerMs) {
    final showsClips = track == TimelineTrack.video || track == TimelineTrack.voice;
    if (!showsClips) return const [];
    final blocks = <Widget>[];
    var startMs = 0;
    for (final clip in clips) {
      final visible = track == TimelineTrack.video || clip.hasAudio;
      if (visible && clip.durationMs > 0) {
        final selected = clip.id == selectedClipId;
        blocks.add(Positioned(
          left: startMs * pxPerMs,
          width: max(2, clip.durationMs * pxPerMs - 2),
          top: 2,
          bottom: 2,
          child: GestureDetector(
            onTap: onSelect == null ? null : () => onSelect!(clip.id),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              alignment: Alignment.centerLeft,
              decoration: BoxDecoration(
                color: track.color.withValues(alpha: selected ? 0.35 : 0.18),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: track.color.withValues(alpha: selected ? 1 : 0.5)),
              ),
              child: track == TimelineTrack.video
                  ? Text(clip.name,
                      maxLines: 1,
                      overflow: TextOverflow.clip,
                      style: const TextStyle(fontSize: 11, color: AppColors.text))
                  : null,
            ),
          ),
        ));
      }
      startMs += clip.durationMs;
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
