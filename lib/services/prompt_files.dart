import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/idea.dart';

/// Редаговані файли промптів у папці проєктів:
/// `prompts/formats/<формат>.md` і `channel_bible.md`.
/// Їх створює з вбудованих зразків, а наявні ніколи не перезаписує.
class PromptFiles {
  const PromptFiles(this.dir, this.loadDefault);

  /// Папка проєктів.
  final String dir;

  /// Вбудований зразок за шляхом від `assets/prompts/`.
  final Future<String> Function(String name) loadDefault;

  String formatPath(IdeaFormat format) => p.join(dir, 'prompts', 'formats', '${format.name}.md');

  String get biblePath => p.join(dir, 'channel_bible.md');

  Future<String> format(IdeaFormat format) =>
      _read(formatPath(format), 'formats/${format.name}.md');

  Future<String> bible() => _read(biblePath, 'channel_bible.md');

  /// Створює всі файли, яких ще немає (щоб їх можна було знайти й відредагувати).
  Future<void> ensureAll() async {
    for (final f in IdeaFormat.values) {
      await format(f);
    }
    await bible();
  }

  Future<String> _read(String path, String name) async {
    final file = File(path);
    if (!await file.exists()) {
      await file.parent.create(recursive: true);
      await file.writeAsString(await loadDefault(name), flush: true);
    }
    // Блокнот може зберегти з BOM.
    return clean(await file.readAsString());
  }

  /// Прибирає коментарі `<!-- -->` і порожні розділи, щоб Claude не бачив підказок.
  static String clean(String text) {
    final lines = text
        .replaceAll('﻿', '')
        .replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '')
        .replaceAll('\r\n', '\n')
        .split('\n');
    final kept = <String>[];
    for (var i = 0; i < lines.length; i++) {
      if (lines[i].startsWith('#')) {
        // Заголовок без жодного тексту до наступного заголовка не потрібен.
        final body = lines.skip(i + 1).takeWhile((l) => !l.startsWith('#'));
        if (body.every((l) => l.trim().isEmpty)) continue;
      }
      kept.add(lines[i]);
    }
    return kept.join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  }
}
