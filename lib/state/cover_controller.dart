import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../models/app_settings.dart';
import '../services/claude_service.dart';
import '../services/cover.dart';
import '../services/cover_prompt.dart';
import 'plan_controller.dart';
import 'project_controller.dart';
import 'providers.dart';
import 'publish_controller.dart';
import 'script_controller.dart' show promptFilesProvider;

const kCoverFile = 'cover.png';

class CoverState {
  const CoverState({
    this.frame,
    this.frameMs,
    this.durationMs = 0,
    this.loadingFrame = false,
    this.writing = false,
    this.error,
    this.savedPath,
  });

  /// Кадр з відео під текстом і момент ролика, з якого він.
  final ui.Image? frame;
  final int? frameMs;
  final int durationMs;
  final bool loadingFrame;

  /// Claude придумує тексти.
  final bool writing;
  final String? error;
  final String? savedPath;

  CoverState copyWith({
    ui.Image? frame,
    int? frameMs,
    int? durationMs,
    bool? loadingFrame,
    bool? writing,
    String? Function()? error,
    String? Function()? savedPath,
  }) => CoverState(
    frame: frame ?? this.frame,
    frameMs: frameMs ?? this.frameMs,
    durationMs: durationMs ?? this.durationMs,
    loadingFrame: loadingFrame ?? this.loadingFrame,
    writing: writing ?? this.writing,
    error: error == null ? this.error : error(),
    savedPath: savedPath == null ? this.savedPath : savedPath(),
  );
}

/// Перетворює байти PNG на картинку. У тестах підміняється.
final imageDecoderProvider = Provider<Future<ui.Image> Function(Uint8List bytes)>(
  (ref) => (bytes) async {
    final codec = await ui.instantiateImageCodec(bytes);
    return (await codec.getNextFrame()).image;
  },
);

class CoverController extends Notifier<CoverState> {
  Completer<void>? _cancel;

  /// Кадр, який попросили, поки вантажився попередній.
  int? _wanted;

  @override
  CoverState build() {
    ref.onDispose(cancel);
    ref.watch(projectControllerProvider.select((s) => s?.dir));
    return const CoverState();
  }

  void cancel() {
    final c = _cancel;
    if (c != null && !c.isCompleted) c.complete();
  }

  /// Показує кадр ролика на [ms] (від його початку).
  Future<void> loadFrame(int ms) async {
    final session = ref.read(projectControllerProvider);
    if (session == null) return;
    if (state.loadingFrame) {
      _wanted = ms;
      return;
    }
    state = state.copyWith(loadingFrame: true, error: () => null);
    try {
      final settings = await ref.read(settingsProvider.future);
      final pieces = videoPieces(session.project, await ref.read(editPlanProvider.future));
      final duration = piecesLength(pieces);
      final at = ms.clamp(0, duration);
      final source = frameSource(pieces, at);
      if (source == null) {
        state = state.copyWith(loadingFrame: false, error: () => 'У проєкті ще немає відео.');
        return;
      }
      final dir = await Directory(p.join(session.dir, 'cover')).create(recursive: true);
      final output = File(p.join(dir.path, 'frame.png'));
      final out = await ref.read(processRunnerProvider).run(
        settings.path(Tool.ffmpeg),
        frameArgs(source.clip, source.sourceMs, output.path),
        timeout: const Duration(minutes: 1),
      );
      if (!out.ok || !await output.exists()) {
        throw FileSystemException('ffmpeg не зміг взяти кадр: ${out.tail(2)}');
      }
      final image = await ref.read(imageDecoderProvider)(await output.readAsBytes());
      if (ref.read(projectControllerProvider)?.dir != session.dir) return;
      state = state.copyWith(
        frame: image,
        frameMs: at,
        durationMs: duration,
        loadingFrame: false,
      );
    } on FileSystemException catch (e) {
      state = state.copyWith(loadingFrame: false, error: () => e.message);
    } on ProcessException catch (e) {
      state = state.copyWith(loadingFrame: false, error: () => 'Не вдалося запустити ffmpeg: ${e.message}');
    }
    final next = _wanted;
    _wanted = null;
    if (next != null && next != ms) await loadFrame(next);
  }

  /// Три нові тексти від Claude.
  Future<void> writeTexts() async {
    final session = ref.read(projectControllerProvider);
    if (state.writing || session == null) return;
    state = state.copyWith(writing: true, error: () => null);
    final cancel = _cancel = Completer<void>();
    final keep = ref.listen(publicationProvider, (_, _) {});
    String? error;
    try {
      final publication = await ref.read(publicationProvider.future);
      final settings = await ref.read(settingsProvider.future);
      final files = await ref.read(promptFilesProvider.future);
      final claude = ClaudeService(
        ref.read(processRunnerProvider),
        executable: settings.path(Tool.claude),
        workDir: ref.read(claudeWorkDirProvider),
      );
      final reply = await claude.ask(
        buildCoverPrompt(
          title: session.project.name,
          spoken: (await spokenInVideo(ref)).text,
          bible: await files.bible(),
          previous: publication.coverTexts,
        ),
        coverSchema(),
        cancel: cancel.future,
      );
      if (ref.read(projectControllerProvider)?.dir != session.dir) return;
      final texts = [
        for (final t in reply.data['texts'] as List? ?? const [])
          if ('$t'.trim().isNotEmpty) '$t'.trim().toUpperCase(),
      ];
      if (texts.isEmpty) throw const ClaudeException('Claude не запропонував тексту.');
      ref.read(publicationProvider.notifier).edit((x) => x.copyWith(coverTexts: texts, cover: 0));
    } on ClaudeLimitException {
      error = 'Ліміт Claude Pro вичерпано. Текст можна вписати самим.';
    } on ClaudeException catch (e) {
      if (!cancel.isCompleted) error = e.message;
    } on FileSystemException catch (e) {
      error = 'Не вдалося прочитати файл: ${e.message}';
    } finally {
      keep.close();
      _cancel = null;
    }
    state = state.copyWith(writing: false, error: () => error);
  }

  /// Зберігає вибрану обкладинку в `cover.png` проєкту.
  Future<String?> save() async {
    final session = ref.read(projectControllerProvider);
    final publication = ref.read(publicationProvider).value;
    if (session == null || publication == null) return null;
    try {
      final bytes = await coverPng(
        frame: state.frame,
        text: publication.coverText,
        position: publication.coverPosition,
        accent: publication.coverAccent,
      );
      final file = File(p.join(session.dir, kCoverFile));
      await file.writeAsBytes(bytes, flush: true);
      state = state.copyWith(savedPath: () => file.path, error: () => null);
      return file.path;
    } on FileSystemException catch (e) {
      state = state.copyWith(error: () => 'Не вдалося зберегти обкладинку: ${e.message}');
      return null;
    }
  }
}

final coverProvider = NotifierProvider<CoverController, CoverState>(CoverController.new);
