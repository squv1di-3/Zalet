import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../models/app_settings.dart';
import '../models/edit_plan.dart';
import '../models/publication.dart';
import '../models/reminder.dart';
import '../models/transcript.dart';
import '../services/censor.dart';
import '../services/claude_service.dart';
import '../services/cover.dart';
import '../services/media_tools.dart';
import '../services/post_process.dart';
import '../services/teaser_prompt.dart';
import 'blur_controller.dart';
import '../services/renderer.dart';
import 'cover_controller.dart' show kCoverFile;
import 'plan_controller.dart';
import 'processing.dart';
import 'project_controller.dart';
import 'providers.dart';
import 'publish_controller.dart';
import 'reminder_controller.dart';
import 'render_controller.dart';

/// Назва файлів платформи в папці публікації.
String platformFileName(PublishPlatform platform) => platform.name;

/// `publish\<дата_назва>` у папці проєкту.
String publishFolder(String projectDir, String name, DateTime now) {
  final safe = name.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '').trim();
  String two(int v) => v.toString().padLeft(2, '0');
  return p.join(
    projectDir,
    'publish',
    '${now.year}-${two(now.month)}-${two(now.day)}_${safe.isEmpty ? 'Відео' : safe}',
  );
}

/// Копія через тимчасовий файл: обірване копіювання не лишає «готового» відео.
Future<void> copyWhole(String from, String to) async {
  final temp = '$to.part';
  await File(from).copy(temp);
  await MediaTools.deleteQuietly(to);
  await File(temp).rename(to);
}

const kTeaserText = 'нове відео вже на каналі';
const kTeaserFile = 'teaser.mp4';

/// Тизер не виходить за кінець відео.
int clampTeaser(int startMs, int durationMs) {
  final last = durationMs - kTeaserMs;
  return startMs.clamp(0, last > 0 ? last : 0);
}

class ExportJob {
  const ExportJob({
    this.busy = false,
    this.message = '',
    this.error,
    this.folder,
    this.at,
    this.notes = const [],
  });

  /// Що вийшло не так, як просили (експорт усе одно відбувся).
  final List<String> notes;

  final bool busy;
  final String message;
  final String? error;

  /// Папка останнього експорту.
  final String? folder;

  /// На коли поставлено нагадування.
  final DateTime? at;
}

class ExportController extends Notifier<ExportJob> {
  Completer<void>? _cancel;

  @override
  ExportJob build() {
    ref.onDispose(_stop);
    ref.watch(projectControllerProvider.select((s) => s?.dir));
    return const ExportJob();
  }

  void _stop() {
    final c = _cancel;
    if (c != null && !c.isCompleted) c.complete();
  }

  void cancel() {
    _stop();
    ref.read(renderControllerProvider.notifier).cancel();
  }

  /// Готує файли й тексти. З [at] — ще й нагадування викласти.
  Future<void> export({DateTime? at}) async {
    final session = ref.read(projectControllerProvider);
    if (state.busy || session == null) return;
    state = const ExportJob(busy: true, message: 'Готуюся');
    _cancel = Completer<void>();
    final keep = [
      ref.listen(publicationProvider, (_, _) {}),
      ref.listen(renderControllerProvider, (_, _) {}),
    ];
    try {
      final publication = await ref.read(publicationProvider.future);
      final settings = await ref.read(settingsProvider.future);
      if (publication.platforms.isEmpty) {
        throw const MediaException('Позначте хоча б одну платформу.');
      }
      final plan = await ref.read(editPlanProvider.future);
      if (plan == null) {
        throw const MediaException('Спершу зробіть план монтажу в «Монтажі».');
      }

      final notes = <String>[];
      final hits = await activeHits(ref);
      List<int> blurred = const [];
      if (publication.blur) {
        ref.invalidate(blurTracksProvider);
        final tracks = await ref.read(blurTracksProvider.future);
        if (tracks == null) {
          throw const MediaException(
            'Увімкнене розмиття: спершу натисніть «Знайти обличчя й номери» на вкладці '
            '«Обробка» й перевірте список.',
          );
        }
        blurred = [
          for (final t in tracks)
            if (!publication.blurSkip.contains(t.id)) t.id,
        ];
      }
      state = const ExportJob(busy: true, message: 'Рендер відео');
      final rendered = await master(maskPlan(plan, hits));
      final video = await _process(plan, await _blur(rendered, blurred), hits, notes);

      state = const ExportJob(busy: true, message: 'Складаю папку публікації');
      final folder = publishFolder(session.dir, session.project.name, DateTime.now());
      await Directory(folder).create(recursive: true);
      final texts = <PublishPlatform, String>{};
      for (final platform in PublishPlatform.values) {
        if (!publication.platforms.contains(platform)) continue;
        final name = platformFileName(platform);
        await copyWhole(video, p.join(folder, '$name.mp4'));
        final text = publication.fullText(platform, settings.hashtags);
        texts[platform] = text;
        await File(p.join(folder, '$name.txt')).writeAsString(text);
      }
      final cover = File(p.join(session.dir, kCoverFile));
      if (await cover.exists()) await copyWhole(cover.path, p.join(folder, kCoverFile));

      final teaser = p.join(folder, kTeaserFile);
      if (publication.teaser) {
        await _teaser(plan, video, teaser, notes);
      } else {
        await MediaTools.deleteQuietly(teaser);
      }

      if (at != null) {
        await ref.read(reminderProvider.notifier).add(
          Reminder(
            id: '${DateTime.now().microsecondsSinceEpoch}',
            at: at,
            title: session.project.name,
            folder: folder,
            texts: texts,
          ),
        );
      }
      state = ExportJob(folder: folder, at: at, notes: notes);
    } on MediaException catch (e) {
      state = e.message == 'Скасовано' ? const ExportJob() : ExportJob(error: e.message);
    } on FileSystemException catch (e) {
      state = ExportJob(
        error: 'Не вдалося записати файли: ${e.message}${e.path == null ? '' : ' (${e.path})'}',
      );
    } finally {
      for (final sub in keep) {
        sub.close();
      }
      _cancel = null;
    }
  }

  /// Розмиває вибрані обличчя й номери. Без вибраних повертає те саме відео.
  Future<String> _blur(String video, List<int> ids) async {
    if (ids.isEmpty) return video;
    final session = ref.read(projectControllerProvider)!;
    final settings = await ref.read(settingsProvider.future);
    const message = 'Розмиваю обличчя й номери';
    state = const ExportJob(busy: true, message: message);
    final output = p.join(renderRoot(session), 'blurred.mp4');
    await runBlurScript(
      ref,
      [
        'apply',
        video,
        blurTracksPath(session),
        '$output.part',
        settings.path(Tool.ffmpeg),
        ids.join(','),
      ],
      cancel: _cancel?.future,
      onProgress: (v) =>
          state = ExportJob(busy: true, message: '$message: ${(v * 100).round()}%'),
    );
    await MediaTools.deleteQuietly(output);
    await File('$output.part').rename(output);
    return output;
  }

  /// Логотип і «біп» поверх готового відео. Без них повертає його ж.
  Future<String> _process(
    EditPlan plan,
    String video,
    List<CensorHit> hits,
    List<String> notes,
  ) async {
    final session = ref.read(projectControllerProvider)!;
    final publication = await ref.read(publicationProvider.future);
    final settings = await ref.read(settingsProvider.future);
    String? logo;
    if (publication.watermark) {
      if (settings.logo.isNotEmpty && await File(settings.logo).exists()) {
        logo = settings.logo;
      } else {
        notes.add('Водяний знак пропущено: виберіть PNG логотипа на вкладці «Обробка».');
      }
    }
    final beeps = beepRanges([for (final h in hits) TimeRange(h.startMs, h.endMs)]);
    if (logo == null && beeps.isEmpty) return video;

    state = const ExportJob(busy: true, message: 'Обробка: логотип і «біп»');
    final output = p.join(renderRoot(session), 'processed.mp4');
    await Directory(p.dirname(output)).create(recursive: true);
    await _ffmpeg(
      postArgs(
        input: video,
        output: '$output.part',
        logo: logo,
        corner: settings.logoCorner,
        opacity: settings.logoOpacity,
        beeps: beeps,
        durationMs: plan.durationMs,
      ),
      'обробити відео',
    );
    await MediaTools.deleteQuietly(output);
    await File('$output.part').rename(output);
    return output;
  }

  /// Три секунди для сторіс з написом.
  Future<void> _teaser(EditPlan plan, String video, String output, List<String> notes) async {
    final session = ref.read(projectControllerProvider)!;
    var start = (await ref.read(publicationProvider.future)).teaserMs;
    if (start == null) {
      state = const ExportJob(busy: true, message: 'Claude вибирає момент для тизера');
      try {
        start = await pickTeaser(plan, _cancel?.future);
      } on ClaudeException catch (e) {
        if (_cancel?.isCompleted ?? false) throw const MediaException('Скасовано');
        notes.add('Тизер узято з початку відео: ${e.message}');
        start = 0;
      }
    }
    state = const ExportJob(busy: true, message: 'Тизер для сторіс');
    await Directory(renderRoot(session)).create(recursive: true);
    final overlay = p.join(renderRoot(session), 'teaser_text.png');
    await File(overlay).writeAsBytes(await teaserOverlayPng(kTeaserText));
    await _ffmpeg(
      teaserArgs(
        input: video,
        overlay: overlay,
        output: '$output.part',
        startMs: clampTeaser(start, plan.durationMs),
      ),
      'зробити тизер',
    );
    await MediaTools.deleteQuietly(output);
    await File('$output.part').rename(output);
  }

  /// Питає Claude, з якого місця брати тизер, і запам'ятовує вибір.
  Future<int> pickTeaser(EditPlan plan, Future<void>? cancel) async {
    final settings = await ref.read(settingsProvider.future);
    final claude = ClaudeService(
      ref.read(processRunnerProvider),
      executable: settings.path(Tool.claude),
      workDir: ref.read(claudeWorkDirProvider),
    );
    final reply = await claude.ask(buildTeaserPrompt(plan), teaserSchema(), cancel: cancel);
    final seconds = reply.data['start_sec'];
    final start = clampTeaser(seconds is num ? (seconds * 1000).round() : 0, plan.durationMs);
    ref.read(publicationProvider.notifier).edit((x) => x.copyWith(teaserMs: () => start));
    return start;
  }

  Future<void> _ffmpeg(List<String> args, String what) async {
    final settings = await ref.read(settingsProvider.future);
    try {
      final out = await ref.read(processRunnerProvider).run(
        settings.path(Tool.ffmpeg),
        args,
        timeout: const Duration(minutes: 30),
        cancel: _cancel?.future,
      );
      if (out.cancelled) throw const MediaException('Скасовано');
      if (!out.ok) {
        await MediaTools.deleteQuietly(args.last);
        throw MediaException('ffmpeg не зміг $what: ${out.tail(3)}');
      }
    } on ProcessException catch (e) {
      throw MediaException('Не вдалося запустити ffmpeg: ${e.message}');
    }
  }

  /// Готове відео плану: наявне або щойно відрендерене (з продовженням).
  Future<String> master(EditPlan plan) async {
    final session = ref.read(projectControllerProvider)!;
    final parts = renderParts(session, plan);
    if (parts.isNotEmpty) {
      final ready = await Renderer.findFinished(renderRoot(session), planHash(plan, parts));
      if (ready != null) return ready;
    }
    final output = await ref.read(renderControllerProvider.notifier).render(override: plan);
    if (output != null) return output;
    throw MediaException(ref.read(renderControllerProvider).error ?? 'Скасовано');
  }
}

final exportProvider = NotifierProvider<ExportController, ExportJob>(ExportController.new);
