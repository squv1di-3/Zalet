/// Три варіанти тексту для обкладинки.
String buildCoverPrompt({
  required String title,
  required String spoken,
  required String bible,
  List<String> previous = const [],
}) => '''
Придумай текст для обкладинки короткого вертикального відео українською.

Назва проєкту: $title
Що звучить у ролику:
${spoken.trim().isEmpty ? '(мову не розпізнано)' : spoken.trim()}

Біблія каналу (стиль):
${bible.isEmpty ? '(порожня)' : bible}

Поверни texts — рівно 3 різні варіанти: 2–5 слів, ВЕЛИКИМИ ЛІТЕРАМИ, без емодзі
й хештегів. Має читатися за мить і викликати цікавість, але не обіцяти того,
чого немає в ролику.
${previous.isEmpty ? '' : 'Не повторюй уже запропоноване: ${previous.join('; ')}'}
''';

Map<String, Object?> coverSchema() => {
  'type': 'object',
  'properties': {
    'texts': {
      'type': 'array',
      'minItems': 3,
      'maxItems': 3,
      'items': {'type': 'string'},
    },
  },
  'required': ['texts'],
  'additionalProperties': false,
};
