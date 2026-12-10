import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zalet/models/app_settings.dart';
import 'package:zalet/services/process_runner.dart';
import 'package:zalet/services/tool_check.dart';

import 'fakes.dart';

ProcessOutput ok(String text, {int code = 0}) =>
    ProcessOutput(exitCode: code, stdout: text, stderr: '');

void main() {
  late Directory dir;
  late ToolChecker checker;

  String touch(String name, [List<int> bytes = const []]) {
    final file = File(p.join(dir.path, name))
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(bytes);
    return file.path;
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('zalet_tools_');
    checker = ToolChecker(
      FakeRunner((exe, args, _) {
        final output = {
          'ffmpeg.exe': ok('ffmpeg version 7.1-full_build Copyright (c) 2000-2024'),
          'ffprobe.exe': ok('not a probe', code: 1),
          'whisper-cli.exe': ok('\nusage: whisper-cli [options] file0 file1 ...'),
          'claude.exe': ok('2.1.322 (Claude Code)'),
        }[p.basename(exe)];
        if (output == null) throw ProcessException(exe, args, 'bad exe');
        return output;
      }),
      environment: {'PATH': dir.path, 'USERPROFILE': dir.path},
      minModelBytes: 8,
      toolsDir: p.join(dir.path, 'tools'),
    );
  });
  tearDown(() => dir.delete(recursive: true));

  test('recognises working programs and cuts the version line', () async {
    final status = await checker.check(Tool.ffmpeg, touch('ffmpeg.exe'));
    expect(status.ok, isTrue);
    expect(status.message, 'ffmpeg version 7.1-full_build');
    expect((await checker.check(Tool.whisper, touch('whisper-cli.exe'))).ok, isTrue);
    expect((await checker.check(Tool.claude, touch('claude.exe'))).message,
        '2.1.322 (Claude Code)');
  });

  test('reports wrong, missing and unstartable programs', () async {
    expect((await checker.check(Tool.ffprobe, touch('ffprobe.exe'))).ok, isFalse);
    expect((await checker.check(Tool.ffmpeg, '')).message, 'Шлях не вказано');
    expect((await checker.check(Tool.ffmpeg, p.join(dir.path, 'nope.exe'))).message,
        'Файл не знайдено');
    final broken = await checker.check(Tool.claude, touch('other.exe'));
    expect(broken.ok, isFalse);
    expect(broken.message, startsWith('Не запускається'));
  });

  test('checks the model file by size and ggml magic', () async {
    final good = touch('ggml-small.bin', [...'lmgg'.codeUnits, 1, 2, 3, 4, 5, 6]);
    expect((await checker.check(Tool.whisperModel, good)).ok, isTrue);
    final wrong = touch('video.bin', List.filled(16, 65));
    expect((await checker.check(Tool.whisperModel, wrong)).ok, isFalse);
    final tiny = touch('tiny.bin', [1, 2]);
    expect((await checker.check(Tool.whisperModel, tiny)).message, 'Файл замалий для моделі');
  });

  test('detects programs in PATH and ffprobe next to ffmpeg', () async {
    final claude = touch('claude.exe');
    expect(await checker.detect(Tool.claude, const AppSettings()), claude);
    final ffprobe = touch(p.join('ff', 'ffprobe.exe'));
    final settings = const AppSettings().withTool(Tool.ffmpeg, p.join(dir.path, 'ff', 'ffmpeg.exe'));
    expect(await checker.detect(Tool.ffprobe, settings), ffprobe);
    expect(await checker.detect(Tool.whisper, const AppSettings()), isNull);
  });
}
