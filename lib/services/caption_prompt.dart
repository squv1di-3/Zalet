import '../models/publication.dart';

/// Claude бачить тільки текст: що сказано у відео, назву й біблію каналу.
String buildCaptionPrompt({
  required String title,
  required String spoken,
  required int durationSec,
  required String bible,
  required List<String> permanentTags,
  String? hook,
}) => '''
Ти — SMM-редактор українського каналу коротких відео. Напиши тексти для публікації ролика.

Назва проєкту: $title
Тривалість: $durationSec с
${hook == null ? '' : 'Хук: $hook\n'}
Що звучить у ролику:
${spoken.trim().isEmpty ? '(мову не розпізнано)' : spoken.trim()}

Біблія каналу (стиль):
${bible.isEmpty ? '(порожня)' : bible}

Що повернути:
- captions: три настрої — funny (смішний), intrigue (інтригуючий), short (короткий).
  Для кожного три версії без хештегів, українською:
  tiktok — 1–2 жваві речення, до 150 символів;
  reels — трохи довше, 2–4 речення із закликом прокоментувати чи зберегти, до 400 символів;
  shorts — це назва ролика на YouTube, до ${PublishPlatform.shorts.limit - 20} символів.
  У настрої short усі версії дуже короткі.
  Не обіцяй того, чого немає в ролику.
- hashtags: 3–6 хештегів саме під це відео, без пробілів. Не повторюй постійні:
  ${permanentTags.isEmpty ? '(постійних немає)' : permanentTags.join(' ')}
''';

Map<String, Object?> captionSchema() {
  Map<String, Object?> obj(Map<String, Object?> props) => {
    'type': 'object',
    'properties': props,
    'required': props.keys.toList(),
    'additionalProperties': false,
  };
  const text = {'type': 'string'};
  final platforms = obj({for (final p in PublishPlatform.values) p.name: text});
  return obj({
    'captions': obj({for (final s in CaptionStyle.values) s.name: platforms}),
    'hashtags': {'type': 'array', 'minItems': 3, 'maxItems': 6, 'items': text},
  });
}
