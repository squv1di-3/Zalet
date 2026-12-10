import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:path/path.dart' as p;
import 'package:zalet/models/app_settings.dart';
import 'package:zalet/models/catalog.dart';
import 'package:zalet/models/edit_plan.dart';
import 'package:zalet/services/settings_store.dart';
import 'package:zalet/state/blur_controller.dart';
import 'package:zalet/state/plan_controller.dart';
import 'package:zalet/state/processing.dart';
import 'package:zalet/state/project_controller.dart';
import 'package:zalet/state/providers.dart';
import 'package:zalet/state/publish_controller.dart';
import 'package:zalet/state/render_controller.dart';
import 'package:zalet/state/script_controller.dart';

import 'fakes.dart';

/// Справжній проєкт на диску з одним кліпом і планом; програми підмінені.
class PublishFixture {
  PublishFixture._(this.root, this.runner, this.container);

  final Directory root;
  final FakeRunner runner;
  final ProviderContainer container;

  static Future<PublishFixture> create({List<Override> overrides = const []}) async {
    final root = await Directory.systemTemp.createTemp('zalet_publish_');
    final settingsFile = File(p.join(root.path, 'settings.json'));
    var settings = const AppSettings().withProjectsDir(root.path).withHashtags(['#zalet']);
    for (final tool in Tool.values) {
      settings = settings.withTool(tool, '${tool.name}.exe');
    }
    await SettingsStore(settingsFile).save(settings);
    final runner = FakeRunner(fakeMedia);
    String? clipId;
    final container = ProviderContainer(
      overrides: [
        settingsStoreProvider.overrideWithValue(SettingsStore(settingsFile)),
        processRunnerProvider.overrideWithValue(runner),
        claudeWorkDirProvider.overrideWithValue(p.join(root.path, 'claude')),
        promptDefaultsProvider.overrideWithValue((name) async => ''),
        subtitleFontProvider.overrideWith((ref) async => const [1]),
        blurScriptProvider.overrideWithValue(() async => '# скрипт'),
        wordDefaultsProvider.overrideWithValue(() async => '# тест\nдопит*\n'),
        catalogProvider.overrideWith(
          (ref) async => Catalog.parse(File('assets/catalog.json').readAsStringSync()),
        ),
        planSourceProvider.overrideWith(
          (ref, dir) async => clipId == null
              ? null
              : PlanSource(
                  decisions: EditDecisions(segments: [SourceRange(clipId, 0, 12000)]),
                  tempo: Tempo.medium,
                  createdAt: DateTime(2026, 12, 11),
                  clipIds: [clipId],
                ),
        ),
        ...overrides,
      ],
    );
    container.listen(projectControllerProvider, (_, _) {});
    container.listen(publicationProvider, (_, _) {});
    final projects = container.read(projectControllerProvider.notifier);
    await projects.create('Кіт: допит?');
    final video = File(p.join(root.path, 'a.mp4'))..writeAsStringSync('v');
    await projects.addFiles([video.path]);
    await projects.whenIdle();
    clipId = container.read(projectControllerProvider)!.project.clips.single.id;
    container.invalidate(planSourceProvider);
    await container.read(publicationProvider.future);
    return PublishFixture._(root, runner, container);
  }

  Future<void> dispose() async {
    claudeAnswer = (_) => const {};
    await container.read(publicationProvider.notifier).flush();
    await container.read(projectControllerProvider.notifier).close();
    container.dispose();
    for (var i = 0; ; i++) {
      try {
        await root.delete(recursive: true);
        return;
      } on FileSystemException {
        if (i == 10) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
  }
}
