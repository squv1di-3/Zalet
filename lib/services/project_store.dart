import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/project.dart';
import 'json_file.dart';

/// Папка проєкту:
///   project.json (+ .bak)   опис проєкту, автозбереження
///   .session.lock           є, поки проєкт відкритий; лишився — було аварійне вимкнення
///   proxy\  thumbs\         легкі копії й мініатюри
class ProjectStore {
  const ProjectStore();

  static const fileName = 'project.json';
  static const lockName = '.session.lock';

  File projectFile(String dir) => File(p.join(dir, fileName));
  File lockFile(String dir) => File(p.join(dir, lockName));

  /// Створює папку для нового проєкту всередині [projectsDir].
  Future<String> create(String projectsDir, Project project) async {
    final safe = project.name
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
        .trim()
        .replaceAll(RegExp(r'[. ]+$'), '');
    final base = safe.isEmpty ? 'Проєкт' : (safe.length > 40 ? safe.substring(0, 40) : safe);
    final dir = p.join(projectsDir, '$base-${project.id.substring(0, 6)}');
    await Directory(dir).create(recursive: true);
    await save(dir, project);
    return dir;
  }

  Future<Project?> load(String dir) async {
    final json = await readJsonWithBackup(projectFile(dir));
    if (json == null) return null;
    try {
      return Project.fromJson(json);
    } on Object {
      return null;
    }
  }

  Future<void> save(String dir, Project project) =>
      writeJsonAtomic(projectFile(dir), project.toJson());

  Future<List<ProjectSummary>> list(String projectsDir) async {
    final root = Directory(projectsDir);
    if (!await root.exists()) return const [];
    final result = <ProjectSummary>[];
    await for (final entry in root.list()) {
      if (entry is! Directory) continue;
      final project = await load(entry.path);
      if (project == null) continue;
      result.add(ProjectSummary(
        dir: entry.path,
        name: project.name,
        updatedAt: project.updatedAt,
        clipCount: project.clips.length,
      ));
    }
    result.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return result;
  }

  /// Позначка «проєкт відкритий». Повертає true, якщо вона вже була,
  /// тобто минулого разу програма не закрилась нормально.
  Future<bool> lock(String dir) async {
    final file = lockFile(dir);
    final crashed = await file.exists();
    await file.writeAsString(DateTime.now().toIso8601String(), flush: true);
    return crashed;
  }

  Future<void> unlock(String dir) async {
    final file = lockFile(dir);
    if (await file.exists()) await file.delete();
  }
}
