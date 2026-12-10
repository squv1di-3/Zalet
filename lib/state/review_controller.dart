import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../models/app_settings.dart';
import '../models/edit_plan.dart';
import '../models/transcript.dart';
import '../models/zone.dart';
import '../services/claude_service.dart';
import '../services/cover.dart';
import '../services/media_tools.dart';
import '../services/plan_builder.dart';
import '../services/review_prompt.dart';
import '../services/rules_check.dart';
import 'plan_controller.dart';
import 'processing.dart';
import 'project_controller.dart';
import 'providers.dart';
import 'publish_controller.dart';

/// Скільки кадрів бачить Claude.
const kReviewFrames = 4;

/// Один кадр ролика на [ms] у файл. [small] — зменшений, для Claude.
Future<File> videoFrame(Ref ref, int ms, String path, {bool small = false}) async {
  final session = ref.read(projectControllerProvider)!;
  final settings = await ref.read(settingsProvider.future);
  final plan = await ref.read(editPlanProvider.future);
  final source = frameSource(videoPieces(session.project, plan), ms);
  if (source == null) throw const MediaException('У проєкті ще немає відео.');
  final file = File(path);
  await file.parent.create(recursive: true);
  try {
    final out = await ref.read(processRunnerProvider).run(
      settings.path(Tool.ffmpeg),
      frameArgs(source.clip, source.sourceMs, file.path, width: small ? 540 : null),
      timeout: const Duration(minutes: 1),
    );
    if (!out.ok) throw MediaException('ffmpeg не зміг взяти кадр: ${out.tail(2)}');
  } on ProcessException catch (e) {
    throw MediaException('Не вдалося запустити ffmpeg: ${e.message}');
  }
  return file;
}

/// Кадр для кнопки «Показати».
final reviewFrameProvider = FutureProvider.autoDispose.family<List<int>, int>((ref, ms) async {
  final session = ref.read(projectControllerProvider)!;
  final file = await videoFrame(ref, ms, p.join(session.dir, 'cover', 'check.png'));
  return file.readAsBytes();
});

class Review {
  const Review({
    this.busy = false,
    this.message = '',
    this.warnings,
    this.forecast,
    this.weak,
    this.notes = const [],
    this.error,
  });

  final bool busy;
  final String message;

  /// null — ще не перевіряли.
  final List<Warn>? warnings;
  final String? forecast;
  final String? weak;

  /// Яку частину перевірки не вдалося зробити.
  final List<String> notes;
  final String? error;
}

class ReviewController extends Notifier<Review> {
  Completer<void>? _cancel;

  @override
  Review build() {
    ref.onDispose(cancel);
    ref.watch(projectControllerProvider.select((s) => s?.dir));
    return const Review();
  }

  void cancel() {
    final c = _cancel;
    if (c != null && !c.isCompleted) c.complete();
  }

  /// Спершу швидкі перевірки, потім кадри й прогноз через Claude.
  Future<void> run() async {
    final session = ref.read(projectControllerProvider);
    if (state.busy || session == null) return;
    state = const Review(busy: true, message: 'Перевіряю');
    final cancel = _cancel = Completer<void>();
    final keep = ref.listen(publicationProvider, (_, _) {});
    try {
      final publication = await ref.read(publicationProvider.future);
      final settings = await ref.read(settingsProvider.future);
      final plan = await ref.read(editPlanProvider.future);
      if (plan == null) throw const MediaException('Спершу зробіть план монтажу в «Монтажі».');

      ref.invalidate(profanityListProvider);
      final hits = await ref.read(censorHitsProvider.future);
      final warnings = localChecks(
        plan,
        zones: settings.zones,
        uncensored: [
          for (final h in hits)
            if (!publication.censor || publication.censorSkip.contains(h.startMs)) h,
        ],
        logo: publication.watermark && settings.logo.isNotEmpty ? settings.logoCorner : null,
      );
      final notes = <String>[];
      final claude = ClaudeService(
        ref.read(processRunnerProvider),
        executable: settings.path(Tool.claude),
        workDir: ref.read(claudeWorkDirProvider),
      );

      state = Review(busy: true, message: 'Claude дивиться кадри', warnings: [...warnings]);
      try {
        warnings.addAll(await _frames(claude, plan, cancel.future));
      } on ClaudeException catch (e) {
        notes.add('Кадри не перевірені: ${e.message}');
      }
      if (cancel.isCompleted) throw const MediaException('Скасовано');

      state = Review(busy: true, message: 'Claude порівнює з минулими', warnings: [...warnings]);
      String? forecast;
      String? weak;
      try {
        final reply = await claude.ask(
          buildForecastPrompt(
            VideoStats.of(session.project.name, plan),
            await _history(settings.projectsDir, session.dir),
          ),
          forecastSchema(),
          cancel: cancel.future,
        );
        forecast = '${reply.data['summary'] ?? ''}'.trim();
        weak = '${reply.data['weak'] ?? ''}'.trim();
      } on ClaudeException catch (e) {
        notes.add('Прогнозу немає: ${e.message}');
      }
      if (cancel.isCompleted) throw const MediaException('Скасовано');

      warnings.sort((a, b) => (a.atMs ?? 0).compareTo(b.atMs ?? 0));
      state = Review(warnings: warnings, forecast: forecast, weak: weak, notes: notes);
    } on MediaException catch (e) {
      state = e.message == 'Скасовано' ? const Review() : Review(error: e.message);
    } on FileSystemException catch (e) {
      state = Review(error: 'Не вдалося прочитати файл: ${e.message}');
    } finally {
      keep.close();
      _cancel = null;
    }
  }

  Future<List<Warn>> _frames(ClaudeService claude, EditPlan plan, Future<void> cancel) async {
    final frames = <({String file, int atMs})>[];
    for (var i = 0; i < kReviewFrames; i++) {
      final at = plan.durationMs * (2 * i + 1) ~/ (2 * kReviewFrames);
      final name = 'frame_${i + 1}.jpg';
      await videoFrame(ref, at, p.join(claude.workDir, name), small: true);
      frames.add((file: name, atMs: at));
    }
    final reply = await claude.ask(
      buildFramesPrompt(plan, frames),
      framesSchema(),
      cancel: cancel,
      readFiles: true,
    );
    const titles = {'brand': 'Чужий бренд у кадрі', 'stunt': 'Небезпечний трюк'};
    return [
      for (final w in reply.data['warnings'] as List? ?? const [])
        if (w is Map)
          Warn(
            titles[w['kind']] ?? 'Правила платформ',
            '${w['text'] ?? ''}',
            atMs: (((w['second'] as num?) ?? 0) * 1000).round().clamp(0, plan.durationMs),
          ),
    ];
  }

  /// Цифри до десяти останніх проєктів, у яких є план.
  Future<List<VideoStats>> _history(String projectsDir, String current) async {
    final store = ref.read(projectStoreProvider);
    final catalog = await ref.read(catalogProvider.future);
    final result = <VideoStats>[];
    for (final summary in await store.list(projectsDir)) {
      if (result.length == 10) break;
      if (p.equals(summary.dir, current)) continue;
      final project = await store.load(summary.dir);
      final source = await ref.read(planSourceProvider(summary.dir).future);
      if (project == null || source == null) continue;
      final transcripts = <String, Transcript>{};
      for (final clip in project.clips) {
        final path = clip.transcriptPath;
        if (path == null) continue;
        final full = p.isAbsolute(path) ? path : p.join(summary.dir, path);
        final text = await ref.read(transcriptProvider(full).future);
        if (text != null) transcripts[clip.id] = text;
      }
      final plan = buildPlan(
        project: project,
        source: source,
        transcripts: transcripts,
        catalog: catalog,
      );
      if (plan.durationMs > 0) result.add(VideoStats.of(project.name, plan));
    }
    return result;
  }
}

final reviewProvider = NotifierProvider<ReviewController, Review>(ReviewController.new);

/// Зони з налаштувань (типові, поки людина їх не змінювала).
final zonesProvider = Provider<List<Zone>>(
  (ref) => ref.watch(settingsProvider).value?.zones ?? kDefaultZones,
);
