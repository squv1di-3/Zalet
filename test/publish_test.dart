import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zalet/models/app_settings.dart';
import 'package:zalet/models/publication.dart';
import 'package:zalet/services/caption_prompt.dart';
import 'package:zalet/services/settings_store.dart';
import 'package:zalet/state/plan_controller.dart';
import 'package:zalet/state/project_controller.dart';
import 'package:zalet/state/providers.dart';
import 'package:zalet/state/publish_controller.dart';
import 'package:zalet/state/script_controller.dart';

import 'fakes.dart';

Map<String, Object?> texts(String mood) => {
  'tiktok': '$mood тікток',
  'reels': '$mood рілс',
  'shorts': '$mood шортс',
};

final reply = {
  'captions': {'funny': texts('смішно'), 'intrigue': texts('таємно'), 'short': texts('коротко')},
  'hashtags': ['#кіт', 'кухня', '#МійКанал'],
};

void main() {
  test('hashtags are cleaned and never repeat', () {
    expect(parseHashtags(' #Кіт, кухня;#кіт  #!!! топ_5 '), ['#Кіт', '#кухня', '#топ_5']);
  });

  test('what goes to the clipboard: caption, then permanent and own tags', () {
    final publication = Publication.fromJson(reply).copyWith(style: CaptionStyle.intrigue);
    expect(
      publication.fullText(PublishPlatform.reels, ['#мійканал']),
      'таємно рілс\n\n#мійканал #кіт #кухня',
    );
    final edited = publication.withCaption(PublishPlatform.reels, 'своє');
    expect(Publication.fromJson(edited.toJson()).caption(PublishPlatform.reels), 'своє');
    expect(edited.captions[CaptionStyle.funny], publication.captions[CaptionStyle.funny]);
  });

  test('the request has the words of the video and the permanent tags', () {
    final prompt = buildCaptionPrompt(
      title: 'Допит',
      spoken: 'де ковбаса',
      durationSec: 21,
      bible: 'Кота звуть Борис',
      permanentTags: ['#мійканал'],
      hook: 'Де вона?',
    );
    for (final part in ['Допит', 'де ковбаса', '21 с', 'Борис', '#мійканал', 'Хук: Де вона?']) {
      expect(prompt, contains(part));
    }
    expect(captionSchema()['required'], ['captions', 'hashtags']);
  });

  group('controller', () {
    late Directory root;
    late ProviderContainer c;
    late FakeRunner runner;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('zalet_publish_');
      final settingsFile = File(p.join(root.path, 'settings.json'));
      var settings = const AppSettings().withProjectsDir(root.path).withHashtags(['#мійканал']);
      for (final tool in Tool.values) {
        settings = settings.withTool(tool, '${tool.name}.exe');
      }
      await SettingsStore(settingsFile).save(settings);
      runner = FakeRunner(fakeMedia);
      claudeAnswer = (_) => reply;
      c = ProviderContainer(
        overrides: [
          settingsStoreProvider.overrideWithValue(SettingsStore(settingsFile)),
          processRunnerProvider.overrideWithValue(runner),
          claudeWorkDirProvider.overrideWithValue(p.join(root.path, 'claude')),
          promptDefaultsProvider.overrideWithValue((name) async => ''),
        ],
      );
      c.listen(projectControllerProvider, (_, _) {});
      c.listen(captionProvider, (_, _) {});
      await c.read(projectControllerProvider.notifier).create('Кіт');
    });

    tearDown(() async {
      claudeAnswer = (_) => const {};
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

    test('captions are saved in the project and come back', () async {
      await c.read(captionProvider.notifier).generate();
      expect(c.read(captionProvider).error, isNull);
      var publication = await c.read(publicationProvider.future);
      expect(publication.caption(PublishPlatform.shorts), 'смішно шортс');
      expect(publication.hashtags, ['#кіт', '#кухня']); // постійний не дублюється
      expect(runner.lastStdin, contains('#мійканал'));

      await c.read(publicationProvider.notifier).flush();
      final dir = c.read(projectControllerProvider)!.dir;
      expect(File(p.join(dir, kPublishFile)).existsSync(), isTrue);

      c.invalidate(publicationProvider);
      publication = await c.read(publicationProvider.future);
      expect(publication.caption(PublishPlatform.tiktok), 'смішно тікток');
    });

    test('an empty answer is explained and nothing is lost', () async {
      c.listen(publicationProvider, (_, _) {});
      await c.read(publicationProvider.future);
      c.read(publicationProvider.notifier).edit((x) => x.copyWith(hashtags: ['#своє']));
      claudeAnswer = (_) => const {};
      await c.read(captionProvider.notifier).generate();
      expect(c.read(captionProvider).error, contains('не повернув'));
      expect(c.read(publicationProvider).value!.hashtags, ['#своє']);
    });
  });
}
