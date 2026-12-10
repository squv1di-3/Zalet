import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zalet/models/app_settings.dart';
import 'package:zalet/services/json_file.dart';
import 'package:zalet/services/settings_store.dart';

void main() {
  late Directory dir;

  setUp(() async => dir = await Directory.systemTemp.createTemp('zalet_json_'));
  tearDown(() => dir.delete(recursive: true));

  test('overwrites existing file and keeps previous version in .bak', () async {
    final file = File(p.join(dir.path, 'sub', 'data.json'));
    await writeJsonAtomic(file, {'n': 1});
    await writeJsonAtomic(file, {'n': 2});
    expect(await readJsonWithBackup(file), {'n': 2});
    expect(await File('${file.path}.bak').readAsString(), contains('"n": 1'));
    expect(File('${file.path}.tmp').existsSync(), isFalse);
  });

  test('falls back to .bak when the main file is damaged', () async {
    final file = File(p.join(dir.path, 'data.json'));
    await writeJsonAtomic(file, {'n': 1});
    await writeJsonAtomic(file, {'n': 2});
    await file.writeAsString('{"n": 2, обрив');
    expect(await readJsonWithBackup(file), {'n': 1});
  });

  test('returns null when nothing is readable', () async {
    expect(await readJsonWithBackup(File(p.join(dir.path, 'none.json'))), isNull);
  });

  test('settings round trip', () async {
    final store = SettingsStore(File(p.join(dir.path, 'settings.json')));
    expect(await store.load(), isNull);
    await store.save(const AppSettings()
        .withTool(Tool.ffmpeg, r' C:\ff\ffmpeg.exe ')
        .withProjectsDir(r'D:\Проєкти'));
    final loaded = (await store.load())!;
    expect(loaded.path(Tool.ffmpeg), r'C:\ff\ffmpeg.exe');
    expect(loaded.path(Tool.claude), '');
    expect(loaded.projectsDir, r'D:\Проєкти');
  });
}
