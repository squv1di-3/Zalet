import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zalet/models/app_settings.dart';
import 'package:zalet/models/idea.dart';
import 'package:zalet/services/idea_store.dart';
import 'package:zalet/services/settings_store.dart';
import 'package:zalet/state/create_controller.dart';
import 'package:zalet/state/providers.dart';

import 'fakes.dart';

void main() {
  late Directory root;

  setUp(() async => root = await Directory.systemTemp.createTemp('zalet_ideas_'));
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

  Future<ProviderContainer> container() async {
    final settingsFile = File(p.join(root.path, 'settings.json'));
    var settings = const AppSettings().withProjectsDir(root.path);
    for (final tool in Tool.values) {
      settings = settings.withTool(tool, '${tool.name}.exe');
    }
    await SettingsStore(settingsFile).save(settings);
    final c = ProviderContainer(
      overrides: [
        settingsStoreProvider.overrideWithValue(SettingsStore(settingsFile)),
        processRunnerProvider.overrideWithValue(FakeRunner(fakeMedia)),
        ideaSaveDelayProvider.overrideWithValue(const Duration(milliseconds: 20)),
      ],
    );
    c.listen(ideaControllerProvider, (_, _) {});
    await c.read(ideaControllerProvider.future);
    return c;
  }

  IdeaBank bank(ProviderContainer c) => c.read(ideaControllerProvider).value!;

  test('title is the first line of the idea', () {
    final idea = Idea.create();
    expect((idea.title, idea.isEmpty), ('Нова ідея', true));
    expect(idea.copyWith(text: '  Кіт-репортер \nдеталі').title, 'Кіт-репортер');
    expect(Idea.create().id, isNot(Idea.create().id));
  });

  test('ideas are saved by themselves and come back with all choices', () async {
    final c = await container();
    final controller = c.read(ideaControllerProvider.notifier);
    controller.add();
    final id = bank(c).selectedId!;
    controller.edit(
      id,
      (i) => i.copyWith(
        text: 'Кіт веде інтерв’ю',
        format: IdeaFormat.pov,
        tone: IdeaTone.darkHumor,
        durationSec: 45,
        people: 3,
        location: 'Кухня',
      ),
    );
    // Без flush: чекаємо, доки спрацює таймер і файл запишеться.
    for (var i = 0; i < 100 && bank(c).savedAt == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(bank(c).savedAt, isNotNull, reason: bank(c).message);
    c.dispose();

    final again = await container();
    final idea = bank(again).ideas.single;
    expect(idea.text, 'Кіт веде інтерв’ю');
    expect(
      (idea.format, idea.tone, idea.durationSec, idea.people, idea.location),
      (IdeaFormat.pov, IdeaTone.darkHumor, 45, 3, 'Кухня'),
    );
    again.dispose();
  });

  test('one empty idea at a time; newest first; delete moves the selection', () async {
    final c = await container();
    final controller = c.read(ideaControllerProvider.notifier);
    controller.add();
    controller.add();
    expect(bank(c).ideas, hasLength(1));
    final first = bank(c).selectedId!;
    controller.edit(first, (i) => i.copyWith(text: 'перша'));
    controller.add();
    expect(bank(c).ideas.map((i) => i.title), ['Нова ідея', 'перша']);
    controller.delete(bank(c).selectedId!);
    expect(bank(c).selected!.title, 'перша');
    controller.delete(first);
    expect(bank(c).ideas, isEmpty);
    expect(bank(c).selected, isNull);
    await controller.flush();
    expect((await IdeaStore(root.path).load()).ideas, isEmpty);
    c.dispose();
  });

  test('flush writes at once, without waiting for the timer', () async {
    final c = await container();
    final controller = c.read(ideaControllerProvider.notifier);
    controller.add();
    controller.edit(bank(c).selectedId!, (i) => i.copyWith(text: 'перед виходом'));
    await controller.flush();
    expect((await IdeaStore(root.path).load()).ideas.single.text, 'перед виходом');
    c.dispose();
  });

  test('a damaged file is set aside, never silently replaced by an empty bank', () async {
    File(p.join(root.path, kIdeasFile)).writeAsStringSync('{broken');
    final c = await container();
    expect(bank(c).ideas, isEmpty);
    expect(bank(c).message, contains('Файл ідей пошкоджений'));
    final copy = root.listSync().whereType<File>().singleWhere(
      (f) => p.basename(f.path).startsWith('ideas.broken-'),
    );
    expect(copy.readAsStringSync(), '{broken');
    c.dispose();
  });
}
