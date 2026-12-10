import 'dart:math';

import '../models/catalog.dart';
import '../models/edit_plan.dart';
import '../models/project.dart';
import '../models/transcript.dart';

/// План неможливо зібрати (наприклад, Claude не лишив жодного шматка).
class PlanException implements Exception {
  const PlanException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// План без Claude: усі кліпи підряд, паузи виріже [buildPlan].
EditDecisions autoDecisions(Project project) => EditDecisions(
      segments: [
        for (final clip in project.clips)
          if (clip.durationMs > 0) SourceRange(clip.id, 0, clip.durationMs),
      ],
      notes: 'План без Claude: усі кліпи підряд у порядку списку, паузи вирізані.',
    );

/// Короткі шматки після вирізання пауз не варті склейки.
const _minPieceMs = 150;

/// Збирає повний план з рішень: перевіряє їх, ставить межі між словами,
/// вирізає паузи, переносить слова й ефекти на час фінального відео.
EditPlan buildPlan({
  required Project project,
  required PlanSource source,
  required Map<String, Transcript> transcripts,
  required Catalog catalog,
}) {
  final decisions = source.decisions;
  final warnings = <String>[];
  final clips = {for (final c in project.clips) if (c.durationMs > 0) c.id: c};
  String clipName(String id) => clips[id]?.name ?? id;

  // Слова з виправленнями.
  final words = {for (final e in transcripts.entries) e.key: [...e.value.words]};
  for (final fix in decisions.fixes) {
    final list = words[fix.clipId];
    final text = fix.text.trim();
    if (list == null || fix.word < 0 || fix.word >= list.length || text.isEmpty) {
      warnings.add('Пропущено виправлення слова №${fix.word} у кліпі ${clipName(fix.clipId)}');
      continue;
    }
    final w = list[fix.word];
    list[fix.word] = Word(text, w.startMs, w.endMs, 1);
  }

  // 1. Шматки від Claude: перевірка, межі між словами, запас тиші.
  final pad = project.pausePadMs;
  final ranges = <SourceRange>[];
  for (final s in decisions.segments) {
    final clip = clips[s.clipId];
    if (clip == null) {
      warnings.add('Пропущено шматок невідомого кліпу «${s.clipId}»');
      continue;
    }
    var start = s.startMs.clamp(0, clip.durationMs).toInt();
    var end = s.endMs.clamp(0, clip.durationMs).toInt();
    // Не різати слово навпіл: межа в першій половині слова — до слова,
    // у другій — після нього (кінець слова тягнеться до наступного, там тиша).
    for (final w in words[clip.id] ?? const <Word>[]) {
      final middle = (w.startMs + w.endMs) ~/ 2;
      if (w.startMs < start && start < w.endMs) start = start <= middle ? w.startMs : w.endMs;
      if (w.startMs < end && end < w.endMs) end = end <= middle ? w.startMs : w.endMs;
    }
    start = max(0, start - pad);
    end = min(clip.durationMs, end + pad);
    if (end - start < 200) {
      warnings.add('Пропущено надто короткий шматок кліпу «${clip.name}»');
      continue;
    }
    ranges.add(SourceRange(clip.id, start, end));
  }
  if (ranges.isEmpty) throw const PlanException('У плані немає жодного шматка відео');

  // 2. Вирізання пауз усередині шматків.
  final segments = <PlanSegment>[];
  var out = 0;
  for (final r in ranges) {
    final keep = keepRanges(clips[r.clipId]!.durationMs, project.cutsFor(clips[r.clipId]!));
    for (final k in keep) {
      final start = max(k.startMs, r.startMs);
      final end = min(k.endMs, r.endMs);
      if (end - start < _minPieceMs) continue;
      segments.add(PlanSegment(
          clipId: r.clipId, sourceStartMs: start, sourceEndMs: end, outStartMs: out));
      out += end - start;
    }
  }
  if (segments.isEmpty) throw const PlanException('Після вирізання пауз нічого не лишилось');

  // 3. Субтитри на часі фінального відео.
  final subtitles = <SubtitleWord>[];
  final perLine = source.tempo.wordsPerLine;
  for (final seg in segments) {
    final segWords = [
      for (final w in words[seg.clipId] ?? const <Word>[])
        if (seg.toOutput((w.startMs + w.endMs) ~/ 2) != null) w,
    ];
    var inLine = 0;
    for (var i = 0; i < segWords.length; i++) {
      final w = segWords[i];
      final int start = seg.outStartMs + max<int>(w.startMs, seg.sourceStartMs) - seg.sourceStartMs;
      final int end = seg.outStartMs + min<int>(w.endMs, seg.sourceEndMs) - seg.sourceStartMs;
      inLine++;
      final last = i == segWords.length - 1;
      final sentenceEnd = RegExp(r'[.!?…]$').hasMatch(w.text);
      final gap = last ? 0 : segWords[i + 1].startMs - w.endMs;
      final breakAfter = last || sentenceEnd || inLine >= perLine || gap >= 400;
      subtitles.add(SubtitleWord(w.text, start, max(end, start + 40), lineBreakAfter: breakAfter));
      if (breakAfter) inLine = 0;
    }
  }

  // 4. Ефекти й звуки.
  final duration = out;
  List<PlacedCue> place(List<SourceCue> cues, AssetType type, String what) {
    final placed = <PlacedCue>[];
    for (final (index, cue) in cues.indexed) {
      final item = catalog.byId(cue.id);
      if (item == null || item.type != type) {
        warnings.add('Пропущено $what «${cue.id}»: його немає в каталозі');
        continue;
      }
      if (!clips.containsKey(cue.clipId)) {
        warnings.add('Пропущено $what «${item.name}»: невідомий кліп');
        continue;
      }
      final at = segments
          .where((s) => s.clipId == cue.clipId)
          .map((s) => s.toOutput(cue.atMs))
          .nonNulls
          .firstOrNull;
      if (at == null) {
        warnings.add('Пропущено $what «${item.name}»: момент вирізано з відео');
        continue;
      }
      final length = cue.durationMs ?? item.durationMs ?? 500;
      placed.add(PlacedCue(item.id, at, max(40, min(length, duration - at)), index));
    }
    return placed..sort((a, b) => a.atMs.compareTo(b.atMs));
  }

  var music = decisions.music;
  if (music != null && catalog.byId(music)?.type != AssetType.music) {
    warnings.add('Пропущено музику «$music»: її немає в каталозі');
    music = null;
  }

  return EditPlan(
    source: source,
    music: music,
    segments: segments,
    subtitles: subtitles,
    effects: place(decisions.effects, AssetType.effect, 'ефект'),
    sfx: place(decisions.sfx, AssetType.sfx, 'звук'),
    dropped: [
      for (final d in decisions.dropped)
        if (clips.containsKey(d.clipId) && d.endMs > d.startMs) d,
    ],
    warnings: warnings,
  );
}

/// Чому план міг застаріти відносно проєкту.
List<String> planNotices(PlanSource source, Project project) => [
      if (project.clips.any((c) => c.durationMs > 0 && !source.clipIds.contains(c.id)))
        'Додано кліпи, яких немає в плані. Зробіть план ще раз.',
      if (source.byClaude && source.tempo != project.tempo)
        'Темп змінено після плану: паузи вже нові, а дублі й ефекти Claude обирав '
            'для темпу «${source.tempo.label}». Попросіть Claude ще раз.',
    ];
