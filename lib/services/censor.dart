import '../models/edit_plan.dart';

/// Матюк на фінальному відео.
class CensorHit {
  const CensorHit(this.text, this.startMs, this.endMs);

  final String text;
  final int startMs;
  final int endMs;
}

/// Слова зі списку: без коментарів і порожніх рядків.
List<RegExp> parseWordList(String text) => [
  for (final line in text.split('\n').map((l) => l.trim().toLowerCase()))
    if (line.isNotEmpty && !line.startsWith('#') && line.replaceAll('*', '').isNotEmpty)
      RegExp('^${line.split('*').map(RegExp.escape).join('.*')}\$'),
];

String _bare(String word) =>
    word.toLowerCase().replaceAll(RegExp(r"[^\p{L}\p{N}'’]+", unicode: true), '');

bool isProfane(String word, List<RegExp> list) {
  final bare = _bare(word);
  return bare.isNotEmpty && list.any((r) => r.hasMatch(bare));
}

/// Матюки в субтитрах плану, тобто в тому, що розпізнав whisper.
List<CensorHit> findProfanity(EditPlan plan, List<RegExp> list) => [
  for (final w in plan.subtitles)
    if (isProfane(w.text, list)) CensorHit(w.text, w.startMs, w.endMs),
];

/// «слово» → «с****».
String maskWord(String word) {
  var first = true;
  return word.replaceAllMapped(RegExp(r'\p{L}', unicode: true), (m) {
    if (!first) return '*';
    first = false;
    return m[0]!;
  });
}

/// План, у субтитрах якого запікані слова замасковані.
EditPlan maskPlan(EditPlan plan, List<CensorHit> hits) {
  if (hits.isEmpty) return plan;
  final starts = {for (final h in hits) h.startMs};
  return EditPlan(
    source: plan.source,
    segments: plan.segments,
    subtitles: [
      for (final w in plan.subtitles)
        starts.contains(w.startMs)
            ? SubtitleWord(maskWord(w.text), w.startMs, w.endMs, lineBreakAfter: w.lineBreakAfter)
            : w,
    ],
    style: plan.style,
    effects: plan.effects,
    sfx: plan.sfx,
    music: plan.music,
    dropped: plan.dropped,
    warnings: plan.warnings,
  );
}
