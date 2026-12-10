import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zalet/models/app_settings.dart';
import 'package:zalet/models/catalog.dart';
import 'package:zalet/models/project.dart';
import 'package:zalet/services/settings_store.dart';
import 'package:zalet/state/plan_controller.dart';
import 'package:zalet/state/project_controller.dart';
import 'package:zalet/state/providers.dart';
import 'package:zalet/state/render_controller.dart';

import 'fakes.dart';

void main() {
  late Directory root;
  late FakeRunner runner;
  late ProviderContainer c;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('zalet_rc_');
    final settingsFile = File(p.join(root.path, 'settings.json'));
    var settings = const AppSettings().withProjectsDir(p.join(root.path, 'projects'));
    for (final tool in Tool.values) {
      settings = settings.withTool(tool, '${tool.name}.exe');
    }
    await SettingsStore(settingsFile).save(settings);
    runner = FakeRunner(fakeMedia);
    c = ProviderContainer(
      overrides: [
        settingsStoreProvider.overrideWithValue(SettingsStore(settingsFile)),
        processRunnerProvider.overrideWithValue(runner),
        catalogProvider.overrideWith(
          (ref) async => Catalog.parse(File('assets/catalog.json').readAsStringSync()),
        ),
        subtitleFontProvider.overrideWith((ref) async => const [7, 7, 7]),
      ],
    );
    c.listen(projectControllerProvider, (_, _) {});
    c.listen(renderControllerProvider, (_, _) {});
    c.listen(resumableRenderProvider, (_, _) {});
  });

  tearDown(() async {
    c.dispose();
    fakeWorkingDirectory = null;
    for (var i = 0; ; i++) {
      try {
        return await root.delete(recursive: true);
      } on FileSystemException {
        if (i == 10) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
  });

  Future<ProjectSession> ready({bool plan = true}) async {
    final controller = c.read(projectControllerProvider.notifier);
    await controller.create('Кава: вдома?');
    final raw = File(p.join(root.path, 'raw', 'a.mp4'))..createSync(recursive: true);
    raw.writeAsStringSync('raw');
    await controller.addFiles([raw.path]);
    await controller.whenIdle();
    if (plan) await c.read(planControllerProvider.notifier).generate(useClaude: false);
    final ProjectSession? session = c.read(projectControllerProvider);
    return session!;
  }

  List<List<String>> ffmpegRenders() =>
      runner.calls.where((call) => call.contains('-/filter_complex')).toList();

  test('without a plan asks to make one', () async {
    await ready(plan: false);
    expect(await c.read(renderControllerProvider.notifier).render(), isNull);
    expect(c.read(renderControllerProvider).error, 'Спершу зробіть план монтажу.');
  });

  test('renders from originals into export with a safe file name', () async {
    final session = await ready();
    final output = await c.read(renderControllerProvider.notifier).render();
    expect(output, startsWith(p.join(session.dir, 'export', 'Кава вдома 20')));
    expect(output, endsWith('.mp4'));
    expect(File(output!).existsSync(), isTrue);
    final job = c.read(renderControllerProvider);
    expect((job.busy, job.error, job.output), (false, null, output));

    final renders = ffmpegRenders();
    expect(renders, isNotEmpty);
    // Рендер з оригіналу, не з proxy.
    for (final call in renders) {
      expect(call[call.indexOf('-i') + 1], p.join(root.path, 'raw', 'a.mp4'));
    }
    expect(runner.lastWorkingDirectory, startsWith(p.join(session.dir, 'render')));
    expect(await c.read(resumableRenderProvider.future), isNull);
  });

  test('a broken render is offered to continue and then continues', () async {
    await ready();
    runner.handler = (exe, args, onLine) => args.last.contains('part_001')
        ? out('', code: 1, stderr: 'No space left on device')
        : fakeMedia(exe, args, onLine);
    final plan = await c.read(editPlanProvider.future);
    expect(plan!.segments.length, greaterThan(1), reason: 'для тесту потрібні хоча б 2 частини');

    expect(await c.read(renderControllerProvider.notifier).render(), isNull);
    expect(c.read(renderControllerProvider).error, contains('No space left on device'));
    final journal = await c.read(resumableRenderProvider.future);
    expect(journal!.done, {0});

    runner.handler = fakeMedia;
    final before = ffmpegRenders().length;
    expect(await c.read(renderControllerProvider.notifier).render(), journal.output);
    // Перша частина вже готова: рендеряться тільки решта.
    expect(ffmpegRenders().length - before, plan.segments.length - 1);
    expect(await c.read(resumableRenderProvider.future), isNull);
  });

  test('missing ffmpeg is a readable error', () async {
    await ready();
    runner.handler = (exe, args, onLine) => args.contains('-/filter_complex')
        ? throw const ProcessException('ffmpeg.exe', [], 'не знайдено')
        : fakeMedia(exe, args, onLine);
    expect(await c.read(renderControllerProvider.notifier).render(), isNull);
    expect(c.read(renderControllerProvider).error, startsWith('Не вдалося запустити ffmpeg'));
  });

  test('export path strips characters Windows does not allow', () {
    expect(
      p.basename(exportPath(_session('a<b>:c/d?'), DateTime(2026, 12, 10, 9, 5))),
      'abcd 2026-12-10 09-05.mp4',
    );
    expect(
      p.basename(exportPath(_session('???'), DateTime(2026, 1, 2, 3, 4))),
      'Відео 2026-01-02 03-04.mp4',
    );
  });
}

ProjectSession _session(String name) => ProjectSession(
  dir: r'D:\P\x',
  project: Project(id: 'p', name: name, createdAt: DateTime(2026), updatedAt: DateTime(2026)),
);
