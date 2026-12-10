import 'dart:math';

import '../models/edit_plan.dart';

/// Ручні правки плану. Усі вони міняють рішення ([EditDecisions]), а повний
/// план потім збирається заново, тож субтитри й ефекти зсуваються самі.

/// Залишки, коротші за це, після вирізання шматка не лишаються.
const _minRestMs = 300;

/// Прибирає з відео шматок [piece] і записує його у викинуті.
EditDecisions removeSegment(EditDecisions d, PlanSegment piece) {
  final kept = <SourceRange>[];
  for (final s in d.segments) {
    final overlaps = s.clipId == piece.clipId &&
        s.startMs < piece.sourceEndMs &&
        s.endMs > piece.sourceStartMs;
    if (!overlaps) {
      kept.add(s);
      continue;
    }
    final before = min(s.endMs, piece.sourceStartMs);
    final after = max(s.startMs, piece.sourceEndMs);
    if (before - s.startMs >= _minRestMs) kept.add(SourceRange(s.clipId, s.startMs, before));
    if (s.endMs - after >= _minRestMs) kept.add(SourceRange(s.clipId, after, s.endMs));
  }
  return d.copyWith(
    segments: kept,
    dropped: [
      ...d.dropped,
      SourceRange(piece.clipId, piece.sourceStartMs, piece.sourceEndMs, 'Прибрано вручну'),
    ],
  );
}

List<SourceCue> _without(List<SourceCue> cues, int index) => [
      for (final (i, cue) in cues.indexed)
        if (i != index) cue,
    ];

EditDecisions removeEffect(EditDecisions d, int index) =>
    d.copyWith(effects: _without(d.effects, index));

EditDecisions removeSfx(EditDecisions d, int index) => d.copyWith(sfx: _without(d.sfx, index));

EditDecisions addEffect(EditDecisions d, SourceCue cue) => d.copyWith(effects: [...d.effects, cue]);

EditDecisions addSfx(EditDecisions d, SourceCue cue) => d.copyWith(sfx: [...d.sfx, cue]);

EditDecisions setMusic(EditDecisions d, String? id) => d.copyWith(music: () => id);

/// Момент фінального відео → кліп і час в оригіналі.
({String clipId, int ms})? sourceMoment(EditPlan plan, int outMs) {
  for (final s in plan.segments) {
    if (outMs >= s.outStartMs && outMs < s.outEndMs) {
      return (clipId: s.clipId, ms: s.sourceStartMs + outMs - s.outStartMs);
    }
  }
  return null;
}

/// Час оригіналу → момент фінального відео (null, якщо його вирізано).
int? outputMoment(EditPlan plan, String clipId, int sourceMs) {
  for (final s in plan.segments) {
    if (s.clipId != clipId) continue;
    final out = s.toOutput(sourceMs);
    if (out != null) return out;
  }
  return null;
}
