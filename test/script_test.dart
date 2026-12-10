import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zalet/models/app_settings.dart';
import 'package:zalet/models/catalog.dart';
import 'package:zalet/models/idea.dart';
import 'package:zalet/models/project.dart';
import 'package:zalet/models/script.dart';
import 'package:zalet/services/edit_prompt.dart';
import 'package:zalet/services/project_store.dart';
import 'package:zalet/services/prompt_files.dart';
import 'package:zalet/services/script_prompt.dart';
import 'package:zalet/services/settings_store.dart';
import 'package:zalet/state/create_controller.dart';
import 'package:zalet/state/plan_controller.dart';
import 'package:zalet/state/project_controller.dart';
import 'package:zalet/state/providers.dart';
import 'package:zalet/state/script_controller.dart';

import 'fakes.dart';

const reply = {
  'title': 'Інтерв’ю з холодильником',
  'hooks': ['Холодильник мовчить уже годину', 'Кіт вимагає відповідей', 'ТИ ЩО З’ЇВ?'],
  'scenes': [
    {'start': 0, 'end': 2, 'shot': 'крупно', 'action': 'КІТ: Пояснюй.', 'screen_text': 'Ексклюзив',
      'ai_prompt': 'a cat holding a microphone, vertical 9:16'},
    {'start': 2, 'end': 7.5, 'shot': 'середній', 'action': 'Холодильник гуде.', 'screen_text': '',
      'ai_prompt': 'a humming fridge'},
  ],
  'cta': 'Підпишись, поки кіт не прийшов',
};

Future<String> fromAssets(String name) async => File('assets/prompts/$name').readAsStringSync();

void main() {
  late Directory root;

  setUp(() async => root = await Directory.systemTemp.createTemp('zalet_script_'));
  tearDown(() async {
    claudeAnswer = (_) => const {};
    for (var i = 0; ; i++) {
      try {
        return await root.delete(recursive: true);
      } on FileSystemException {
        if (i == 10) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
  });

  test('every format has its own template', () {
    final texts = {
      for (final f in IdeaFormat.values)
        PromptFiles.clean(File('assets/prompts/formats/${f.name}.md').readAsStringSync()),
    };
    expect(texts, hasLength(IdeaFormat.values.length));
    for (final t in texts) {
      expect(t, startsWith('Формат «'));
    }
    // Порожня біблія зі самими підказками не дає Claude нічого.
    expect(PromptFiles.clean(File('assets/prompts/channel_bible.md').readAsStringSync()), '');
    expect(
      PromptFiles.clean('﻿# Біблія\n\n## Персонажі\n<!-- підказка -->\nБаба Зіна\n\n## Стиль\n'),
      '## Персонажі\n\nБаба Зіна',
    );
  });

  test('prompt files are created once and user edits survive', () async {
    final files = PromptFiles(root.path, fromAssets);
    await files.ensureAll();
    expect(File(p.join(root.path, 'prompts', 'formats', 'top5.md')).existsSync(), isTrue);
    File(files.formatPath(IdeaFormat.meme)).writeAsStringSync('Мій власний шаблон');
    File(files.biblePath).writeAsStringSync('Баба Зіна каже «ой лишенько»');
    await files.ensureAll();
    expect(await files.format(IdeaFormat.meme), 'Мій власний шаблон');
    expect(await files.bible(), 'Баба Зіна каже «ой лишенько»');
  });

  test('prompt carries the idea, choices, template and bible', () {
    final idea = Idea.create().copyWith(
      text: 'Кіт-репортер',
      format: IdeaFormat.pov,
      tone: IdeaTone.cute,
      durationSec: 45,
      people: 4,
    );
    final prompt = buildScriptPrompt(idea: idea, template: 'ШАБЛОН', bible: 'БІБЛІЯ');
    for (final part in ['Кіт-репортер', 'POV', 'Мило', '45 с', '4 або більше', 'ШАБЛОН', 'БІБЛІЯ']) {
      expect(prompt, contains(part));
    }
    expect(scriptSchema()['required'], ['title', 'hooks', 'scenes', 'cta']);
  });

  test('script survives saving', () {
    final script = Script.fromJson(reply).copyWith(hook: 2);
    final idea = Idea.create().copyWith(text: 'x', script: script);
    final back = Idea.fromJson(idea.toJson()).script!;
    expect((back.title, back.chosenHook), ('Інтерв’ю з холодильником', 'ТИ ЩО З’ЇВ?'));
    expect(back.scenes.map((s) => (s.number, s.timing)), [(1, '0–2 с'), (2, '2–7.5 с')]);
    expect(back.scenes.first.screenText, 'Ексклюзив');
  });

  test('the montage request follows the script only when there is one', () {
    String prompt(Project project) =>
        buildEditPrompt(project: project, transcripts: const {}, catalog: const Catalog([]));
    final script = Script.fromJson(reply).copyWith(hook: 1);
    final with_ = prompt(Project.create('p', script: script));
    expect(with_, contains('у порядку його сцен'));
    expect(with_, contains('Хук: Кіт вимагає відповідей'));
    expect(with_, contains('Сцена 2 (2–7.5 с): Холодильник гуде.'));
    expect(prompt(Project.create('p')), isNot(contains('Сценарій')));
    expect(Project.fromJson(Project.create('p', script: script).toJson()).script!.hook, 1);
  });

  group('controller', () {
    late ProviderContainer c;
    late FakeRunner runner;

    setUp(() async {
      final settingsFile = File(p.join(root.path, 'settings.json'));
      var settings = const AppSettings().withProjectsDir(root.path);
      for (final tool in Tool.values) {
        settings = settings.withTool(tool, '${tool.name}.exe');
      }
      await SettingsStore(settingsFile).save(settings);
      runner = FakeRunner(fakeMedia);
      c = ProviderContainer(
        overrides: [
          settingsStoreProvider.overrideWithValue(SettingsStore(settingsFile)),
          processRunnerProvider.overrideWithValue(runner),
          claudeWorkDirProvider.overrideWithValue(p.join(root.path, 'claude')),
          promptDefaultsProvider.overrideWithValue(fromAssets),
        ],
      );
      c.listen(ideaControllerProvider, (_, _) {});
      c.listen(scriptControllerProvider, (_, _) {});
      await c.read(ideaControllerProvider.future);
      c.read(ideaControllerProvider.notifier).add();
    });
    tearDown(() async {
      await c.read(ideaControllerProvider.notifier).flush();
      c.dispose();
    });

    Idea idea() => c.read(ideaControllerProvider).value!.selected!;

    test('an empty idea is not sent to Claude', () async {
      expect(await c.read(scriptControllerProvider.notifier).generate(idea().id), isFalse);
      expect(c.read(scriptControllerProvider).error, 'Спершу опишіть ідею.');
      expect(runner.calls, isEmpty);
    });

    test('writes the script into the idea, using the edited files', () async {
      c.read(ideaControllerProvider.notifier).edit(idea().id, (i) => i.copyWith(text: 'Кіт'));
      File(p.join(root.path, 'channel_bible.md')).writeAsStringSync('Кота звуть Борис');
      claudeAnswer = (_) => reply;
      expect(await c.read(scriptControllerProvider.notifier).generate(idea().id), isTrue);
      expect(idea().script!.hooks, hasLength(3));
      expect(idea().script!.scenes, hasLength(2));
      expect(runner.lastStdin, contains('Кота звуть Борис'));
      expect(runner.lastStdin, contains('Формат «Скетч»'));
      expect(c.read(scriptControllerProvider).busyId, isNull);
    });

    test('«Змонтувати» creates the project once and keeps its script fresh', () async {
      c.listen(projectControllerProvider, (_, _) {});
      final projects = c.read(projectControllerProvider.notifier);
      final script = Script.fromJson(reply);
      final dir = await projects.openForScript(null, 'Кіт: інтерв’ю?', script);
      expect(p.basename(dir), startsWith('Кіт_ інтерв’ю_-'));
      expect((await const ProjectStore().load(dir))!.script!.title, script.title);
      await projects.close();

      final again = await projects.openForScript(dir, 'інша назва', script.copyWith(hook: 2));
      expect(again, dir);
      expect(c.read(projectControllerProvider)!.project.name, 'Кіт: інтерв’ю?');
      await projects.close();
      expect((await const ProjectStore().load(dir))!.script!.hook, 2);
    });

    test('empty answer and exhausted limit are explained', () async {
      c.read(ideaControllerProvider.notifier).edit(idea().id, (i) => i.copyWith(text: 'Кіт'));
      claudeAnswer = (_) => const {'title': '', 'hooks': [], 'scenes': [], 'cta': ''};
      final scripts = c.read(scriptControllerProvider.notifier);
      expect(await scripts.generate(idea().id), isFalse);
      expect(c.read(scriptControllerProvider).error, contains('порожній сценарій'));
      expect(idea().script, isNull);

      runner.handler = (exe, args, onLine) => out(
        '{"type":"result","is_error":true,"result":"Claude usage limit reached"}',
        code: 1,
      );
      expect(await scripts.generate(idea().id), isFalse);
      expect(c.read(scriptControllerProvider).limited, isTrue);
    });
  });
}
