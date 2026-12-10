import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../models/app_settings.dart';
import '../models/moment.dart';
import '../models/project.dart';
import '../models/transcript.dart';
import '../services/claude_service.dart';
import '../services/json_file.dart';
import '../services/media_tools.dart';
import '../services/moments_prompt.dart';
import '../services/whisper_service.dart';
import 'plan_controller.dart' show claudeWorkDirProvider;
import 'project_controller.dart';
import 'providers.dart';

/// Підпапка папки проєктів для робіт «Нарізати довге відео».
const kCutsDir = 'Нарізки';
const _cutFile = 'cut.json';
const _transcriptFile = 'transcript.json';

enum CutPhase { idle, reading, audio, transcribing, asking, cutting }

class LongCutState {
  const LongCutState({
    this.open = false,
    this.dir,
    this.cut,
    this.phase = CutPhase.idle,
    this.progress,
    this.cutting,
    this.error,
  });

  /// Чи показано екран нарізки замість банку ідей.
  final bool open;
  final String? dir;
  final LongCut? cut;
  final CutPhase phase;
  final double? progress;

  /// Номер моменту, який зараз вирізається.
  final int? cutting;
  final String? error;

  bool get busy => phase != CutPhase.idle;

  LongCutState copyWith({
    bool? open,
    LongCut? cut,
    CutPhase? phase,
    double? Function()? progress,
    int? Function()? cutting,
    String? Function()? error,
  }) => LongCutState(
    open: open ?? this.open,
    dir: dir,
    cut: cut ?? this.cut,
    phase: phase ?? this.phase,
    progress: progress == null ? this.progress : progress(),
    cutting: cutting == null ? this.cutting : cutting(),
    error: error == null ? this.error : error(),
  );
}

/// Раніше розпочаті нарізки, найновіші зверху.
final longCutListProvider = FutureProvider<List<({String dir, LongCut cut})>>((ref) async {
  final root = Directory(
    p.join(await ref.watch(settingsProvider.selectAsync((s) => s.projectsDir)), kCutsDir),
  );
  if (!await root.exists()) return const [];
  final result = <({String dir, LongCut cut})>[];
  await for (final entry in root.list()) {
    if (entry is! Directory) continue;
    final cut = await _load(entry.path);
    if (cut != null) result.add((dir: entry.path, cut: cut));
  }
  return result..sort((a, b) => b.cut.createdAt.compareTo(a.cut.createdAt));
});

Future<LongCut?> _load(String dir) async {
  final json = await readJsonWithBackup(File(p.join(dir, _cutFile)));
  if (json == null) return null;
  try {
    return LongCut.fromJson(json);
  } on Object {
    return null;
  }
}

/// Той самий файл (шлях і розмір) отримує ту саму папку: текст не розпізнається двічі.
String cutFolderName(String source, int size) {
  var hash = 0x811c9dc5;
  for (final byte in utf8.encode('${p.normalize(source).toLowerCase()}|$size')) {
    hash = ((hash ^ byte) * 0x01000193) & 0xFFFFFFFF;
  }
  final name = p.basenameWithoutExtension(source);
  final short = name.length > 40 ? name.substring(0, 40) : name;
  return '${short.replaceAll(RegExp(r'[. ]+$'), '')}-${hash.toRadixString(16).padLeft(8, '0')}';
}

/// «Нарізати довге відео»: текст → моменти від Claude → проєкт на момент.
class LongCutController extends Notifier<LongCutState> {
  Completer<void>? _cancel;

  @override
  LongCutState build() {
    ref.onDispose(cancel);
    return const LongCutState();
  }

  void show() => state = state.copyWith(open: true);

  void hide() => state = state.copyWith(open: false);

  /// Повертає до вибору відео. Поки йде робота, не діє.
  void reset() {
    if (state.busy) return;
    ref.invalidate(longCutListProvider);
    state = const LongCutState(open: true);
  }

  void cancel() {
    final c = _cancel;
    if (c != null && !c.isCompleted) c.complete();
  }

  /// Нове відео (або вже почате: тоді робота продовжується).
  Future<void> pick(String source) async {
    if (state.busy) return;
    if (!kVideoExtensions.contains(p.extension(source).toLowerCase())) {
      state = const LongCutState(open: true, error: 'Це не схоже на відео.');
      return;
    }
    try {
      final settings = await ref.read(settingsProvider.future);
      final size = await File(source).length();
      final dir = p.join(settings.projectsDir, kCutsDir, cutFolderName(source, size));
      await Directory(dir).create(recursive: true);
      var cut = await _load(dir);
      if (cut == null) {
        cut = LongCut(source: source, createdAt: DateTime.now());
        await writeJsonAtomic(File(p.join(dir, _cutFile)), cut.toJson());
      }
      state = LongCutState(open: true, dir: dir, cut: cut);
    } on FileSystemException catch (e) {
      state = LongCutState(open: true, error: 'Не вдалося відкрити файл: ${e.message}');
      return;
    }
    if (state.cut!.moments.isEmpty) await findMoments();
  }

  /// Відкриває вже почату нарізку без нових запитів.
  void resume(String dir, LongCut cut) {
    if (!state.busy) state = LongCutState(open: true, dir: dir, cut: cut);
  }

  Future<void> _save(LongCut cut) async {
    state = state.copyWith(cut: cut);
    await writeJsonAtomic(File(p.join(state.dir!, _cutFile)), cut.toJson());
  }

  MediaTools _media(AppSettings settings) => MediaTools(
    ref.read(processRunnerProvider),
    ffmpeg: settings.path(Tool.ffmpeg),
    ffprobe: settings.path(Tool.ffprobe),
  );

  Future<Transcript?> _transcript(String dir) async {
    final json = await readJsonWithBackup(File(p.join(dir, _transcriptFile)));
    return json == null ? null : Transcript.fromJson(json);
  }

  /// Розпізнає (якщо ще ні) і просить у Claude моменти.
  Future<void> findMoments() async {
    final dir = state.dir;
    if (state.busy || dir == null || state.cut == null) return;
    final cancel = _cancel = Completer<void>();
    void check() {
      if (cancel.isCompleted) throw const MediaException('Скасовано');
    }

    state = state.copyWith(phase: CutPhase.reading, error: () => null, progress: () => null);
    try {
      final settings = await ref.read(settingsProvider.future);
      var cut = state.cut!;
      var transcript = cut.transcribed ? await _transcript(dir) : null;
      if (transcript == null) {
        if (!await File(cut.source).exists()) {
          throw const MediaException('Відео не знайдено: файл перемістили або видалили.');
        }
        final media = _media(settings);
        final info = await media.probe(cut.source);
        if (!info.hasAudio) throw const MediaException('У цьому відео немає звуку.');
        final duration = Duration(milliseconds: info.durationMs);
        await _save(cut = cut.copyWith(durationMs: info.durationMs));
        check();

        state = state.copyWith(phase: CutPhase.audio);
        final audio = p.join(dir, 'audio.wav');
        if (!await File(audio).exists()) {
          await media.extractAudio(cut.source, audio, duration, cancel: cancel.future);
        }
        final silences = await media.detectSilence(audio, duration, cancel: cancel.future);
        check();

        state = state.copyWith(phase: CutPhase.transcribing, progress: () => 0);
        transcript = await WhisperService(
          ref.read(processRunnerProvider),
          executable: settings.path(Tool.whisper),
          model: settings.path(Tool.whisperModel),
        ).transcribe(
          audio,
          p.join(dir, 'whisper'),
          duration,
          silences: silences,
          cancel: cancel.future,
          onProgress: (v) {
            if (!cancel.isCompleted) state = state.copyWith(progress: () => v);
          },
        );
        check();
        await writeJsonAtomic(File(p.join(dir, _transcriptFile)), transcript.toJson());
        await _save(cut = cut.copyWith(silences: silences, transcribed: true));
        await MediaTools.deleteQuietly(audio); // великий, більше не потрібен
      }
      if (transcript.words.isEmpty) throw const MediaException('Мову у відео не розпізнано.');

      state = state.copyWith(phase: CutPhase.asking, progress: () => null);
      final claude = ClaudeService(
        ref.read(processRunnerProvider),
        executable: settings.path(Tool.claude),
        workDir: ref.read(claudeWorkDirProvider),
        timeout: const Duration(minutes: 8),
      );
      final parts = splitForClaude(transcript, cut.durationMs);
      final found = <Moment>[];
      for (final (i, part) in parts.indexed) {
        if (parts.length > 1) state = state.copyWith(progress: () => i / parts.length);
        final reply = await claude.ask(
          buildMomentsPrompt(part, index: i + 1, count: parts.length),
          momentsSchema(),
          cancel: cancel.future,
        );
        for (final m in reply.data['moments'] as List? ?? const []) {
          if (m is Map<String, Object?>) found.add(Moment.fromJson(m));
        }
        check();
      }
      final moments = tidyMoments(found, transcript, cut.durationMs);
      if (moments.isEmpty) {
        throw const MediaException('Claude не знайшов у записі моментів, вартих окремого ролика.');
      }
      await _save(cut.copyWith(moments: moments));
      state = state.copyWith(phase: CutPhase.idle, progress: () => null);
    } on Exception catch (e) {
      _fail(e, cancel);
    } finally {
      _cancel = null;
    }
  }

  void _fail(Exception e, Completer<void> cancel) {
    final message = cancel.isCompleted
        ? null
        : switch (e) {
            ClaudeLimitException() =>
              'Ліміт Claude Pro вичерпано. Текст уже розпізнано: спробуйте пізніше.',
            ClaudeException() => e.message,
            MediaException() => e.message,
            FileSystemException() => 'Не вдалося записати файл: ${e.message}',
            _ => '$e',
          };
    state = state.copyWith(
      phase: CutPhase.idle,
      progress: () => null,
      cutting: () => null,
      error: () => message,
    );
  }

  /// Відкриває момент [index] як проєкт монтажу. Повертає true, якщо відкрито.
  Future<bool> openMoment(int index) async {
    final dir = state.dir;
    final cut = state.cut;
    if (state.busy || dir == null || cut == null || index >= cut.moments.length) return false;
    final moment = cut.moments[index];
    final projects = ref.read(projectControllerProvider.notifier);
    final store = ref.read(projectStoreProvider);
    final cancel = _cancel = Completer<void>();
    state = state.copyWith(
      phase: CutPhase.cutting,
      cutting: () => index,
      progress: () => 0,
      error: () => null,
    );
    try {
      var projectDir = moment.projectDir;
      if (projectDir == null || !await store.projectFile(projectDir).exists()) {
        if (!await File(cut.source).exists()) {
          throw const MediaException('Відео не знайдено: файл перемістили або видалили.');
        }
        final settings = await ref.read(settingsProvider.future);
        final transcript = await _transcript(dir);
        // Спершу фрагмент: якщо ffmpeg впаде, порожній проєкт не з'явиться.
        final fragment = p.join(dir, 'fragment.mp4');
        await _media(settings).cut(
          cut.source,
          fragment,
          Duration(milliseconds: moment.startMs),
          Duration(milliseconds: moment.durationMs),
          cancel: cancel.future,
          onProgress: (v) {
            if (!cancel.isCompleted) state = state.copyWith(progress: () => v);
          },
        );

        final name = moment.title.isEmpty ? p.basenameWithoutExtension(cut.source) : moment.title;
        var project = Project.create(name);
        projectDir = await store.create(settings.projectsDir, project);
        final source = p.join(projectDir, 'source.mp4');
        await _move(fragment, source);

        // Текст уже є: монтаж не розпізнаватиме фрагмент удруге.
        final id = newId();
        final words = transcript == null
            ? null
            : sliceTranscript(transcript, moment.startMs, moment.endMs);
        final relative = p.join('transcripts', '$id.json');
        if (words != null) {
          await Directory(p.join(projectDir, 'transcripts')).create(recursive: true);
          await writeJsonAtomic(File(p.join(projectDir, relative)), words.toJson());
        }
        project = project.copyWith(
          clips: [
            Clip(
              id: id,
              sourcePath: source,
              name: name,
              hasAudio: true,
              silences: sliceRanges(cut.silences, moment.startMs, moment.endMs),
              analysisState: words == null ? AnalysisState.pending : AnalysisState.ready,
              transcriptPath: words == null ? null : relative,
              wordCount: words?.words.length ?? 0,
            ),
          ],
        );
        await store.save(projectDir, project);
        await _save(
          cut.copyWith(
            moments: [
              for (final (i, m) in cut.moments.indexed)
                i == index ? m.copyWith(projectDir: projectDir) : m,
            ],
          ),
        );
      }
      await projects.open(projectDir);
      state = state.copyWith(phase: CutPhase.idle, cutting: () => null, progress: () => null);
      return true;
    } on Exception catch (e) {
      _fail(e, cancel);
      return false;
    } finally {
      _cancel = null;
    }
  }

  /// Переносить файл; якщо проєкти на іншому диску, копіює.
  static Future<void> _move(String from, String to) async {
    try {
      await File(from).rename(to);
    } on FileSystemException {
      await File(from).copy(to);
      await MediaTools.deleteQuietly(from);
    }
  }
}

final longCutControllerProvider = NotifierProvider<LongCutController, LongCutState>(
  LongCutController.new,
);
