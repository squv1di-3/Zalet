import 'package:flutter/material.dart';

import '../../models/timeline_track.dart';
import '../../theme/app_colors.dart';
import '../../widgets/panel.dart';

/// Таймлайн з доріжками. Поки порожній: кліпи й субтитри з'являться на наступних кроках.
class Timeline extends StatelessWidget {
  const Timeline({super.key, this.duration = const Duration(seconds: 30)});

  static const _labelWidth = 130.0;
  static const _rowHeight = 28.0;
  static const _gap = 4.0;
  static const _rulerHeight = 24.0;
  static const height =
      _rulerHeight + (_rowHeight + _gap) * 6 + 26; // 6 доріжок, відступи й рамка панелі

  final Duration duration;

  @override
  Widget build(BuildContext context) {
    return Panel(
      padding: const EdgeInsets.all(12),
      child: Column(
        children: [
          SizedBox(
            height: _rulerHeight,
            child: Row(
              children: [
                const SizedBox(
                  width: _labelWidth,
                  child: Text('Таймлайн',
                      style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                ),
                Expanded(child: _Ruler(duration: duration)),
              ],
            ),
          ),
          for (final track in TimelineTrack.values)
            Padding(
              padding: const EdgeInsets.only(top: _gap),
              child: SizedBox(
                height: _rowHeight,
                child: Row(
                  children: [
                    SizedBox(
                      width: _labelWidth,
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
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          color: AppColors.background,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: AppColors.border),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Ruler extends StatelessWidget {
  const _Ruler({required this.duration});

  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final seconds = duration.inSeconds;
    const step = 5;
    final marks = [for (var s = 0; s < seconds; s += step) s];
    return Row(
      children: [
        for (final s in marks)
          Expanded(
            child: Container(
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.only(left: 4),
              decoration: const BoxDecoration(
                border: Border(left: BorderSide(color: AppColors.border)),
              ),
              child: Text(
                '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}',
                style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
              ),
            ),
          ),
      ],
    );
  }
}
