import '../models/idea.dart';

/// Промпт сценарію. [template] — редагований файл формату, [bible] — біблія каналу.
/// Структуру відповіді задає програма, тож редагуванням файлів її не зламати.
String buildScriptPrompt({required Idea idea, required String template, required String bible}) {
  final people = idea.people >= kIdeaPeople.last ? '${kIdeaPeople.last} або більше' : '${idea.people}';
  return '''
Ти — сценарист коротких вертикальних відео (TikTok, Reels, Shorts) українською мовою.
Напиши сценарій, який реально зняти телефоном з указаною кількістю людей у вказаному місці.

Ідея: ${idea.text.trim()}
Формат: ${idea.format.label}
Тон: ${idea.tone.label}
Тривалість: ${idea.durationSec} с
Людей у кадрі: $people
Локація: ${idea.location.trim().isEmpty ? 'на твій вибір, але проста' : idea.location.trim()}

## Вимоги формату
$template

## Біблія каналу (персонажі, фрази, стиль; дотримуйся її)
${bible.isEmpty ? '(порожня)' : bible}

## Що повернути
- title — коротка назва ролика.
- hooks — рівно 3 різні варіанти хука на перші 0–2 секунди (фраза або дія).
- scenes — сцени по порядку. start і end — секунди від початку ролика, без пропусків;
  остання сцена закінчується приблизно на ${idea.durationSec} с.
  shot — план зйомки (крупність, кут, рух камери);
  action — репліки й дія, репліки у форматі «ХТО: слова»;
  screen_text — текст на екрані або "";
  ai_prompt — промпт англійською для AI-генератора відео цієї сцени (вертикальний кадр 9:16).
- cta — коротка фраза-заклик наприкінці.
''';
}

/// JSON-схема відповіді.
Map<String, Object?> scriptSchema() {
  Map<String, Object?> obj(Map<String, Object?> props) => {
    'type': 'object',
    'properties': props,
    'required': props.keys.toList(),
    'additionalProperties': false,
  };
  const text = {'type': 'string'};
  const number = {'type': 'number', 'minimum': 0};
  return obj({
    'title': text,
    'hooks': {'type': 'array', 'minItems': 3, 'maxItems': 3, 'items': text},
    'scenes': {
      'type': 'array',
      'minItems': 1,
      'items': obj({
        'start': number,
        'end': number,
        'shot': text,
        'action': text,
        'screen_text': text,
        'ai_prompt': text,
      }),
    },
    'cta': text,
  });
}
