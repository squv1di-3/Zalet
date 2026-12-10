import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zalet/models/edit_plan.dart';
import 'package:zalet/models/publication.dart';
import 'package:zalet/models/zone.dart';
import 'package:zalet/services/rules_check.dart';
import 'package:zalet/state/review_controller.dart';
import 'package:zalet/models/reminder.dart';
import 'package:zalet/models/transcript.dart';
import 'package:zalet/services/censor.dart';
import 'package:zalet/services/post_process.dart';
import 'package:zalet/state/blur_controller.dart';
import 'package:zalet/state/plan_controller.dart';
import 'package:zalet/state/providers.dart';
import 'package:zalet/state/export_controller.dart';
import 'package:zalet/state/publish_controller.dart';
import 'package:zalet/state/reminder_controller.dart';

import 'fakes.dart';
import 'publish_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late PublishFixture f;
  setUp(() async {
    f = await PublishFixture.create();
    f.container.listen(exportProvider, (_, _) {});
    f.container.listen(reminderProvider, (_, _) {});
  });
  tearDown(() => f.dispose());

  /// Скільки разів ffmpeg склеював відео.
  int renders() => f.runner.calls.where((c) => c.contains('concat')).length;

  test('files and texts for the chosen platforms, video is rendered once', () async {
    f.container.read(publicationProvider.notifier).edit(
      (x) => x
          .withCaption(PublishPlatform.tiktok, 'Допит почався')
          .copyWith(platforms: {PublishPlatform.tiktok, PublishPlatform.shorts}),
    );
    final export = f.container.read(exportProvider.notifier);
    await export.export();
    final job = f.container.read(exportProvider);
    expect(job.error, isNull);
    expect(p.basename(job.folder!), endsWith('_Кіт допит'));
    List<String> files() => Directory(job.folder!).listSync().map((e) => p.basename(e.path)).toList()
      ..sort();
    expect(files(), ['shorts.mp4', 'shorts.txt', 'teaser.mp4', 'tiktok.mp4', 'tiktok.txt']);
    expect(File(p.join(job.folder!, 'tiktok.txt')).readAsStringSync(), 'Допит почався\n\n#zalet');
    expect(renders(), 1);

    await export.export();
    expect(renders(), 1);
  });

  test('a scheduled export keeps a reminder on disk', () async {
    final at = DateTime(2030, 1, 2, 18, 5);
    await f.container.read(exportProvider.notifier).export(at: at);
    await f.container.read(exportProvider.notifier).export(at: at);
    f.container.invalidate(reminderProvider);
    final saved = (await f.container.read(reminderProvider.future)).single;
    expect(saved.at, at);
    expect(saved.texts.keys, PublishPlatform.values);
    expect(saved.due(DateTime(2030, 1, 2, 18, 4)), isFalse);
    expect(saved.due(at), isTrue);
    expect(formatMoment(at), '02.01 о 18:05');
    await f.container.read(reminderProvider.notifier).remove(saved.id);
    expect(await f.container.read(reminderProvider.future), isEmpty);
  });

  test('watermark and beeps are added in one extra pass', () async {
    claudeAnswer = (_) => const {'start_sec': 900, 'reason': 'смішно'};
    final logo = File(p.join(f.root.path, 'logo.png'))..writeAsStringSync('png');
    f.container.listen(settingsProvider, (_, _) {});
    await f.container.read(settingsProvider.future);
    await f.container.read(settingsProvider.notifier).setLogo(path: logo.path, opacity: 0.5);
    final plan = (await f.container.read(editPlanProvider.future))!;
    final word = plan.subtitles.first.text.toLowerCase().replaceAll(RegExp(r'[,.!?]'), '');
    File(p.join(f.root.path, 'profanity.txt')).writeAsStringSync(word);
    f.container.read(publicationProvider.notifier).edit(
      (x) => x.copyWith(censor: true, watermark: true),
    );

    await f.container.read(exportProvider.notifier).export();
    expect(f.container.read(exportProvider).error, isNull);
    expect(f.container.read(exportProvider).notes, isEmpty);
    final post = f.runner.calls.firstWhere((c) => c.contains(logo.path));
    final graph = post[post.indexOf('-filter_complex') + 1];
    expect(graph, contains('colorchannelmixer=aa=0.500'));
    expect(graph, contains('sine=frequency=1000'));
    // Claude попросив 900-ту секунду: тизер не виходить за кінець відео.
    expect(
      f.container.read(publicationProvider).value!.teaserMs,
      clampTeaser(900000, plan.durationMs),
    );
  });

  test('a missing logo is a note, not a failure', () async {
    f.container.read(publicationProvider.notifier).edit(
      (x) => x.copyWith(watermark: true, teaser: false),
    );
    await f.container.read(exportProvider.notifier).export();
    final job = f.container.read(exportProvider);
    expect(job.error, isNull);
    expect(job.notes.single, contains('логотипа'));
  });

  test('blur: the list comes first, the main face is left alone', () async {
    f.container.listen(blurProvider, (_, _) {});
    f.container.read(publicationProvider.notifier).edit(
      (x) => x.copyWith(blur: true, teaser: false),
    );
    await f.container.read(exportProvider.notifier).export();
    expect(f.container.read(exportProvider).error, contains('Знайти обличчя й номери'));

    f.runner.handler = (exe, args, onLine) {
      if (!exe.startsWith('python')) return fakeMedia(exe, args, onLine);
      onLine?.call('progress=50');
      if (args.contains('detect')) {
        final at = args.indexOf('detect');
        File(args[at + 2])
          ..createSync(recursive: true)
          ..writeAsStringSync(
            jsonEncode({
              'key': args[at + 3],
              'tracks': [
                for (final (id, kind, size) in [(0, 'face', 300), (1, 'face', 60), (2, 'plate', 40)])
                  {
                    'id': id,
                    'kind': kind,
                    'from_ms': 0,
                    'to_ms': 900,
                    'boxes': [
                      [0, 10, 10, size, size],
                    ],
                  },
              ],
            }),
          );
      } else {
        File(args[args.indexOf('apply') + 3]).writeAsStringSync('blurred');
      }
      return out('');
    };
    await f.container.read(blurProvider.notifier).detect();
    expect(f.container.read(blurProvider).error, isNull);
    expect(f.container.read(publicationProvider).value!.blurSkip, {0});

    await f.container.read(exportProvider.notifier).export();
    final job = f.container.read(exportProvider);
    expect(job.error, isNull);
    expect(f.runner.calls.firstWhere((c) => c.contains('apply')).last, '1,2');
    expect(File(p.join(job.folder!, 'tiktok.mp4')).readAsStringSync(), 'blurred');
  });

  test('review: local warnings, frames for Claude and the forecast', () async {
    f.container.listen(reviewProvider, (_, _) {});
    claudeAnswer = (_) => const {
      'warnings': [
        {'kind': 'brand', 'second': 999, 'text': 'Логотип на футболці'},
      ],
      'summary': 'Коротше за попередні.',
      'weak': 'Хук.',
    };
    await f.container.read(reviewProvider.notifier).run();
    final review = f.container.read(reviewProvider);
    expect(review.error, isNull);
    expect(review.notes, isEmpty);
    expect(review.forecast, 'Коротше за попередні.');
    final brand = review.warnings!.singleWhere((w) => w.title == 'Чужий бренд у кадрі');
    final plan = (await f.container.read(editPlanProvider.future))!;
    expect(brand.atMs, plan.durationMs);
    final looked = f.runner.calls.where((c) => c.contains('Read(./**)'));
    expect(looked, hasLength(1));
    expect(File(p.join(f.root.path, 'claude', 'frame_4.jpg')).existsSync(), isTrue);
  });

  test('subtitles under the buttons and a long hook are warned about', () {
    const source = EditDecisions(segments: [SourceRange('a', 0, 9000)]);
    EditPlan plan(int bottom) => EditPlan(
      source: PlanSource(decisions: source, tempo: Tempo.medium, createdAt: DateTime(2026)),
      segments: const [
        PlanSegment(clipId: 'a', sourceStartMs: 0, sourceEndMs: 9000, outStartMs: 0),
      ],
      subtitles: const [
        SubtitleWord('Ось', 100, 900),
        SubtitleWord('мій', 1000, 1800),
        SubtitleWord('кіт.', 1900, 3200, lineBreakAfter: true),
      ],
      style: SubtitleStyle(bottomPercent: bottom),
    );
    List<String> titles(int bottom) => [
      for (final w in localChecks(plan(bottom), zones: kDefaultZones, uncensored: const []))
        w.title,
    ];
    expect(titles(28), ['Довгий хук']);
    expect(titles(8), contains('Субтитри в небезпечній зоні'));
    final zone = Zone.fromJson(const Zone('z', 1, 2, 3, 4).toJson());
    expect((zone.x, zone.height), (1, 4));
  });

  test('profanity words, masking and beep ranges', () {
    final list = parseWordList('# коментар\nсук*\n*йоб*\nбля\n');
    expect(isProfane('Сука,', list), isTrue);
    expect(isProfane('зайобаний', list), isTrue);
    expect(isProfane('рубля', list), isFalse);
    expect(isProfane('сумка', list), isFalse);
    expect(maskWord('Слово!'), 'С****!');
    expect(
      beepRanges(const [TimeRange(1000, 1300), TimeRange(1350, 1600), TimeRange(30, 200)]),
      const [TimeRange(0, 280), TimeRange(920, 1680)],
    );
  });

  test('nothing is exported without a platform', () async {
    f.container.read(publicationProvider.notifier).edit((x) => x.copyWith(platforms: {}));
    await f.container.read(exportProvider.notifier).export();
    expect(f.container.read(exportProvider).error, contains('платформу'));
  });
}
