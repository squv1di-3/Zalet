/// План монтажу.
///
/// Claude повертає тільки рішення ([EditDecisions]): які шматки кліпів лишити,
/// які дублі викинути, виправлення слів, ефекти й звуки з каталогу.
/// Повний план ([EditPlan]) з вирізаними паузами, субтитрами й часом на
/// фінальному відео програма будує сама (див. `plan_builder.dart`).
library;

/// Темп монтажу.
enum Tempo {
  calm('Спокійний', minPauseMs: 800, padMs: 150, wordsPerLine: 4),
  medium('Середній', minPauseMs: 500, padMs: 100, wordsPerLine: 3),
  dynamic('Динамічний', minPauseMs: 300, padMs: 60, wordsPerLine: 2);

  const Tempo(this.label,
      {required this.minPauseMs, required this.padMs, required this.wordsPerLine});

  final String label;

  /// Паузи від цієї довжини вирізаються.
  final int minPauseMs;

  /// Скільки тиші лишати біля мови.
  final int padMs;

  /// Слів у рядку субтитрів.
  final int wordsPerLine;

  static Tempo parse(Object? name) => Tempo.values.asNameMap()[name] ?? Tempo.medium;
}

int _ms(Object? seconds) => seconds is num ? (seconds * 1000).round() : 0;
double _s(int ms) => ms / 1000;

/// Шматок кліпу; час у мілісекундах від початку оригіналу.
class SourceRange {
  const SourceRange(this.clipId, this.startMs, this.endMs, [this.reason]);

  final String clipId;
  final int startMs;
  final int endMs;

  /// Чому викинуто (для викинутих дублів).
  final String? reason;

  int get durationMs => endMs - startMs;

  Map<String, Object?> toJson() => {
        'clip_id': clipId,
        'start': _s(startMs),
        'end': _s(endMs),
        'reason': ?reason,
      };

  static SourceRange fromJson(Map<String, Object?> json) => SourceRange(
        '${json['clip_id'] ?? ''}',
        _ms(json['start']),
        _ms(json['end']),
        json['reason'] as String?,
      );

  @override
  String toString() => '$clipId[$startMs–$endMs]';
}

/// Виправлення розпізнаного слова: номер слова в тексті кліпу.
class WordFix {
  const WordFix(this.clipId, this.word, this.text);

  final String clipId;
  final int word;
  final String text;

  Map<String, Object?> toJson() => {'clip_id': clipId, 'word': word, 'text': text};

  static WordFix fromJson(Map<String, Object?> json) => WordFix(
      '${json['clip_id'] ?? ''}', (json['word'] as num?)?.toInt() ?? -1, '${json['text'] ?? ''}');
}

/// Ефект або звук у момент кліпу (час оригіналу).
class SourceCue {
  const SourceCue(this.id, this.clipId, this.atMs, [this.durationMs]);

  final String id;
  final String clipId;
  final int atMs;
  final int? durationMs;

  Map<String, Object?> toJson() => {
        'id': id,
        'clip_id': clipId,
        'at': _s(atMs),
        if (durationMs != null) 'duration': _s(durationMs!),
      };

  static SourceCue fromJson(Map<String, Object?> json) => SourceCue(
        '${json['id'] ?? ''}',
        '${json['clip_id'] ?? ''}',
        _ms(json['at']),
        json['duration'] is num ? _ms(json['duration']) : null,
      );
}

/// Що вирішив Claude (або «без Claude»). Зберігається як є в `edit_plan.json`,
/// щоб план можна було перебудувати без нового запиту.
class EditDecisions {
  const EditDecisions({
    required this.segments,
    this.dropped = const [],
    this.fixes = const [],
    this.effects = const [],
    this.sfx = const [],
    this.music,
    this.notes = '',
  });

  factory EditDecisions.fromJson(Map<String, Object?> json) {
    List<Map<String, Object?>> list(String key) =>
        [for (final e in (json[key] as List? ?? const [])) if (e is Map<String, Object?>) e];
    return EditDecisions(
      segments: [for (final e in list('segments')) SourceRange.fromJson(e)],
      dropped: [for (final e in list('dropped')) SourceRange.fromJson(e)],
      fixes: [for (final e in list('fixes')) WordFix.fromJson(e)],
      effects: [for (final e in list('effects')) SourceCue.fromJson(e)],
      sfx: [for (final e in list('sfx')) SourceCue.fromJson(e)],
      music: switch (json['music']) {
        final String id when id.isNotEmpty => id,
        _ => null,
      },
      notes: '${json['notes'] ?? ''}',
    );
  }

  final List<SourceRange> segments;
  final List<SourceRange> dropped;
  final List<WordFix> fixes;
  final List<SourceCue> effects;
  final List<SourceCue> sfx;

  /// Id фонової музики з каталогу; null — без музики.
  final String? music;
  final String notes;

  EditDecisions copyWith({
    List<SourceRange>? segments,
    List<SourceRange>? dropped,
    List<SourceCue>? effects,
    List<SourceCue>? sfx,
    String? Function()? music,
  }) => EditDecisions(
        segments: segments ?? this.segments,
        dropped: dropped ?? this.dropped,
        fixes: fixes,
        effects: effects ?? this.effects,
        sfx: sfx ?? this.sfx,
        music: music == null ? this.music : music(),
        notes: notes,
      );

  Map<String, Object?> toJson() => {
        'segments': [for (final s in segments) s.toJson()],
        'dropped': [for (final s in dropped) s.toJson()],
        'fixes': [for (final f in fixes) f.toJson()],
        'effects': [for (final e in effects) e.toJson()],
        'sfx': [for (final e in sfx) e.toJson()],
        'music': music ?? '',
        'notes': notes,
      };
}

/// Звідки план: хто вирішував, коли, з яким темпом.
class PlanSource {
  const PlanSource({
    required this.decisions,
    required this.tempo,
    required this.createdAt,
    this.byClaude = false,
    this.model,
    this.clipIds = const [],
  });

  factory PlanSource.fromJson(Map<String, Object?> json) => PlanSource(
        decisions: EditDecisions.fromJson(
            json['decisions'] is Map<String, Object?> ? json['decisions'] as Map<String, Object?> : const {}),
        tempo: Tempo.parse(json['tempo']),
        createdAt: DateTime.tryParse('${json['createdAt']}') ?? DateTime.now(),
        byClaude: json['byClaude'] as bool? ?? false,
        model: json['model'] as String?,
        clipIds: [for (final id in (json['clipIds'] as List? ?? const [])) '$id'],
      );

  static const formatVersion = 1;

  PlanSource withDecisions(EditDecisions decisions) => PlanSource(
        decisions: decisions,
        tempo: tempo,
        createdAt: createdAt,
        byClaude: byClaude,
        model: model,
        clipIds: clipIds,
      );

  final EditDecisions decisions;

  /// Темп, з яким питали Claude: від нього залежать ефекти й вибір дублів.
  final Tempo tempo;
  final DateTime createdAt;
  final bool byClaude;
  final String? model;

  /// Кліпи проєкту на момент плану: нові кліпи після цього Claude не бачив.
  final List<String> clipIds;

  Map<String, Object?> toJson() => {
        'version': formatVersion,
        'tempo': tempo.name,
        'createdAt': createdAt.toIso8601String(),
        'byClaude': byClaude,
        'model': model,
        'clipIds': clipIds,
        'decisions': decisions.toJson(),
      };
}

// ---------- готовий план ----------

/// Шматок кліпу на фінальному відео.
class PlanSegment {
  const PlanSegment({
    required this.clipId,
    required this.sourceStartMs,
    required this.sourceEndMs,
    required this.outStartMs,
  });

  final String clipId;
  final int sourceStartMs;
  final int sourceEndMs;

  /// Де шматок починається на фінальному відео.
  final int outStartMs;

  int get durationMs => sourceEndMs - sourceStartMs;
  int get outEndMs => outStartMs + durationMs;

  /// Час оригіналу → час фінального відео, якщо момент потрапляє в шматок.
  int? toOutput(int sourceMs) => sourceMs >= sourceStartMs && sourceMs < sourceEndMs
      ? outStartMs + sourceMs - sourceStartMs
      : null;

  Map<String, Object?> toJson() => {
        'clip_id': clipId,
        'start': _s(sourceStartMs),
        'end': _s(sourceEndMs),
        'out': _s(outStartMs),
      };
}

/// Слово субтитрів на фінальному відео.
class SubtitleWord {
  const SubtitleWord(this.text, this.startMs, this.endMs, {this.lineBreakAfter = false});

  final String text;
  final int startMs;
  final int endMs;

  /// Після цього слова починається новий рядок субтитрів.
  final bool lineBreakAfter;

  Map<String, Object?> toJson() =>
      {'text': text, 'start': _s(startMs), 'end': _s(endMs), if (lineBreakAfter) 'br': true};
}

/// Як виглядають субтитри. Кольори — #RRGGBB.
class SubtitleStyle {
  const SubtitleStyle({
    this.fontId = 'font_unbounded',
    this.sizePx = 78,
    this.color = '#FFFFFF',
    this.highlight = '#C6F432',
    this.outline = '#0B0B0E',
    this.outlinePx = 6,
    this.bottomPercent = 28,
    this.uppercase = false,
  });

  final String fontId;

  /// Розмір шрифту на кадрі 1080×1920.
  final int sizePx;
  final String color;

  /// Колір слова, яке звучить зараз.
  final String highlight;
  final String outline;
  final int outlinePx;

  /// Відступ рядка від низу кадру, у відсотках висоти.
  final int bottomPercent;
  final bool uppercase;

  Map<String, Object?> toJson() => {
        'font': fontId,
        'size': sizePx,
        'color': color,
        'highlight': highlight,
        'outline': outline,
        'outline_px': outlinePx,
        'bottom_percent': bottomPercent,
        'uppercase': uppercase,
      };
}

/// Ефект чи звук на фінальному відео.
class PlacedCue {
  const PlacedCue(this.id, this.atMs, this.durationMs, [this.sourceIndex]);

  final String id;

  /// Номер у списку рішень, з якого взято (для ручного видалення).
  final int? sourceIndex;
  final int atMs;
  final int durationMs;

  int get endMs => atMs + durationMs;

  Map<String, Object?> toJson() => {'id': id, 'at': _s(atMs), 'duration': _s(durationMs)};
}

/// Повний план монтажу: з нього рендериться відео (крок 5).
class EditPlan {
  const EditPlan({
    required this.source,
    required this.segments,
    required this.subtitles,
    this.style = const SubtitleStyle(),
    this.effects = const [],
    this.sfx = const [],
    this.music,
    this.dropped = const [],
    this.warnings = const [],
  });

  static const width = 1080;
  static const height = 1920;
  static const fps = 30;

  final PlanSource source;
  final List<PlanSegment> segments;
  final List<SubtitleWord> subtitles;
  final SubtitleStyle style;
  final List<PlacedCue> effects;
  final List<PlacedCue> sfx;

  /// Id фонової музики з каталогу.
  final String? music;

  /// Викинуті дублі й шматки з поясненням.
  final List<SourceRange> dropped;

  /// Що довелося виправити у відповіді Claude (невідомі кліпи, ефекти тощо).
  final List<String> warnings;

  Tempo get tempo => source.tempo;

  int get durationMs => segments.isEmpty ? 0 : segments.last.outEndMs;

  Map<String, Object?> toJson() => {
        'version': 1,
        'video': {'width': width, 'height': height, 'fps': fps},
        'tempo': tempo.name,
        'segments': [for (final s in segments) s.toJson()],
        'subtitles': {
          'style': style.toJson(),
          'words': [for (final w in subtitles) w.toJson()],
        },
        'effects': [for (final e in effects) e.toJson()],
        'sfx': [for (final e in sfx) e.toJson()],
        'music': ?music,
        'dropped': [for (final d in dropped) d.toJson()],
        'warnings': warnings,
      };
}
