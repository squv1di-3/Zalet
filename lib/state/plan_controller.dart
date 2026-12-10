import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../models/app_settings.dart';
import '../models/catalog.dart';
import '../models/edit_plan.dart';
import '../models/project.dart';
import '../models/transcript.dart';
import '../services/claude_service.dart';
import '../services/edit_prompt.dart';
import '../services/json_file.dart';
import '../services/plan_builder.dart';
import 'project_controller.dart';
import 'providers.dart';

const kPlanFile = 'edit_plan.json';

/// Каталог ресурсів з `assets/catalog.json`.
final catalogProvider = FutureProvider<Catalog>(
    (ref) async => Catalog.parse(await rootBundle.loadString('assets/catalog.json')));

/// Порожня папка, у якій запускається Claude CLI (без чужих CLAUDE.md).
final claudeWorkDirProvider = Provider<String>((ref) {
  final base = Platform.environment['LOCALAPPDATA'] ?? Directory.systemTemp.path;
  return p.join(base, 'ZALET', 'claude');
});

/// Збережені рішення плану в папці проєкту.
final planSourceProvider = FutureProvider.family<PlanSource?, String>((ref, dir) async {
  final json = await readJsonWithBackup(File(p.join(dir, kPlanFile)));
  return json == null ? null : PlanSource.fromJson(json);
});

/// Тексти всіх кліпів проєкту, у яких вони є.
Future<Map<String, Transcript>> _transcripts(Ref ref, ProjectSession session) async {
  final result = <String, Transcript>{};
  for (final clip in session.project.clips) {
    final path = clip.transcriptPath;
    if (path == null || clip.analysisState != AnalysisState.ready) continue;
    final t = await ref.watch(transcriptProvider(session.absolute(path)).future);
    if (t != null) result[clip.id] = t;
  }
  return result;
}

/// Повний план, зібраний з рішень і поточних налаштувань проєкту.
/// Зміна паузи чи темпу перебудовує його одразу, без нового запиту до Claude.
final editPlanProvider = FutureProvider<EditPlan?>((ref) async {
  final dir = ref.watch(projectControllerProvider.select((s) => s?.dir));
  final project = ref.watch(projectControllerProvider.select((s) => s?.project));
  if (dir == null || project == null) return null;
  final source = await ref.watch(planSourceProvider(dir).future);
  if (source == null) return null;
  final session = ref.read(projectControllerProvider)!;
  return buildPlan(
    project: project,
    source: source,
    transcripts: await _transcripts(ref, session),
    catalog: await ref.watch(catalogProvider.future),
  );
});

/// Стан запиту плану.
class PlanJob {
  const PlanJob({this.busy = false, this.byClaude = false, this.error, this.limited = false});

  final bool busy;
  final bool byClaude;
  final String? error;

  /// Помилка — вичерпаний ліміт Claude Pro.
  final bool limited;
}

class PlanController extends Notifier<PlanJob> {
  Completer<void>? _cancel;

  /// Рішення до ручних правок, щоб їх можна було скасувати.
  final _history = <PlanSource>[];
  Future<void> _editing = Future.value();

  @override
  PlanJob build() {
    ref.onDispose(cancel);
    // Інший проєкт — інша історія правок.
    ref.watch(projectControllerProvider.select((s) => s?.dir));
    _history.clear();
    return const PlanJob();
  }

  bool get canUndo => _history.isNotEmpty;

  /// Ручна правка плану (див. `plan_edit.dart`). Правки виконуються по черзі.
  Future<void> edit(EditDecisions Function(EditDecisions d) change) =>
      _editing = _editing.then((_) => _apply((source) {
            final next = source.withDecisions(change(source.decisions));
            _history.add(source);
            return next;
          }));

  Future<void> undo() => _editing = _editing.then((_) async {
        if (_history.isEmpty) return;
        final previous = _history.removeLast();
        await _apply((_) => previous);
      });

  Future<void> _apply(PlanSource Function(PlanSource current) next) async {
    final session = ref.read(projectControllerProvider);
    if (session == null || state.busy) return;
    final current = await ref.read(planSourceProvider(session.dir).future);
    if (current == null) return;
    final length = _history.length;
    try {
      final source = next(current);
      // Не зберігаємо правку, після якої план не збирається.
      buildPlan(
        project: session.project,
        source: source,
        transcripts: await _readTranscripts(session),
        catalog: await ref.read(catalogProvider.future),
      );
      await writeJsonAtomic(File(p.join(session.dir, kPlanFile)), source.toJson());
      ref.invalidate(planSourceProvider(session.dir));
      state = const PlanJob();
    } on PlanException catch (e) {
      if (_history.length > length) _history.removeLast();
      state = PlanJob(error: e.message);
    } on FileSystemException catch (e) {
      if (_history.length > length) _history.removeLast();
      state = PlanJob(error: 'Не вдалося зберегти план: ${e.message}');
    }
  }

  void cancel() {
    final c = _cancel;
    if (c != null && !c.isCompleted) c.complete();
  }

  void dismissError() => state = const PlanJob();

  /// Робить план: з Claude або без нього. Повертає true, якщо план збережено.
  Future<bool> generate({required bool useClaude}) async {
    if (state.busy) return false;
    final session = ref.read(projectControllerProvider);
    if (session == null) return false;
    final project = session.project;
    final busy = project.clips.any((c) =>
        c.proxyState == ProxyState.pending ||
        c.proxyState == ProxyState.working ||
        (c.probed &&
            (c.analysisState == AnalysisState.pending ||
                c.analysisState == AnalysisState.working)));
    if (useClaude && busy) {
      state = const PlanJob(
          error: 'Зачекайте: кліпи ще аналізуються. Claude потрібен розпізнаний текст.');
      return false;
    }
    if (project.clips.every((c) => c.durationMs <= 0)) {
      state = PlanJob(
          error: project.clips.isEmpty ? 'Спершу додайте кліпи.' : 'Немає жодного робочого кліпу.');
      return false;
    }

    state = PlanJob(busy: true, byClaude: useClaude);
    final cancel = _cancel = Completer<void>();
    try {
      final catalog = await ref.read(catalogProvider.future);
      final transcripts = await _readTranscripts(session);
      PlanSource source(EditDecisions d, {String? model}) => PlanSource(
            decisions: d,
            tempo: project.tempo,
            createdAt: DateTime.now(),
            byClaude: useClaude,
            model: model,
            clipIds: [for (final c in project.clips) if (c.durationMs > 0) c.id],
          );

      late PlanSource result;
      if (!useClaude) {
        result = source(autoDecisions(project));
      } else {
        final settings = await ref.read(settingsProvider.future);
        final claude = ClaudeService(
          ref.read(processRunnerProvider),
          executable: settings.path(Tool.claude),
          workDir: ref.read(claudeWorkDirProvider),
        );
        final schema = editSchema(
          clipIds: [for (final c in project.clips) if (c.durationMs > 0) c.id],
          effectIds: [for (final i in catalog.of(AssetType.effect)) i.id],
          sfxIds: [for (final i in catalog.of(AssetType.sfx)) i.id],
          musicIds: [for (final i in catalog.of(AssetType.music)) i.id],
        );
        var prompt =
            buildEditPrompt(project: project, transcripts: transcripts, catalog: catalog);
        for (var attempt = 1;; attempt++) {
          final reply = await claude.ask(prompt, schema, cancel: cancel.future);
          result = source(EditDecisions.fromJson(reply.data), model: reply.model);
          try {
            // Перевірка: чи збирається з цього план.
            buildPlan(
                project: project, source: result, transcripts: transcripts, catalog: catalog);
            break;
          } on PlanException catch (e) {
            if (attempt == 2) {
              throw ClaudeException('Claude двічі повернув план, який не підходить: ${e.message}');
            }
            prompt = '$prompt\n\nТвоя попередня відповідь не підійшла: ${e.message}. '
                'Виправ і поверни повний план.';
          }
        }
      }
      if (ref.read(projectControllerProvider)?.dir != session.dir) return false; // проєкт закрили
      await writeJsonAtomic(File(p.join(session.dir, kPlanFile)), result.toJson());
      ref.invalidate(planSourceProvider(session.dir));
      _history.clear();
      state = const PlanJob();
      return true;
    } on ClaudeLimitException catch (e) {
      state = PlanJob(error: e.message, limited: true);
    } on ClaudeException catch (e) {
      state = e.message == 'Скасовано' ? const PlanJob() : PlanJob(error: e.message);
    } on PlanException catch (e) {
      state = PlanJob(error: e.message);
    } on FileSystemException catch (e) {
      state = PlanJob(error: 'Не вдалося зберегти план: ${e.message}');
    } finally {
      _cancel = null;
    }
    return false;
  }

  Future<Map<String, Transcript>> _readTranscripts(ProjectSession session) async {
    final result = <String, Transcript>{};
    for (final clip in session.project.clips) {
      final path = clip.transcriptPath;
      if (path == null || clip.analysisState != AnalysisState.ready) continue;
      final t = await ref.read(transcriptProvider(session.absolute(path)).future);
      if (t != null) result[clip.id] = t;
    }
    return result;
  }
}

final planControllerProvider = NotifierProvider<PlanController, PlanJob>(PlanController.new);
