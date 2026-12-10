import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zalet/models/app_settings.dart';
import 'package:zalet/models/moment.dart';
import 'package:zalet/models/project.dart';
import 'package:zalet/models/transcript.dart';
import 'package:zalet/services/moments_prompt.dart';
import 'package:zalet/services/project_store.dart';
import 'package:zalet/services/settings_store.dart';
import 'package:zalet/state/long_cut_controller.dart';
import 'package:zalet/state/plan_controller.dart';
import 'package:zalet/state/project_controller.dart';
import 'package:zalet/state/providers.dart';

import 'fakes.dart';

/// Слово щосекунди протягом [seconds].
Transcript talk(int seconds) => Transcript(
  language: 'uk',
  words: [for (var i = 0; i < seconds; i++) Word('слово$i.', i * 1000, i * 1000 + 600)],
);

Moment moment(int start, int end, [int score = 5]) =>
    Moment(startMs: start * 1000, endMs: end * 1000, title: '$start', score: score);

void main() {
  group('moments', () {
    test('long recordings are sent in parts, short tails are not cut off', () {
      expect(splitForClaude(talk(100), 100 * 1000), hasLength(1));
      const hour = 3600 * 1000;
      final words = [for (var i = 0; i < 180; i++) Word('w', i * 60000, i * 60000 + 500)];
      final all = Transcript(language: 'uk', words: words);
      expect(splitForClaude(all, (1.6 * hour).round()), hasLength(1));
      final parts = splitForClaude(all, 3 * hour);
      expect(parts.map((t) => t.words.length), [90, 90]);
    });

    test('borders snap to words, overlaps and scraps are dropped', () {
      final tidy = tidyMoments(
        [moment(50, 80, 6), moment(10, 30, 9), moment(20, 40, 5), moment(90, 92), moment(500, 600)],
        talk(100),
        100 * 1000,
      );
      expect(tidy.map((m) => m.title), ['10', '50']);
      expect((tidy.first.startMs, tidy.first.endMs), (9800, 29900));
    });

    test('at most ten, the best ones, in the order of the recording', () {
      final raw = [for (var i = 0; i < 14; i++) moment(i * 20, i * 20 + 15, i)];
      final tidy = tidyMoments(raw, talk(300), 300 * 1000);
      expect(tidy.map((m) => m.score), [4, 5, 6, 7, 8, 9, 10, 11, 12, 13]);
    });

    test('a fragment keeps its own words and pauses, counted from zero', () {
      final part = sliceTranscript(talk(20), 5000, 8000);
      expect(part.words.map((w) => (w.text, w.startMs)), [
        ('слово5.', 0),
        ('слово6.', 1000),
        ('слово7.', 2000),
      ]);
      expect(
        sliceRanges(const [TimeRange(0, 1000), TimeRange(4500, 5500), TimeRange(7500, 9000)], 5000, 8000),
        const [TimeRange(0, 500), TimeRange(2500, 3000)],
      );
    });

    test('prompt has times and text, no word numbers', () {
      final prompt = buildMomentsPrompt(talk(3), index: 2, count: 3);
      expect(prompt, contains('частина 2 з 3'));
      expect(prompt, contains('[0.00–0.60] слово0.'));
      expect(prompt, isNot(contains('w0–w0')));
    });
  });

  group('controller', () {
    late Directory root;
    late ProviderContainer c;
    late FakeRunner runner;
    late String video;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('zalet_cut_');
      video = p.join(root.path, 'стрім.mp4');
      File(video).writeAsStringSync('long video');
      final settingsFile = File(p.join(root.path, 'settings.json'));
      var settings = const AppSettings().withProjectsDir(root.path);
      for (final tool in Tool.values) {
        settings = settings.withTool(tool, '${tool.name}.exe');
      }
      await SettingsStore(settingsFile).save(settings);
      runner = FakeRunner(fakeMedia);
      // Фейковий ролик 12,48 с, у ньому слова приблизно з 0,9 по 6 с.
      claudeAnswer = (_) => const {
        'moments': [
          {'start': 0.5, 'end': 8, 'title': 'Привітання', 'why': 'Тепло.', 'score': 8},
        ],
      };
      c = ProviderContainer(
        overrides: [
          settingsStoreProvider.overrideWithValue(SettingsStore(settingsFile)),
          processRunnerProvider.overrideWithValue(runner),
          claudeWorkDirProvider.overrideWithValue(p.join(root.path, 'claude')),
        ],
      );
      c.listen(longCutControllerProvider, (_, _) {});
      c.listen(projectControllerProvider, (_, _) {});
    });

    tearDown(() async {
      claudeAnswer = (_) => const {};
      await c.read(projectControllerProvider.notifier).whenIdle();
      await c.read(projectControllerProvider.notifier).close();
      c.dispose();
      for (var i = 0; ; i++) {
        try {
          return await root.delete(recursive: true);
        } on FileSystemException {
          if (i == 10) rethrow;
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }
    });

    LongCutState state() => c.read(longCutControllerProvider);
    LongCutController controller() => c.read(longCutControllerProvider.notifier);
    int calls(String exe) => runner.calls.where((a) => a.first.startsWith(exe)).length;

    test('finds moments, and the same file is not transcribed twice', () async {
      await controller().pick(video);
      expect(state().error, isNull);
      expect(state().phase, CutPhase.idle);
      expect(state().cut!.moments.single.title, 'Привітання');
      expect(state().cut!.transcribed, isTrue);
      expect(File(p.join(state().dir!, 'audio.wav')).existsSync(), isFalse);
      expect((calls('whisper'), calls('claude')), (1, 1));

      controller().reset();
      await controller().pick(video);
      expect((calls('whisper'), calls('claude')), (1, 1));
      await controller().findMoments();
      expect((calls('whisper'), calls('claude')), (1, 2));
      expect((await c.read(longCutListProvider.future)).single.cut.moments, hasLength(1));
    });

    test('a moment opens as its own project with the text already there', () async {
      await controller().pick(video);
      expect(await controller().openMoment(0), isTrue, reason: state().error);
      await c.read(projectControllerProvider.notifier).whenIdle();
      final session = c.read(projectControllerProvider)!;
      expect(session.project.name, 'Привітання');
      final clip = session.project.clips.single;
      expect(clip.sourcePath, p.join(session.dir, 'source.mp4'));
      expect(File(clip.sourcePath).existsSync(), isTrue);
      expect(clip.analysisState, AnalysisState.ready);
      expect(clip.wordCount, greaterThan(0));
      expect(File(session.absolute(clip.transcriptPath!)).existsSync(), isTrue);
      expect(calls('whisper'), 1);
      final cut = runner.calls.firstWhere((a) => a.contains('-ss') && a.contains('18'));
      expect(cut[cut.indexOf('-i') + 1], video);

      // Повторно — той самий проєкт, без нового вирізання.
      final before = runner.calls.length;
      expect(await controller().openMoment(0), isTrue);
      expect(c.read(projectControllerProvider)!.dir, session.dir);
      expect(runner.calls.length, before);
    });

    test('failed cutting leaves no empty project behind', () async {
      await controller().pick(video);
      runner.handler = (exe, args, onLine) => out('', code: 1, stderr: 'disk full');
      expect(await controller().openMoment(0), isFalse);
      expect(state().error, contains('disk full'));
      expect(await const ProjectStore().list(root.path), isEmpty);
    });

    test('exhausted limit keeps the recognised text', () async {
      runner.handler = (exe, args, onLine) => p.basename(exe).startsWith('claude')
          ? out('{"type":"result","is_error":true,"result":"Claude usage limit reached"}', code: 1)
          : fakeMedia(exe, args, onLine);
      await controller().pick(video);
      expect(state().error, contains('Ліміт'));
      expect(state().cut!.transcribed, isTrue);
      expect(state().cut!.moments, isEmpty);
    });
  });
}
