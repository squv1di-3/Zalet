import '../models/edit_plan.dart';

/// Рядки субтитрів із часом: «12.4 слова рядка».
String timedLines(EditPlan plan) {
  final lines = <String>[];
  final words = <String>[];
  int? start;
  void flush() {
    if (start != null) lines.add('${(start! / 1000).toStringAsFixed(1)} ${words.join(' ')}');
    words.clear();
    start = null;
  }

  for (final w in plan.subtitles) {
    start ??= w.startMs;
    words.add(w.text);
    if (w.lineBreakAfter) flush();
  }
  flush();
  return lines.join('\n');
}

String buildTeaserPrompt(EditPlan plan) => '''
Вибери найкращі 3 секунди короткого відео для тизера в сторіс: момент, після якого
найбільше хочеться подивитися все, але який не видає розв'язку.

Довжина відео: ${(plan.durationMs / 1000).toStringAsFixed(1)} с.
Що звучить (секунда початку і слова):
${timedLines(plan).isEmpty ? '(мову не розпізнано)' : timedLines(plan)}

Поверни start_sec — з якої секунди почати тизер, і reason — одним реченням чому.
''';

Map<String, Object?> teaserSchema() => {
  'type': 'object',
  'properties': {
    'start_sec': {'type': 'number'},
    'reason': {'type': 'string'},
  },
  'required': ['start_sec', 'reason'],
  'additionalProperties': false,
};
