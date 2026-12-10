import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/idea.dart';
import 'json_file.dart';

const kIdeasFile = 'ideas.json';

/// Банк ідей: один файл `ideas.json` у папці проєктів.
class IdeaStore {
  const IdeaStore(this.dir);

  final String dir;

  File get file => File(p.join(dir, kIdeasFile));

  /// Читає ідеї. [broken] — куди відкладено нечитабельний файл, якщо такий був:
  /// його не можна просто перезаписати порожнім банком.
  Future<({List<Idea> ideas, String? broken})> load() async {
    final json = await readJsonWithBackup(file);
    if (json == null) {
      if (!await file.exists()) return (ideas: <Idea>[], broken: null);
      final aside = p.join(dir, 'ideas.broken-${DateTime.now().millisecondsSinceEpoch}.json');
      await file.copy(aside);
      return (ideas: <Idea>[], broken: aside);
    }
    final ideas = <Idea>[];
    for (final raw in json['ideas'] as List? ?? const []) {
      if (raw is Map<String, Object?> && raw['id'] is String) ideas.add(Idea.fromJson(raw));
    }
    return (ideas: ideas, broken: null);
  }

  Future<void> save(List<Idea> ideas) => writeJsonAtomic(file, {
    'version': 1,
    'ideas': [for (final idea in ideas) idea.toJson()],
  });
}
