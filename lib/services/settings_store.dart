import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/app_settings.dart';
import 'json_file.dart';

class SettingsStore {
  SettingsStore(this.file);

  /// %APPDATA%\ZALET\settings.json
  factory SettingsStore.standard() {
    final appData = Platform.environment['APPDATA'] ?? Directory.current.path;
    return SettingsStore(File(p.join(appData, 'ZALET', 'settings.json')));
  }

  final File file;

  Future<AppSettings?> load() async {
    final json = await readJsonWithBackup(file);
    return json == null ? null : AppSettings.fromJson(json);
  }

  Future<void> save(AppSettings settings) => writeJsonAtomic(file, settings.toJson());
}

/// Проєкти з proxy-файлами займають багато місця, тому типово вони на диску D:.
String defaultProjectsDir() {
  if (Directory(r'D:\').existsSync()) return r'D:\ZALET-проєкти';
  final home = Platform.environment['USERPROFILE'] ?? Directory.current.path;
  return p.join(home, 'Documents', 'ZALET');
}
