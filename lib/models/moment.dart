import 'transcript.dart';

/// Момент довгого відео, вартий окремого ролика.
class Moment {
  const Moment({
    required this.startMs,
    required this.endMs,
    required this.title,
    this.why = '',
    this.score = 0,
    this.projectDir,
  });

  factory Moment.fromJson(Map<String, Object?> json) => Moment(
    startMs: (((json['start'] as num?) ?? 0) * 1000).round(),
    endMs: (((json['end'] as num?) ?? 0) * 1000).round(),
    title: '${json['title'] ?? ''}'.trim(),
    why: '${json['why'] ?? ''}'.trim(),
    score: (json['score'] as num?)?.toInt() ?? 0,
    projectDir: json['projectDir'] as String?,
  );

  final int startMs;
  final int endMs;
  final String title;

  /// Чому це спрацює як окремий ролик.
  final String why;
  final int score;

  /// Проєкт монтажу, якщо момент уже відкривали.
  final String? projectDir;

  int get durationMs => endMs - startMs;

  Moment copyWith({int? startMs, int? endMs, String? projectDir}) => Moment(
    startMs: startMs ?? this.startMs,
    endMs: endMs ?? this.endMs,
    title: title,
    why: why,
    score: score,
    projectDir: projectDir ?? this.projectDir,
  );

  Map<String, Object?> toJson() => {
    'start': startMs / 1000,
    'end': endMs / 1000,
    'title': title,
    'why': why,
    'score': score,
    'projectDir': ?projectDir,
  };
}

/// Робота над одним довгим відео; лежить у `cut.json`.
class LongCut {
  const LongCut({
    required this.source,
    required this.createdAt,
    this.durationMs = 0,
    this.silences = const [],
    this.transcribed = false,
    this.moments = const [],
  });

  factory LongCut.fromJson(Map<String, Object?> json) => LongCut(
    source: json['source'] as String,
    createdAt: DateTime.tryParse('${json['createdAt']}') ?? DateTime.now(),
    durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
    silences: [for (final r in json['silences'] as List? ?? const []) TimeRange.fromJson(r)],
    transcribed: json['transcribed'] == true,
    moments: [
      for (final m in json['moments'] as List? ?? const [])
        if (m is Map<String, Object?>) Moment.fromJson(m),
    ],
  );

  /// Повний шлях до довгого відео.
  final String source;
  final DateTime createdAt;
  final int durationMs;
  final List<TimeRange> silences;

  /// Текст уже лежить у `transcript.json`: удруге не розпізнаємо.
  final bool transcribed;
  final List<Moment> moments;

  LongCut copyWith({
    int? durationMs,
    List<TimeRange>? silences,
    bool? transcribed,
    List<Moment>? moments,
  }) => LongCut(
    source: source,
    createdAt: createdAt,
    durationMs: durationMs ?? this.durationMs,
    silences: silences ?? this.silences,
    transcribed: transcribed ?? this.transcribed,
    moments: moments ?? this.moments,
  );

  Map<String, Object?> toJson() => {
    'version': 1,
    'source': source,
    'createdAt': createdAt.toIso8601String(),
    'durationMs': durationMs,
    'silences': [for (final r in silences) r.toJson()],
    'transcribed': transcribed,
    'moments': [for (final m in moments) m.toJson()],
  };
}
