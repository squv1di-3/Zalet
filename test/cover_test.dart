import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zalet/models/app_settings.dart';
import 'package:zalet/models/project.dart';
import 'package:zalet/models/publication.dart';
import 'package:zalet/models/transcript.dart';
import 'package:zalet/services/cover.dart';
import 'package:zalet/services/settings_store.dart';
import 'package:zalet/state/cover_controller.dart';
import 'package:zalet/state/plan_controller.dart';
import 'package:zalet/state/project_controller.dart';
import 'package:zalet/state/providers.dart';
import 'package:zalet/state/publish_controller.dart';
import 'package:zalet/state/script_controller.dart';

import 'fakes.dart';

Future<ui.Image> blank(int width, int height) {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawColor(const ui.Color(0xFF336699), ui.BlendMode.src);
  return recorder.endRecording().toImage(width, height);
}

/// Ширина й висота з заголовка PNG.
(int, int) pngSize(List<int> bytes) {
  int at(int i) => (bytes[i] << 24) | (bytes[i + 1] << 16) | (bytes[i + 2] << 8) | bytes[i + 3];
  expect(bytes.sublist(1, 4), 'PNG'.codeUnits);
  return (at(16), at(20));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const clips = [
    Clip(id: 'a', sourcePath: 'a.mp4', name: 'a', durationMs: 10000, width: 1080, height: 1920,
        silences: [TimeRange(2000, 6000)]),
    Clip(id: 'b', sourcePath: 'b.mp4', name: 'b', durationMs: 5000, width: 1920, height: 1080),
  ];
  final project = Project.create('p').copyWith(clips: clips);

  test('a moment of the video points into the right original', () {
    final pieces = videoPieces(project, null);
    expect(piecesLength(pieces), project.editedDuration.inMilliseconds);
    final first = frameSource(pieces, 1000)!;
    expect((first.clip.id, first.sourceMs), ('a', 1000));
    // Після вирізаної паузи час оригіналу випереджає час ролика.
    final later = frameSource(pieces, pieces.first.endMs + 500)!;
    expect(later.clip.id, 'a');
    expect(later.sourceMs, greaterThan(5000));
    expect(frameSource(pieces, 999999)!.clip.id, 'b');
    expect(frameSource(const [], 0), isNull);
  });

  test('a wide frame is framed like in the render', () {
    final wide = frameArgs(clips[1], 1500, 'f.png');
    expect(wide[wide.indexOf('-ss') + 1], '1.500');
    expect(wide[wide.indexOf('-filter_complex') + 1], contains('boxblur'));
    expect(frameArgs(clips[0], 0, 'f.png').join(' '), isNot(contains('boxblur')));
  });

  test('the cover is a 1080x1920 PNG even with a very long word', () async {
    final frame = await blank(100, 100);
    for (final text in ['ДЕ КОВБАСА?', 'НАЙНЕЙМОВІРНІШОХОЛОДИЛЬНИКОВИЙДОПИТ', '']) {
      final bytes = await coverPng(frame: frame, text: text, position: CoverPosition.bottom);
      expect(pngSize(bytes), (1080, 1920));
    }
  });

  group('controller', () {
    late Directory root;
    late ProviderContainer c;
    late FakeRunner runner;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('zalet_cover_');
      final settingsFile = File(p.join(root.path, 'settings.json'));
      var settings = const AppSettings().withProjectsDir(root.path);
      for (final tool in Tool.values) {
        settings = settings.withTool(tool, '${tool.name}.exe');
      }
      await SettingsStore(settingsFile).save(settings);
      runner = FakeRunner(fakeMedia);
      claudeAnswer = (_) => const {
        'texts': ['де ковбаса?', 'Допит почався', 'ОРДЕР Є?'],
      };
      c = ProviderContainer(
        overrides: [
          settingsStoreProvider.overrideWithValue(SettingsStore(settingsFile)),
          processRunnerProvider.overrideWithValue(runner),
          claudeWorkDirProvider.overrideWithValue(p.join(root.path, 'claude')),
          promptDefaultsProvider.overrideWithValue((name) async => ''),
          imageDecoderProvider.overrideWithValue((bytes) => blank(1080, 1920)),
        ],
      );
      c.listen(projectControllerProvider, (_, _) {});
      c.listen(coverProvider, (_, _) {});
      c.listen(publicationProvider, (_, _) {});
      final projects = c.read(projectControllerProvider.notifier);
      await projects.create('Кіт');
      final video = File(p.join(root.path, 'a.mp4'))..writeAsStringSync('v');
      await projects.addFiles([video.path]);
      await projects.whenIdle();
      await c.read(publicationProvider.future);
    });

    tearDown(() async {
      claudeAnswer = (_) => const {};
      await c.read(publicationProvider.notifier).flush();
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

    test('three texts in capitals, a frame, and a saved cover', () async {
      final covers = c.read(coverProvider.notifier);
      await covers.writeTexts();
      expect(c.read(coverProvider).error, isNull);
      var publication = c.read(publicationProvider).value!;
      expect(publication.coverTexts, ['ДЕ КОВБАСА?', 'ДОПИТ ПОЧАВСЯ', 'ОРДЕР Є?']);

      await covers.writeTexts();
      expect(runner.lastStdin, contains('Не повторюй уже запропоноване: ДЕ КОВБАСА?'));

      await covers.loadFrame(2000);
      expect(c.read(coverProvider).frameMs, 2000, reason: c.read(coverProvider).error);
      expect(c.read(coverProvider).durationMs, greaterThan(0));

      c.read(publicationProvider.notifier).edit((x) => x.copyWith(cover: 2));
      final path = await covers.save();
      expect(path, endsWith(kCoverFile));
      expect(pngSize(File(path!).readAsBytesSync()), (1080, 1920));
      publication = Publication.fromJson(c.read(publicationProvider).value!.toJson());
      expect((publication.cover, publication.coverText), (2, 'ОРДЕР Є?'));
    });

    test('a failed frame is explained', () async {
      runner.handler = (exe, args, onLine) => out('', code: 1, stderr: 'broken file');
      await c.read(coverProvider.notifier).loadFrame(0);
      expect(c.read(coverProvider).error, contains('broken file'));
      expect(c.read(coverProvider).loadingFrame, isFalse);
    });
  });
}
