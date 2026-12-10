import 'dart:math';

import 'script.dart';

/// Формат ролика. [name] — це ж ім'я файлу шаблону в `prompts/formats/`.
enum IdeaFormat {
  meme('Мем'),
  skit('Скетч'),
  pov('POV'),
  prank('Пранк'),
  story('Сторі'),
  top5('Топ-5'),
  challenge('Челендж'),
  vlog('Влог');

  const IdeaFormat(this.label);

  final String label;
}

enum IdeaTone {
  absurd('Абсурд'),
  cringe('Кринж'),
  cute('Мило'),
  darkHumor('Чорний гумор'),
  useful('Корисне');

  const IdeaTone(this.label);

  final String label;
}

/// Тривалості ролика на вибір, секунди.
const kIdeaDurations = [15, 30, 45, 60, 90];

/// Людей у кадрі: останнє значення означає «4 і більше».
const kIdeaPeople = [1, 2, 3, 4];

/// Підказки для локації; можна написати й свою.
const kIdeaLocations = ['Вдома', 'Кухня', 'Вулиця', 'Офіс', 'Машина', 'Магазин'];

/// Ідея в банку ідей.
class Idea {
  const Idea({
    required this.id,
    required this.createdAt,
    required this.updatedAt,
    this.text = '',
    this.format = IdeaFormat.skit,
    this.tone = IdeaTone.absurd,
    this.durationSec = 30,
    this.people = 1,
    this.location = '',
    this.script,
    this.projectDir,
  });

  factory Idea.create([DateTime? now]) {
    final time = now ?? DateTime.now();
    final random = Random().nextInt(0xFFFFFF).toRadixString(16).padLeft(6, '0');
    return Idea(id: '${time.millisecondsSinceEpoch.toRadixString(36)}$random', createdAt: time, updatedAt: time);
  }

  factory Idea.fromJson(Map<String, Object?> json) {
    final created = DateTime.tryParse('${json['createdAt']}') ?? DateTime.now();
    return Idea(
      id: json['id'] as String,
      createdAt: created,
      updatedAt: DateTime.tryParse('${json['updatedAt']}') ?? created,
      text: json['text'] as String? ?? '',
      format: IdeaFormat.values.asNameMap()[json['format']] ?? IdeaFormat.skit,
      tone: IdeaTone.values.asNameMap()[json['tone']] ?? IdeaTone.absurd,
      durationSec: (json['duration'] as num?)?.toInt() ?? 30,
      people: (json['people'] as num?)?.toInt() ?? 1,
      location: json['location'] as String? ?? '',
      script: switch (json['script']) {
        final Map<String, Object?> s => Script.fromJson(s),
        _ => null,
      },
      projectDir: json['projectDir'] as String?,
    );
  }

  final String id;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String text;
  final IdeaFormat format;
  final IdeaTone tone;
  final int durationSec;
  final int people;
  final String location;

  /// Сценарій від Claude, якщо вже згенерований.
  final Script? script;

  /// Папка проєкту монтажу, створеного кнопкою «Змонтувати».
  final String? projectDir;

  /// Назва для списку: перший рядок тексту.
  String get title {
    final line = text.trim().split('\n').first.trim();
    return line.isEmpty ? 'Нова ідея' : line;
  }

  bool get isEmpty => text.trim().isEmpty;

  Idea copyWith({
    DateTime? updatedAt,
    String? text,
    IdeaFormat? format,
    IdeaTone? tone,
    int? durationSec,
    int? people,
    String? location,
    Script? script,
    String? projectDir,
  }) => Idea(
    id: id,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    text: text ?? this.text,
    format: format ?? this.format,
    tone: tone ?? this.tone,
    durationSec: durationSec ?? this.durationSec,
    people: people ?? this.people,
    location: location ?? this.location,
    script: script ?? this.script,
    projectDir: projectDir ?? this.projectDir,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
    'text': text,
    'format': format.name,
    'tone': tone.name,
    'duration': durationSec,
    'people': people,
    'location': location,
    'script': ?script?.toJson(),
    'projectDir': ?projectDir,
  };
}
