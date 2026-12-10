import 'dart:math';

import '../models/moment.dart';
import '../models/transcript.dart';
import 'edit_prompt.dart';

/// Довші записи надсилаються Claude частинами такої тривалості.
const kPartMs = 90 * 60 * 1000;

/// Скільки моментів щонайбільше показуємо.
const kMaxMoments = 10;

/// Ділить текст на частини по [kPartMs]. Короткий «хвіст» не відрізається окремо.
List<Transcript> splitForClaude(Transcript transcript, int durationMs) {
  if (durationMs <= kPartMs * 1.15) return [transcript];
  final count = (durationMs / kPartMs).ceil();
  final size = (durationMs / count).ceil();
  return [
    for (var i = 0; i < count; i++)
      Transcript(
        language: transcript.language,
        words: [
          for (final w in transcript.words)
            if (w.startMs >= i * size && w.startMs < (i + 1) * size) w,
        ],
      ),
  ].where((t) => t.words.isNotEmpty).toList();
}

/// Фрази з часом, без номерів слів.
String _phrases(Transcript part) =>
    phrasesOf(part).replaceAll(RegExp(r'^w\d+–w\d+ ', multiLine: true), '');

String buildMomentsPrompt(Transcript part, {int index = 1, int count = 1}) {
  final which = count == 1 ? '' : ' Це частина $index з $count.';
  return '''
Ти — редактор коротких вертикальних відео (TikTok, Reels, Shorts) українською.
Нижче розпізнаний текст довгого запису.$which Рядок: «[початок–кінець, секунди] фраза».
Вибери від 5 до $kMaxMoments найкращих моментів, кожен з яких стане окремим роликом.
Якщо гідних менше, поверни менше: слабкі моменти не потрібні.

Вимоги до моменту:
- 15–90 секунд;
- зрозумілий без решти запису;
- починається з фрази, що чіпляє, і закінчується завершеною думкою чи жартом;
- моменти не перетинаються.

Для кожного: start і end — секунди від початку запису, на межах фраз;
title — коротка назва українською; why — 1–2 речення, чому це спрацює;
score — оцінка від 1 до 10.

Текст:
${_phrases(part)}
''';
}

Map<String, Object?> momentsSchema() {
  Map<String, Object?> obj(Map<String, Object?> props) => {
    'type': 'object',
    'properties': props,
    'required': props.keys.toList(),
    'additionalProperties': false,
  };
  const number = {'type': 'number', 'minimum': 0};
  return obj({
    'moments': {
      'type': 'array',
      'items': obj({
        'start': number,
        'end': number,
        'title': {'type': 'string'},
        'why': {'type': 'string'},
        'score': {'type': 'integer', 'minimum': 1, 'maximum': 10},
      }),
    },
  });
}

/// Приводить відповіді Claude до ладу: межі по словах, без перетинів,
/// найкращі [kMaxMoments], у порядку запису.
List<Moment> tidyMoments(List<Moment> raw, Transcript transcript, int durationMs) {
  final words = transcript.words;
  final fitted = <Moment>[];
  for (final m in raw) {
    // Слова, що почалися всередині моменту (з невеликим допуском на округлення).
    final inside = words.where((w) => w.startMs >= m.startMs - 400 && w.startMs < m.endMs).toList();
    if (inside.isEmpty) continue;
    final start = max(0, inside.first.startMs - 200);
    final end = min(durationMs, inside.last.endMs + 300);
    if (end - start < 3000) continue;
    fitted.add(m.copyWith(startMs: start, endMs: end));
  }
  fitted.sort((a, b) => b.score.compareTo(a.score));
  final chosen = <Moment>[];
  for (final m in fitted) {
    // Спільні пів секунди на стику — не перетин.
    final clash = chosen.any(
      (c) => min(c.endMs, m.endMs) - max(c.startMs, m.startMs) > 600,
    );
    if (!clash) chosen.add(m);
    if (chosen.length == kMaxMoments) break;
  }
  return chosen..sort((a, b) => a.startMs.compareTo(b.startMs));
}

/// Текст і паузи фрагмента [startMs]–[endMs] з відліком від його початку.
Transcript sliceTranscript(Transcript transcript, int startMs, int endMs) => Transcript(
  language: transcript.language,
  words: [
    for (final w in transcript.words)
      if (w.startMs >= startMs && w.startMs < endMs)
        Word(w.text, w.startMs - startMs, min(w.endMs, endMs) - startMs, w.probability),
  ],
);

List<TimeRange> sliceRanges(List<TimeRange> ranges, int startMs, int endMs) => [
  for (final r in ranges)
    if (r.endMs > startMs && r.startMs < endMs)
      TimeRange(max(r.startMs, startMs) - startMs, min(r.endMs, endMs) - startMs),
];
