import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../models/app_settings.dart';
import '../models/publication.dart';
import '../services/caption_prompt.dart';
import '../services/claude_service.dart';
import '../services/json_file.dart';
import 'plan_controller.dart';
import 'project_controller.dart';
import 'providers.dart';
import 'script_controller.dart' show promptFilesProvider;

const kPublishFile = 'publish.json';

/// Публікація відкритого проєкту. Зміни зберігаються самі.
class PublicationController extends AsyncNotifier<Publication> {
  Timer? _timer;
  Publication? _unsaved;
  String? _dir;
  Future<void> _writing = Future.value();

  @override
  Future<Publication> build() async {
    final dir = ref.watch(projectControllerProvider.select((s) => s?.dir));
    _dir = dir;
    ref.onDispose(() => unawaited(flush()));
    if (dir == null) return const Publication();
    final json = await readJsonWithBackup(File(p.join(dir, kPublishFile)));
    return json == null ? const Publication() : Publication.fromJson(json);
  }

  void edit(Publication Function(Publication current) change) {
    final current = state.value;
    if (current == null) return;
    final next = change(current);
    state = AsyncData(next);
    if (_dir == null) return; // без проєкту зберігати нікуди
    _unsaved = next;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 600), () => unawaited(flush()));
  }

  /// Дописує незбережене. Викликається й перед виходом з програми.
  Future<void> flush() {
    _timer?.cancel();
    final data = _unsaved;
    final dir = _dir;
    _unsaved = null;
    if (data == null || dir == null) return _writing;
    return _writing = _writing.then((_) async {
      try {
        await writeJsonAtomic(File(p.join(dir, kPublishFile)), data.toJson());
      } on FileSystemException {
        _unsaved ??= data; // спробуємо з наступною зміною
      }
    });
  }
}

final publicationProvider = AsyncNotifierProvider<PublicationController, Publication>(
  PublicationController.new,
);

class CaptionJob {
  const CaptionJob({this.busy = false, this.error});

  final bool busy;
  final String? error;
}

/// Запит описів і хештегів.
class CaptionController extends Notifier<CaptionJob> {
  Completer<void>? _cancel;

  @override
  CaptionJob build() {
    ref.onDispose(cancel);
    ref.watch(projectControllerProvider.select((s) => s?.dir));
    return const CaptionJob();
  }

  void cancel() {
    final c = _cancel;
    if (c != null && !c.isCompleted) c.complete();
  }

  /// Що звучить у ролику: за планом монтажу, а без нього — з усіх кліпів.
  Future<({String text, int seconds})> _spoken() async {
    final session = ref.read(projectControllerProvider)!;
    final plan = await ref.read(editPlanProvider.future);
    if (plan != null) {
      return (
        text: plan.subtitles.map((w) => w.text).join(' '),
        seconds: plan.segments.isEmpty ? 0 : plan.segments.last.outEndMs ~/ 1000,
      );
    }
    final texts = <String>[];
    for (final clip in session.project.clips) {
      final path = clip.transcriptPath;
      if (path == null) continue;
      final t = await ref.read(transcriptProvider(session.absolute(path)).future);
      if (t != null) texts.add(t.text);
    }
    return (text: texts.join('\n'), seconds: session.project.editedDuration.inSeconds);
  }

  Future<void> generate() async {
    final session = ref.read(projectControllerProvider);
    if (state.busy || session == null) return;
    state = const CaptionJob(busy: true);
    final cancel = _cancel = Completer<void>();
    // Поки Claude пише, екран не має перебудувати контролер публікації.
    final keep = ref.listen(publicationProvider, (_, _) {});
    try {
      await ref.read(publicationProvider.future);
      final settings = await ref.read(settingsProvider.future);
      final files = await ref.read(promptFilesProvider.future);
      final spoken = await _spoken();
      final claude = ClaudeService(
        ref.read(processRunnerProvider),
        executable: settings.path(Tool.claude),
        workDir: ref.read(claudeWorkDirProvider),
      );
      final reply = await claude.ask(
        buildCaptionPrompt(
          title: session.project.name,
          spoken: spoken.text,
          durationSec: spoken.seconds,
          bible: await files.bible(),
          permanentTags: settings.hashtags,
          hook: session.project.script?.chosenHook,
        ),
        captionSchema(),
        cancel: cancel.future,
      );
      if (ref.read(projectControllerProvider)?.dir != session.dir) return;
      final answer = Publication.fromJson(reply.data);
      if (answer.captions.isEmpty) {
        throw const ClaudeException('Claude не повернув описів. Спробуйте ще раз.');
      }
      final permanent = {for (final t in settings.hashtags) t.toLowerCase()};
      ref.read(publicationProvider.notifier).edit(
        (current) => current.copyWith(
          captions: answer.captions,
          hashtags: [
            for (final tag in answer.hashtags)
              if (!permanent.contains(tag.toLowerCase())) tag,
          ],
        ),
      );
      state = const CaptionJob();
    } on ClaudeLimitException {
      state = const CaptionJob(error: 'Ліміт Claude Pro вичерпано. Спробуйте пізніше.');
    } on ClaudeException catch (e) {
      state = CaptionJob(error: cancel.isCompleted ? null : e.message);
    } on FileSystemException catch (e) {
      state = CaptionJob(error: 'Не вдалося прочитати файл: ${e.message}');
    } finally {
      keep.close();
      _cancel = null;
    }
  }
}

final captionProvider = NotifierProvider<CaptionController, CaptionJob>(CaptionController.new);
