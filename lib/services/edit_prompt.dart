import '../models/catalog.dart';
import '../models/edit_plan.dart';
import '../models/project.dart';
import '../models/script.dart';
import '../models/transcript.dart';

/// Промпт і схема відповіді для Claude. Claude отримує тільки текст:
/// розпізнані слова з таймкодами, назви й тривалості кліпів, темп і каталог.
/// Відео й звук не надсилаються.

String _sec(int ms) => (ms / 1000).toStringAsFixed(2);

String _tempoRule(Tempo tempo) => switch (tempo) {
      Tempo.calm => 'Спокійний: довгі цілісні фрази, м’які склейки, ефектів мало '
          '(не частіше ніж раз на 15 с), без тряски й спалахів.',
      Tempo.medium => 'Середній: живий ритм, ефект-акцент приблизно раз на 6–10 с '
          'на ключових словах.',
      Tempo.dynamic => 'Динамічний: щільно, без жодної зайвої секунди, акценти частіше '
          '(раз на 3–5 с), доречні тряска й спалахи на жартах і сюрпризах.',
    };

/// Фрази кліпу: рядок на фразу з номерами слів і часом.
/// Фраза обривається на паузі від 0,35 с, на кінці речення або після 12 слів.
String phrasesOf(Transcript transcript) {
  final lines = <String>[];
  final words = transcript.words;
  var first = 0;
  for (var i = 0; i < words.length; i++) {
    final last = i == words.length - 1;
    final pause = last ? 0 : words[i + 1].startMs - words[i].endMs;
    final end = RegExp(r'[.!?…]$').hasMatch(words[i].text);
    if (last || pause >= 350 || end || i - first >= 11) {
      final text = [
        for (var j = first; j <= i; j++) words[j].doubtful ? '${words[j].text}(?)' : words[j].text,
      ].join(' ');
      lines.add('w$first–w$i [${_sec(words[first].startMs)}–${_sec(words[i].endMs)}] $text');
      first = i + 1;
    }
  }
  return lines.join('\n');
}

const _scriptRule = '''
11. Є сценарій (нижче): розстав segments у порядку його сцен, а не в порядку зйомки.
    Для кожної сцени вибери найкращий дубль; слова в кліпах можуть трохи відрізнятися.
    Почни з вибраного хука, якщо його записано. Кліпи без мови став туди, де вони
    пасують за сценою (назва кліпу може підказати). Сцену, якої немає в кліпах,
    пропусти й напиши про це в notes. Текст на екрані зі сценарію — лише довідка.
''';

String _scriptText(Script script) => [
      'Сценарій «${script.title}»:',
      if (script.chosenHook != null) 'Хук: ${script.chosenHook}',
      for (final s in script.scenes)
        'Сцена ${s.number} (${s.timing}): ${s.action.replaceAll('\n', ' / ')}'
            '${s.shot.isEmpty ? '' : ' [кадр: ${s.shot}]'}'
            '${s.screenText.isEmpty ? '' : ' [на екрані: ${s.screenText}]'}',
      if (script.cta.isNotEmpty) 'Заклик наприкінці: ${script.cta}',
    ].join('\n');

String buildEditPrompt({
  required Project project,
  required Map<String, Transcript> transcripts,
  required Catalog catalog,
}) {
  final effects = catalog.of(AssetType.effect);
  final sfx = catalog.of(AssetType.sfx);
  final music = catalog.of(AssetType.music);
  String item(CatalogItem i) => '- ${i.id} — ${i.name}'
      '${i.tags.isEmpty ? '' : ' (${i.tags.join(', ')})'}'
      '${i.durationMs == null ? '' : ', типово ${_sec(i.durationMs!)} с'}';

  final clips = StringBuffer();
  for (final clip in project.clips.where((c) => c.durationMs > 0)) {
    clips.writeln('### Кліп ${clip.id} «${clip.name}», ${_sec(clip.durationMs)} с');
    final t = transcripts[clip.id];
    if (!clip.hasAudio) {
      clips.writeln('(без звуку: можна вставити як перебивку)');
    } else if (t == null || t.words.isEmpty) {
      clips.writeln('(мову не розпізнано)');
    } else {
      clips.writeln(phrasesOf(t));
    }
    clips.writeln();
  }

  final script = project.script;

  return '''
Ти — монтажер коротких вертикальних відео (TikTok, Reels, Shorts) українською.
Нижче сирі кліпи одного ролика: розпізнаний текст із часом у секундах від початку кліпу.
Рядок фрази: «w<перше>–w<останнє> [початок–кінець] текст»; w — номер слова в кліпі.
Склади план монтажу й поверни його в заданому JSON.

Правила:
1. segments — шматки кліпів у тому порядку, в якому вони підуть у ролик.
   start і end — секунди від початку кліпу; став межі між словами.
2. Якщо фразу записано кілька разів (дублі), лиши найкращий, зазвичай останній повний.
   Інші дублі внеси в dropped з короткою причиною українською.
3. Прибери фальстарти, обірвані фрази, «еее», «ммм» і службові слова до оператора
   («ще раз», «стоп», «пишемо»). Їх теж у dropped.
4. Перші 2 секунди мають зачепити глядача. Не починай з «привіт», якщо далі є сильніша фраза,
   але не ламай логіку розповіді.
5. Паузи всередині фраз програма виріже сама: не дроби через них segments.
6. fixes — тільки явні помилки розпізнавання (найпідозріліші позначені «(?)»):
   номер слова й правильне написання одним словом. Стиль мовлення не переписуй.
7. effects — тільки id з переліку ефектів, у моменти акцентів; at — секунда кліпу,
   яка лишається у відео. duration можна не міняти.
8. sfx — тільки id з переліку звуків, лише там, де звук справді допомагає
   (перехід, поява пункту, головна думка). Не частіше за ефекти. at — як в effects.
9. music — id однієї фонової мелодії під настрій ролика або "" без музики.
   Програма сама робить її тихішою, поки людина говорить.
10. notes — 1–3 речення українською: що зроблено й чому.
${script == null ? '' : _scriptRule}
Темп: ${_tempoRule(project.tempo)}

Ефекти:
${effects.isEmpty ? '(немає)' : effects.map(item).join('\n')}

Звуки:
${sfx.isEmpty ? '(немає)' : sfx.map(item).join('\n')}

Музика:
${music.isEmpty ? '(немає)' : music.map(item).join('\n')}

${script == null ? '' : '${_scriptText(script)}\n\n'}Кліпи в порядку зйомки:

$clips''';
}

/// JSON-схема відповіді. Ідентифікатори обмежені тими, що справді існують,
/// тож Claude не може вигадати кліп чи ефект.
Map<String, Object?> editSchema({
  required List<String> clipIds,
  required List<String> effectIds,
  required List<String> sfxIds,
  List<String> musicIds = const [],
}) {
  Map<String, Object?> obj(Map<String, Object?> props, List<String> required) => {
        'type': 'object',
        'properties': props,
        'required': required,
        'additionalProperties': false,
      };
  const number = {'type': 'number', 'minimum': 0};
  final clip = {'type': 'string', 'enum': clipIds};
  Map<String, Object?> cues(List<String> ids, {bool duration = false}) => ids.isEmpty
      ? {'type': 'array', 'maxItems': 0}
      : {
          'type': 'array',
          'items': obj({
            'id': {'type': 'string', 'enum': ids},
            'clip_id': clip,
            'at': number,
            if (duration) 'duration': number,
          }, ['id', 'clip_id', 'at']),
        };

  return obj({
    'segments': {
      'type': 'array',
      'minItems': 1,
      'items': obj({'clip_id': clip, 'start': number, 'end': number}, ['clip_id', 'start', 'end']),
    },
    'dropped': {
      'type': 'array',
      'items': obj({'clip_id': clip, 'start': number, 'end': number, 'reason': {'type': 'string'}},
          ['clip_id', 'start', 'end', 'reason']),
    },
    'fixes': {
      'type': 'array',
      'items': obj({
        'clip_id': clip,
        'word': {'type': 'integer', 'minimum': 0},
        'text': {'type': 'string'},
      }, ['clip_id', 'word', 'text']),
    },
    'effects': cues(effectIds, duration: true),
    'sfx': cues(sfxIds),
    'music': {'type': 'string', 'enum': ['', ...musicIds]},
    'notes': {'type': 'string'},
  }, ['segments', 'dropped', 'fixes', 'effects', 'sfx', 'music', 'notes']);
}
