/// Сцена сценарію.
class Scene {
  const Scene({
    required this.number,
    required this.startSec,
    required this.endSec,
    this.shot = '',
    this.action = '',
    this.screenText = '',
    this.aiPrompt = '',
  });

  factory Scene.fromJson(Map<String, Object?> json, int number) => Scene(
    number: number,
    startSec: (json['start'] as num?)?.toDouble() ?? 0,
    endSec: (json['end'] as num?)?.toDouble() ?? 0,
    shot: '${json['shot'] ?? ''}'.trim(),
    action: '${json['action'] ?? ''}'.trim(),
    screenText: '${json['screen_text'] ?? ''}'.trim(),
    aiPrompt: '${json['ai_prompt'] ?? ''}'.trim(),
  );

  final int number;
  final double startSec;
  final double endSec;

  /// План зйомки: крупність, кут, рух камери.
  final String shot;

  /// Репліки й дія.
  final String action;
  final String screenText;

  /// Промпт для AI-генератора, англійською.
  final String aiPrompt;

  String get timing {
    String s(double v) => v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(1);
    return '${s(startSec)}–${s(endSec)} с';
  }

  Map<String, Object?> toJson() => {
    'number': number,
    'start': startSec,
    'end': endSec,
    'shot': shot,
    'action': action,
    'screen_text': screenText,
    'ai_prompt': aiPrompt,
  };
}

/// Сценарій ролика від Claude.
class Script {
  const Script({
    required this.title,
    required this.hooks,
    required this.scenes,
    required this.cta,
    required this.createdAt,
    this.model,
    this.hook = 0,
    this.done = const {},
  });

  factory Script.fromJson(Map<String, Object?> json) {
    final scenes = <Scene>[];
    for (final raw in json['scenes'] as List? ?? const []) {
      if (raw is Map<String, Object?>) scenes.add(Scene.fromJson(raw, scenes.length + 1));
    }
    final hooks = [
      for (final h in json['hooks'] as List? ?? const [])
        if ('$h'.trim().isNotEmpty) '$h'.trim(),
    ];
    return Script(
      title: '${json['title'] ?? ''}'.trim(),
      hooks: hooks,
      scenes: scenes,
      cta: '${json['cta'] ?? ''}'.trim(),
      createdAt: DateTime.tryParse('${json['createdAt']}') ?? DateTime.now(),
      model: json['model'] as String?,
      hook: ((json['hook'] as num?)?.toInt() ?? 0).clamp(0, hooks.isEmpty ? 0 : hooks.length - 1),
      done: {for (final n in json['done'] as List? ?? const []) if (n is num) n.toInt()},
    );
  }

  final String title;

  /// Варіанти першої фрази чи кадру (0–2 с).
  final List<String> hooks;
  final List<Scene> scenes;

  /// Заклик наприкінці.
  final String cta;
  final DateTime createdAt;
  final String? model;

  /// Вибраний хук.
  final int hook;

  /// Номери вже знятих сцен (галочки в шот-листі).
  final Set<int> done;

  bool get isValid => hooks.isNotEmpty && scenes.isNotEmpty;

  String? get chosenHook => hooks.isEmpty ? null : hooks[hook];

  Script copyWith({int? hook, String? model, DateTime? createdAt, Set<int>? done}) => Script(
    title: title,
    hooks: hooks,
    scenes: scenes,
    cta: cta,
    createdAt: createdAt ?? this.createdAt,
    model: model ?? this.model,
    hook: hook ?? this.hook,
    done: done ?? this.done,
  );

  Map<String, Object?> toJson() => {
    'title': title,
    'hooks': hooks,
    'hook': hook,
    'done': done.toList()..sort(),
    'scenes': [for (final s in scenes) s.toJson()],
    'cta': cta,
    'createdAt': createdAt.toIso8601String(),
    'model': model,
  };
}
