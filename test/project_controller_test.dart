import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zalet/models/app_settings.dart';
import 'package:zalet/models/project.dart';
import 'package:zalet/services/settings_store.dart';
import 'package:zalet/state/project_controller.dart';
import 'package:zalet/state/providers.dart';

import 'fakes.dart';

void main() {
  late Directory root;
  late String projectsDir;
  late File settingsFile;
  late FakeRunner runner;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('zalet_project_');
    projectsDir = p.join(root.path, 'projects');
    settingsFile = File(p.join(root.path, 'settings.json'));
    var settings = const AppSettings().withProjectsDir(projectsDir);
    for (final tool in Tool.values) {
      settings = settings.withTool(tool, '${tool.name}.exe');
    }
    await SettingsStore(settingsFile).save(settings);
    runner = FakeRunner(fakeMedia);
  });
  tearDown(() async {
    for (var i = 0; ; i++) {
      try {
        return await root.delete(recursive: true);
      } on FileSystemException {
        if (i == 10) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
  });

  ProviderContainer makeContainer() {
    final c = ProviderContainer(overrides: [
      settingsStoreProvider.overrideWithValue(SettingsStore(settingsFile)),
      processRunnerProvider.overrideWithValue(runner),
    ]);
    // У програмі екран постійно слухає проєкт; тут так само.
    c.listen(projectControllerProvider, (_, _) {});
    c.listen(settingsProvider, (_, _) {});
    return c;
  }

  String video(String name) {
    final file = File(p.join(root.path, 'raw', name))..createSync(recursive: true);
    file.writeAsStringSync('raw');
    return file.path;
  }

  Future<ProjectSession> waitIdle(ProviderContainer c) async {
    await c.read(projectControllerProvider.notifier).whenIdle().timeout(const Duration(seconds: 5));
    // Окрема змінна: `return c.read(...)!` вивело б для read не той тип.
    final ProjectSession? session = c.read(projectControllerProvider);
    return session!;
  }
  test('import makes thumbnail and proxy and saves the project', () async {
    final c = makeContainer();
    addTearDown(c.dispose);
    final controller = c.read(projectControllerProvider.notifier);
    await controller.create('Кава: вдома?');

    final dir = c.read(projectControllerProvider)!.dir;
    expect(p.basename(dir), startsWith('Кава_ вдома_-'));
    expect(File(p.join(dir, '.session.lock')).existsSync(), isTrue);

    final a = video('a.MOV');
    final added = await controller.addFiles([a, video('notes.txt'), a]);
    expect(added, 1);
    expect(c.read(projectControllerProvider)!.message, contains('notes.txt'));

    final session = await waitIdle(c);
    final clip = session.project.clips.single;
    expect(clip.proxyState, ProxyState.ready);
    expect((clip.width, clip.height, clip.durationMs), (1080, 1920, 12480));
    expect(File(session.absolute(clip.proxyPath!)).existsSync(), isTrue);
    expect(File(session.absolute(clip.thumbPath!)).existsSync(), isTrue);
    expect(session.selectedClipId, clip.id);

    // Після proxy — звук, паузи й слова.
    expect(clip.analysisState, AnalysisState.ready);
    expect(clip.silences, hasLength(3));
    expect(clip.wordCount, 4);
    expect(File(p.join(dir, 'audio', '${clip.id}.wav')).existsSync(), isTrue);
    expect(File(p.join(dir, 'transcripts', '${clip.id}.whisper.json')).existsSync(), isFalse);
    final transcript = await c.read(transcriptProvider(session.absolute(clip.transcriptPath!)).future);
    expect(transcript!.text, 'Привіт, друзі. Сьогодні кава');
    final whisperCall = runner.calls.firstWhere((call) => call.first == 'whisper.exe');
    expect(whisperCall, containsAllInOrder(['-m', 'whisperModel.exe', '-f']));
    expect(whisperCall, containsAllInOrder(['-l', 'uk']));
    expect(session.project.editedDuration, const Duration(milliseconds: 12480 - 3800));

    final onDisk = jsonDecode(File(p.join(dir, 'project.json')).readAsStringSync()) as Map;
    final saved = (onDisk['clips'] as List).single as Map;
    expect((saved['proxyState'], saved['analysisState'], saved['wordCount']), ('ready', 'ready', 4));
    expect((await c.read(settingsProvider.future)).lastProjectDir, dir);
  });

  test('clip without sound skips speech recognition', () async {
    runner.handler = (exe, args, onLine) => p.basename(exe).startsWith('ffprobe')
        ? out(probeJson.replaceFirst('{"codec_type": "audio"}', '{"codec_type": "data"}'))
        : fakeMedia(exe, args, onLine);
    final c = makeContainer();
    addTearDown(c.dispose);
    final controller = c.read(projectControllerProvider.notifier);
    await controller.create('Тиша');
    await controller.addFiles([video('mute.mp4')]);
    final clip = (await waitIdle(c)).project.clips.single;
    expect((clip.hasAudio, clip.analysisState), (false, AnalysisState.noAudio));
    expect(runner.calls.where((call) => call.first == 'whisper.exe'), isEmpty);
  });

  test('whisper failure keeps the proxy and can be retried', () async {
    runner.handler = (exe, args, onLine) => p.basename(exe).startsWith('whisper')
        ? out('', code: 1, stderr: 'ggml_cuda: cudaMalloc failed: out of memory')
        : fakeMedia(exe, args, onLine);
    final c = makeContainer();
    addTearDown(c.dispose);
    final controller = c.read(projectControllerProvider.notifier);
    await controller.create('Пам’ять');
    await controller.addFiles([video('long.mp4')]);
    var clip = (await waitIdle(c)).project.clips.single;
    expect(clip.proxyState, ProxyState.ready);
    expect(clip.analysisState, AnalysisState.failed);
    expect(clip.analysisError, contains('пам’яті відеокарти'));

    runner.handler = fakeMedia;
    controller.retry(clip.id);
    clip = (await waitIdle(c)).project.clips.single;
    expect((clip.analysisState, clip.analysisError, clip.wordCount), (AnalysisState.ready, null, 4));
  });

  test('pause settings are saved with the project', () async {
    var c = makeContainer();
    final controller = c.read(projectControllerProvider.notifier);
    await controller.create('Паузи');
    controller.setMinPause(900);
    controller.setCutPauses(false);
    await controller.close();
    c.dispose();
    c = makeContainer();
    addTearDown(c.dispose);
    await c.read(projectControllerProvider.notifier).restoreLast();
    final project = c.read(projectControllerProvider)!.project;
    expect((project.cutPauses, project.minPauseMs), (false, 900));
  });

  test('clean close removes the lock; next start reopens without warning', () async {
    var c = makeContainer();
    await c.read(projectControllerProvider.notifier).create('Тест');
    final dir = c.read(projectControllerProvider)!.dir;
    await c.read(projectControllerProvider.notifier).close();
    expect(File(p.join(dir, '.session.lock')).existsSync(), isFalse);
    c.dispose();

    c = makeContainer();
    addTearDown(c.dispose);
    await c.read(projectControllerProvider.notifier).restoreLast();
    final session = c.read(projectControllerProvider)!;
    expect(session.dir, dir);
    expect(session.recovered, isFalse);
  });

  test('after a power cut the project reopens and unfinished proxy is redone', () async {
    var c = makeContainer();
    final controller = c.read(projectControllerProvider.notifier);
    await controller.create('Світло');
    final dir = c.read(projectControllerProvider)!.dir;
    await controller.addFiles([video('b.mp4')]);
    await waitIdle(c);

    // Імітуємо обрив посеред proxy: стан "working", файлу немає, лишився .part.
    final file = File(p.join(dir, 'project.json'));
    final json = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    final clip = (json['clips'] as List).single as Map<String, dynamic>;
    File(p.join(dir, clip['proxyPath'] as String)).deleteSync();
    File(p.join(dir, '${clip['proxyPath']}.part')).writeAsStringSync('half');
    clip['proxyState'] = 'working';
    file.writeAsStringSync(jsonEncode(json));
    c.dispose(); // без close(): позначка .session.lock лишилась

    c = makeContainer();
    addTearDown(c.dispose);
    await c.read(projectControllerProvider.notifier).restoreLast();
    expect(c.read(projectControllerProvider)!.recovered, isTrue);
    final session = await waitIdle(c);
    final restored = session.project.clips.single;
    expect(restored.proxyState, ProxyState.ready);
    expect(File(session.absolute(restored.proxyPath!)).readAsStringSync(), 'video');
  });

  test('failed proxy shows the reason and can be retried', () async {
    runner.handler = (exe, args, onLine) => args.contains('-progress')
        ? out('', code: 1, stderr: 'Unknown encoder libx264')
        : fakeMedia(exe, args, onLine);
    final c = makeContainer();
    addTearDown(c.dispose);
    final controller = c.read(projectControllerProvider.notifier);
    await controller.create('Помилка');
    await controller.addFiles([video('c.mp4')]);
    var clip = (await waitIdle(c)).project.clips.single;
    expect(clip.proxyState, ProxyState.failed);
    expect(clip.error, contains('libx264'));

    runner.handler = fakeMedia;
    controller.retry(clip.id);
    clip = (await waitIdle(c)).project.clips.single;
    expect(clip.proxyState, ProxyState.ready);
    expect(clip.error, isNull);
  });

  test('removing a clip deletes its proxy but not the original', () async {
    final c = makeContainer();
    addTearDown(c.dispose);
    final controller = c.read(projectControllerProvider.notifier);
    await controller.create('Видалення');
    final original = video('d.mp4');
    await controller.addFiles([original]);
    final session = await waitIdle(c);
    final clip = session.project.clips.single;
    await controller.removeClip(clip.id);
    expect(c.read(projectControllerProvider)!.project.clips, isEmpty);
    expect(File(session.absolute(clip.proxyPath!)).existsSync(), isFalse);
    expect(File(session.absolute(clip.transcriptPath!)).existsSync(), isFalse);
    expect(File(p.join(session.dir, 'audio', '${clip.id}.wav')).existsSync(), isFalse);
    expect(File(original).existsSync(), isTrue);
  });

  test('project list shows saved projects, newest first', () async {
    final c = makeContainer();
    addTearDown(c.dispose);
    final controller = c.read(projectControllerProvider.notifier);
    await controller.create('Перший');
    await controller.close();
    await controller.create('Другий');
    await controller.addFiles([video('e.mp4')]);
    await waitIdle(c);
    await controller.close();
    final list = await c.read(projectListProvider.future);
    expect(list.map((s) => s.name), ['Другий', 'Перший']);
    expect(list.first.clipCount, 1);
  });
}
