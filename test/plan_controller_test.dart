import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zalet/models/app_settings.dart';
import 'package:zalet/models/catalog.dart';
import 'package:zalet/models/edit_plan.dart';
import 'package:zalet/services/plan_edit.dart';
import 'package:zalet/services/settings_store.dart';
import 'package:zalet/state/plan_controller.dart';
import 'package:zalet/state/project_controller.dart';
import 'package:zalet/state/providers.dart';

import 'fakes.dart';

void main() {
  late Directory root;
  late FakeRunner runner;
  late ProviderContainer c;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('zalet_plan_');
    final settingsFile = File(p.join(root.path, 'settings.json'));
    var settings = const AppSettings().withProjectsDir(p.join(root.path, 'projects'));
    for (final tool in Tool.values) {
      settings = settings.withTool(tool, '${tool.name}.exe');
    }
    await SettingsStore(settingsFile).save(settings);
    runner = FakeRunner(fakeMedia);
    c = ProviderContainer(overrides: [
      settingsStoreProvider.overrideWithValue(SettingsStore(settingsFile)),
      processRunnerProvider.overrideWithValue(runner),
      catalogProvider.overrideWith(
          (ref) async => Catalog.parse(File('assets/catalog.json').readAsStringSync())),
      claudeWorkDirProvider.overrideWithValue(p.join(root.path, 'claude')),
    ]);
    c.listen(projectControllerProvider, (_, _) {});
    c.listen(planControllerProvider, (_, _) {});
    c.listen(editPlanProvider, (_, _) {});
  });

  tearDown(() async {
    c.dispose();
    claudeAnswer = (_) => const {
          'segments': [], 'dropped': [], 'fixes': [], 'effects': [], 'sfx': [], 'notes': ''};
    for (var i = 0; ; i++) {
      try {
        return await root.delete(recursive: true);
      } on FileSystemException {
        if (i == 10) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
  });

  /// Проєкт з одним проаналізованим кліпом (12,48 с, паузи з fakes.dart).
  Future<ProjectSession> ready() async {
    final controller = c.read(projectControllerProvider.notifier);
    await controller.create('План');
    final raw = File(p.join(root.path, 'raw', 'a.mp4'))..createSync(recursive: true);
    raw.writeAsStringSync('raw');
    await controller.addFiles([raw.path]);
    await controller.whenIdle();
    final ProjectSession? session = c.read(projectControllerProvider);
    return session!;
  }

  Future<EditPlan> plan() async {
    final EditPlan? plan = await c.read(editPlanProvider.future);
    return plan!;
  }

  test('plan without Claude: saved, built, no Claude call', () async {
    final session = await ready();
    expect(await c.read(planControllerProvider.notifier).generate(useClaude: false), isTrue);
    expect(runner.calls.where((call) => call.first == 'claude.exe'), isEmpty);
    expect(File(p.join(session.dir, 'edit_plan.json')).existsSync(), isTrue);
    final built = await plan();
    expect(built.source.byClaude, isFalse);
    // 12,48 с мінус паузи 3,8 с.
    expect(built.durationMs, 12480 - 3800);
    expect(built.subtitles.map((w) => w.text), ['Привіт,', 'друзі.', 'Сьогодні', 'кава']);
  });

  test('plan from Claude: only text is sent, answer becomes the plan', () async {
    final session = await ready();
    final id = session.project.clips.single.id;
    claudeAnswer = (_) => {
          'segments': [
            {'clip_id': id, 'start': 2.4, 'end': 4.0},
          ],
          'dropped': [
            {'clip_id': id, 'start': 0.8, 'end': 2.0, 'reason': 'слабкий початок'},
          ],
          'fixes': [
            {'clip_id': id, 'word': 3, 'text': 'каву'},
          ],
          'effects': [
            {'id': 'punch_in', 'clip_id': id, 'at': 3.3},
          ],
          'sfx': [],
          'notes': 'Почав одразу з суті.',
        };
    expect(await c.read(planControllerProvider.notifier).generate(useClaude: true), isTrue);
    final prompt = runner.lastStdin!;
    expect(prompt, contains('Сьогодні кава'));
    expect(prompt, isNot(contains('a.mp4')));
    expect(runner.calls.last, containsAll(['-p', '--json-schema']));

    final built = await plan();
    expect(built.source.byClaude, isTrue);
    expect(built.source.model, 'claude-sonnet-5-5');
    expect(built.subtitles.map((w) => w.text), ['Сьогодні', 'каву']);
    expect(built.effects.single.id, 'punch_in');
    expect(built.dropped.single.reason, 'слабкий початок');

    // Нова мінімальна пауза: план перебудовується без нового запиту.
    final claudeCalls = runner.calls.where((call) => call.first == 'claude.exe').length;
    c.read(projectControllerProvider.notifier).setTempo(Tempo.calm);
    final rebuilt = await plan();
    expect(rebuilt.segments.first.sourceStartMs, 2500 - 150);
    expect(runner.calls.where((call) => call.first == 'claude.exe').length, claudeCalls);

    final saved = jsonDecode(File(p.join(session.dir, 'edit_plan.json')).readAsStringSync()) as Map;
    expect((saved['decisions'] as Map)['notes'], 'Почав одразу з суті.');
  });

  test('a useless answer is sent back to Claude once with the reason', () async {
    final session = await ready();
    final id = session.project.clips.single.id;
    var asked = 0;
    claudeAnswer = (_) => ++asked == 1
        ? {'segments': [{'clip_id': id, 'start': 0.0, 'end': 0.1}], 'dropped': [], 'fixes': [],
            'effects': [], 'sfx': [], 'notes': ''}
        : {'segments': [{'clip_id': id, 'start': 0.9, 'end': 4.2}], 'dropped': [], 'fixes': [],
            'effects': [], 'sfx': [], 'notes': ''};
    expect(await c.read(planControllerProvider.notifier).generate(useClaude: true), isTrue);
    expect(asked, 2);
    expect(runner.lastStdin, contains('Твоя попередня відповідь не підійшла'));
  });

  test('usage limit: message, nothing saved, plan without Claude still works', () async {
    final session = await ready();
    runner.handler = (exe, args, onLine) => p.basename(exe).startsWith('claude')
        ? out(jsonEncode({'is_error': true, 'subtype': 'success',
            'result': 'Claude AI usage limit reached · resets 5pm'}), code: 1)
        : fakeMedia(exe, args, onLine);
    final planner = c.read(planControllerProvider.notifier);
    expect(await planner.generate(useClaude: true), isFalse);
    final job = c.read(planControllerProvider);
    expect(job.limited, isTrue);
    expect(job.error, contains('Оновиться: 5pm'));
    expect(File(p.join(session.dir, 'edit_plan.json')).existsSync(), isFalse);
    expect(await planner.generate(useClaude: false), isTrue);
    expect(c.read(planControllerProvider).error, isNull);
  });

  test('Claude is not asked while clips are still being analysed', () async {
    await c.read(projectControllerProvider.notifier).create('Рано');
    final raw = File(p.join(root.path, 'raw', 'b.mp4'))..createSync(recursive: true);
    raw.writeAsStringSync('raw');
    await c.read(projectControllerProvider.notifier).addFiles([raw.path]);
    expect(await c.read(planControllerProvider.notifier).generate(useClaude: true), isFalse);
    expect(c.read(planControllerProvider).error, contains('ще аналізуються'));
    await c.read(projectControllerProvider.notifier).whenIdle();
  });

  test('manual edits rebuild the plan and can be undone', () async {
    await ready();
    final controller = c.read(planControllerProvider.notifier);
    await controller.generate(useClaude: false);
    final first = await plan();
    expect(controller.canUndo, isFalse);

    await controller.edit((d) => setMusic(d, 'music_calm'));
    expect((await plan()).music, 'music_calm');
    final piece = first.segments.first;
    await controller.edit((d) => removeSegment(d, piece));
    final cut = await plan();
    expect(cut.durationMs, lessThan(first.durationMs));
    expect(cut.dropped.single.reason, 'Прибрано вручну');
    expect(cut.music, 'music_calm');

    // Правка, після якої не лишилося б нічого, не зберігається.
    await controller.edit((d) => d.copyWith(segments: const []));
    expect(c.read(planControllerProvider).error, 'У плані немає жодного шматка відео');
    expect((await plan()).durationMs, cut.durationMs);

    await controller.undo();
    expect((await plan()).durationMs, first.durationMs);
    await controller.undo();
    expect((await plan()).music, isNull);
    expect(controller.canUndo, isFalse);
  });
}
