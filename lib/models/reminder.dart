import 'publication.dart';

/// Нагадування викласти готове відео. Спрацьовує, поки ZALET відкритий
/// (або при наступному запуску).
class Reminder {
  const Reminder({
    required this.id,
    required this.at,
    required this.title,
    required this.folder,
    required this.texts,
  });

  factory Reminder.fromJson(Map<String, Object?> json) {
    final raw = json['texts'];
    return Reminder(
      id: '${json['id'] ?? ''}',
      at: DateTime.tryParse('${json['at']}') ?? DateTime.now(),
      title: '${json['title'] ?? ''}',
      folder: '${json['folder'] ?? ''}',
      texts: {
        for (final platform in PublishPlatform.values)
          if (raw is Map && raw[platform.name] is String) platform: raw[platform.name] as String,
      },
    );
  }

  final String id;
  final DateTime at;
  final String title;

  /// Папка з готовими файлами.
  final String folder;

  /// Опис із хештегами для кожної вибраної платформи.
  final Map<PublishPlatform, String> texts;

  bool due(DateTime now) => !at.isAfter(now);

  Reminder postpone(DateTime until) =>
      Reminder(id: id, at: until, title: title, folder: folder, texts: texts);

  Map<String, Object?> toJson() => {
    'id': id,
    'at': at.toIso8601String(),
    'title': title,
    'folder': folder,
    'texts': {for (final e in texts.entries) e.key.name: e.value},
  };
}

/// «12.12 о 18:05».
String formatMoment(DateTime at) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(at.day)}.${two(at.month)} о ${two(at.hour)}:${two(at.minute)}';
}
