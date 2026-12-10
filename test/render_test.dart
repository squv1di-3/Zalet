import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zalet/models/edit_plan.dart';
import 'package:zalet/services/json_file.dart';
import 'package:zalet/services/media_tools.dart';
import 'package:zalet/services/process_runner.dart';
import 'package:zalet/services/render_graph.dart';
import 'package:zalet/services/renderer.dart';

EditPlan demoPlan({List<PlacedCue> effects = const [], int secondEnd = 9880}) => EditPlan(
  source: PlanSource(
    decisions: const EditDecisions(segments: [SourceRange('a', 2820, 4600)]),
    tempo: Tempo.medium,
    createdAt: DateTime(2026, 12, 10),
    clipIds: const ['a', 'b'],
  ),
  segments: [
    const PlanSegment(clipId: 'a', sourceStartMs: 2820, sourceEndMs: 4600, outStartMs: 0),
    PlanSegment(clipId: 'b', sourceStartMs: 7830, sourceEndMs: secondEnd, outStartMs: 1780),
  ],
  subtitles: const [
    SubtitleWord('Кава', 100, 900, lineBreakAfter: true),
    SubtitleWord('вдома', 2000, 2600, lineBreakAfter: true),
  ],
  effects: effects,
);

const vertical = (path: r'D:\raw\a.mp4', width: 1080, height: 1920, hasAudio: true);
const wide = (path: r'D:\raw\b.mp4', width: 1920, height: 1080, hasAudio: false);

/// Як справжній ffmpeg: пише вихідний файл у робочу папку, вміє падати
/// на потрібній частині й чекати, доки рендер не скасують.
class RenderFake implements ProcessRunner {
  final calls = <List<String>>[];
  String? failOn;
  Completer<void>? hold;

  @override
  Future<ProcessOutput> run(
    String executable,
    List<String> arguments, {
    Duration timeout = const Duration(seconds: 30),
    String? stdin,
    Map<String, String>? environment,
    bool includeParentEnvironment = true,
    String? workingDirectory,
    void Function(String line)? onStdoutLine,
    void Function(String line)? onStderrLine,
    Future<void>? cancel,
    Future<void>? stop,
  }) async {
    final fake = this;
    fake.calls.add(arguments);
    final output = arguments.last;
    if (fake.hold != null) {
      final stopped = await Future.any([
        fake.hold!.future.then((_) => false),
        if (cancel != null) cancel.then((_) => true),
      ]);
      if (stopped) {
        return const ProcessOutput(exitCode: -1, stdout: '', stderr: '', cancelled: true);
      }
    }
    if (fake.failOn != null && output.contains(fake.failOn!)) {
      return const ProcessOutput(exitCode: 1, stdout: '', stderr: 'Conversion failed!');
    }
    onStdoutLine?.call('out_time_us=500000');
    File(p.join(workingDirectory!, output)).writeAsStringSync('video');
    return const ProcessOutput(exitCode: 0, stdout: '', stderr: '');
  }
}

void main() {
  group('split and graph', () {
    test('parts are counted in frames from the start, so rounding does not add up', () {
      final parts = splitPlan(
        demoPlan(effects: const [PlacedCue('punch_in', 1700, 500), PlacedCue('sfx_x', 0, 100)]),
        {'a': vertical, 'b': wide},
      );
      expect(parts.map((p) => (p.startFrame, p.frames)), [(0, 53), (53, 62)]);
      expect(parts[1].outStartMs, 1767);
      expect(parts.last.outEndMs, 3833);
      expect(parts[1].name, 'part_001');
      // Ефект на стику потрапляє в обидві частини, з часом відносно частини.
      expect(parts[0].effects.map((e) => (e.id, e.atMs)), [('punch_in', 1700)]);
      expect(parts[1].effects.map((e) => (e.id, e.atMs)), [('punch_in', -67)]);
    });

    test('unknown clips are skipped', () {
      expect(splitPlan(demoPlan(), {'a': vertical}), hasLength(1));
    });

    test('vertical video is cropped, wide video sits over its blurred copy', () {
      final parts = splitPlan(demoPlan(), {'a': vertical, 'b': wide});
      final v = partGraph(parts[0], assFile: 'parts/part_000.ass');
      expect(v, contains('scale=1080:1920:force_original_aspect_ratio=increase,crop=1080:1920'));
      expect(v, isNot(contains('boxblur')));
      expect(v, contains('trim=end_frame=53'));
      expect(v, contains("subtitles='parts/part_000.ass':fontsdir='fonts'"));
      expect(v, contains('atrim=end_sample=${53 * 1600}'));
      expect(v, contains('[0:a]aresample=48000'));

      final w = partGraph(parts[1]);
      expect(w, contains('boxblur'));
      expect(w, contains('overlay=(W-w)/2:(H-h)/2'));
      expect(w, isNot(contains('subtitles=')));
      // У кліпі без звуку — тиша рівно на довжину частини.
      expect(w, contains('anullsrc=r=48000:cl=stereo,atrim=end_sample=${62 * 1600}[a]'));
    });

    test('effects become zoom, shift and brightness expressions', () {
      final fx = effectExpressions(const [
        PlacedCue('punch_in', 1000, 500),
        PlacedCue('shake', 2000, 400),
        PlacedCue('flash', 0, 250),
      ]);
      expect(fx.zoom, '0.15*between(t,1.000,1.500)+0.06*between(t,2.000,2.400)');
      expect(fx.x, contains('sin(t*71)'));
      expect(fx.bright, '0.45*between(t,0.000,0.250)*(1-(t-0.000)/0.250)');
      final none = effectExpressions(const []);
      expect((none.zoom, none.x, none.y, none.bright), ('0', '0', '0', '0'));

      final part = splitPlan(demoPlan(effects: const [PlacedCue('zoom_in', 200, 1200)]), {
        'a': vertical,
        'b': wide,
      })[0];
      final g = partGraph(part);
      expect(g, contains("scale=w='2*trunc(1080*(1+0.12*clip((t-0.200)/1.200,0,1))/2)'"));
      expect(g, contains('eval=frame'));
      expect(g, isNot(contains('eq=brightness=')));
    });

    test('ffmpeg arguments: seek in the original, PCM inside parts, copy on concat', () {
      final part = splitPlan(demoPlan(), {'a': vertical, 'b': wide})[1];
      final args = partArgs(part, graphFile: 'g.txt', output: 'parts/part_001.mkv.part');
      expect(args.sublist(args.indexOf('-ss'), args.indexOf('-ss') + 6), [
        '-ss',
        '7.830',
        '-t',
        '3.067',
        '-i',
        r'D:\raw\b.mp4',
      ]);
      expect(args, containsAllInOrder(['-/filter_complex', 'g.txt', '-c:v', 'libx264']));
      expect(args, containsAllInOrder(['-c:a', 'pcm_s16le', '-progress', 'pipe:1']));
      expect(args.last, 'parts/part_001.mkv.part');
      final concat = concatArgs(listFile: 'concat.txt', output: 'x.mp4.part');
      expect(concat, containsAllInOrder(['-c:v', 'copy', '-c:a', 'aac']));
      expect(concat, contains('+faststart'));
    });

    test('near 9:16 video counts as vertical', () {
      expect(isNearVertical(1080, 1920), isTrue);
      expect(isNearVertical(1080, 1350), isFalse); // 4:5
      expect(isNearVertical(0, 0), isTrue);
    });
  });

  group('renderer', () {
    late Directory root;
    late String renderRoot;
    late String output;
    late RenderFake fake;
    late List<RenderPart> parts;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('zalet_render_');
      final a = File(p.join(root.path, 'a.mp4'))..writeAsStringSync('a');
      final b = File(p.join(root.path, 'b.mp4'))..writeAsStringSync('b');
      renderRoot = p.join(root.path, 'render');
      output = p.join(root.path, 'export', 'Кава.mp4');
      fake = RenderFake();
      parts = splitPlan(demoPlan(), {
        'a': (path: a.path, width: 1080, height: 1920, hasAudio: true),
        'b': (path: b.path, width: 1920, height: 1080, hasAudio: false),
      });
    });
    tearDown(() => root.delete(recursive: true));

    Future<String> render({
      EditPlan? plan,
      List<RenderPart>? use,
      Future<void>? cancel,
      List<RenderProgress>? progress,
    }) => Renderer(fake, ffmpeg: 'ffmpeg.exe').render(
      plan: plan ?? demoPlan(),
      parts: use ?? parts,
      renderRoot: renderRoot,
      output: output,
      fontBytes: const [1, 2, 3],
      fontFileName: 'Unbounded-Bold.ttf',
      fontFamily: 'Unbounded',
      cancel: cancel,
      onProgress: progress?.add,
    );

    test('renders parts, glues them and cleans up', () async {
      final progress = <RenderProgress>[];
      expect(await render(progress: progress), output);
      expect(File(output).readAsStringSync(), 'video');
      expect(File('$output.part').existsSync(), isFalse);
      expect(fake.calls.map((c) => c.last), [
        'parts/part_000.mkv.part',
        'parts/part_001.mkv.part',
        '$output.part',
      ]);

      final dir = Directory(renderRoot).listSync().single.path;
      final journal = RenderJournal.fromJson(
        (await readJsonWithBackup(File(p.join(dir, Renderer.journalName))))!,
      );
      expect(journal.finished, isTrue);
      expect(journal.done, {0, 1});
      expect(Directory(p.join(dir, 'parts')).existsSync(), isFalse);
      expect(File(p.join(dir, 'fonts', 'Unbounded-Bold.ttf')).readAsBytesSync(), [1, 2, 3]);
      expect(
        File(p.join(dir, 'concat.txt')).readAsStringSync(),
        "file 'parts/part_000.mkv'\nfile 'parts/part_001.mkv'\n",
      );

      final values = progress.map((e) => e.value).toList();
      expect(values, orderedEquals([...values]..sort()));
      expect(progress.last.value, 1);
      expect(progress.map((e) => e.message), contains('Частина 2 з 2'));
      // Готовий рендер не пропонується продовжити.
      expect(await Renderer.findResumable(renderRoot, planHash(demoPlan(), parts)), isNull);
    });

    test('after a failure only the unfinished part is rendered again', () async {
      fake.failOn = 'part_001';
      await expectLater(
        render(),
        throwsA(
          isA<MediaException>().having(
            (e) => e.message,
            'message',
            contains('частину 2: Conversion failed!'),
          ),
        ),
      );
      expect(File(output).existsSync(), isFalse);

      final journal = await Renderer.findResumable(renderRoot, planHash(demoPlan(), parts));
      expect(journal!.done, {0});
      expect(journal.parts, 2);

      fake
        ..failOn = null
        ..calls.clear();
      // Навіть якщо назва файлу тепер інша, продовження пише в перший.
      expect(await render(), output);
      expect(fake.calls.map((c) => c.last), ['parts/part_001.mkv.part', '$output.part']);
      expect(Directory(renderRoot).listSync(), hasLength(1));
    });

    test('a changed plan starts a new render', () async {
      fake.failOn = 'part_001';
      await expectLater(render(), throwsA(isA<MediaException>()));
      fake
        ..failOn = null
        ..calls.clear();
      final changed = demoPlan(secondEnd: 9000);
      expect(await Renderer.findResumable(renderRoot, planHash(changed, parts)), isNull);
      await render(plan: changed);
      expect(fake.calls, hasLength(3));
      expect(Directory(renderRoot).listSync(), hasLength(2));
    });

    test('a half-written part file is never taken as done', () async {
      fake.failOn = 'part_001';
      await expectLater(render(), throwsA(isA<MediaException>()));
      final dir = Directory(renderRoot).listSync().single.path;
      expect(File(p.join(dir, 'parts', 'part_001.mkv.part')).existsSync(), isFalse);
      // Частину, що значиться готовою, але зникла з диска, роблять знову.
      File(p.join(dir, 'parts', 'part_000.mkv')).deleteSync();
      fake
        ..failOn = null
        ..calls.clear();
      await render();
      expect(fake.calls, hasLength(3));
    });

    test('cancel stops without an error message and keeps finished parts', () async {
      fake.hold = Completer<void>();
      final cancel = Completer<void>();
      final job = render(cancel: cancel.future);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      cancel.complete();
      await expectLater(
        job,
        throwsA(isA<MediaException>().having((e) => e.message, 'm', 'Скасовано')),
      );
      expect(File(output).existsSync(), isFalse);
    });

    test('missing original is reported before rendering', () async {
      File(parts[1].sourcePath).deleteSync();
      await expectLater(
        render(),
        throwsA(
          isA<MediaException>().having((e) => e.message, 'm', startsWith('Оригінал не знайдено')),
        ),
      );
      expect(fake.calls, isEmpty);
    });

    test('plan hash depends on plan and sources', () {
      expect(planHash(demoPlan(), parts), planHash(demoPlan(), parts));
      expect(planHash(demoPlan(), parts), isNot(planHash(demoPlan(secondEnd: 9000), parts)));
      expect(planHash(demoPlan(), parts), isNot(planHash(demoPlan(), parts.take(1).toList())));
    });
  });
}
