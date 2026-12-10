import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../models/app_settings.dart';
import '../models/project.dart';
import '../services/media_tools.dart';
import '../services/project_store.dart';
import 'providers.dart';

const kVideoExtensions = {'.mp4', '.mov', '.m4v', '.mkv', '.avi', '.webm', '.mts', '.3gp'};

final projectStoreProvider = Provider<ProjectStore>((ref) => const ProjectStore());

/// Як часто зберігати проєкт, якщо були зміни.
final autosaveIntervalProvider = Provider<Duration>((ref) => const Duration(seconds: 30));

/// Список проєктів у папці проєктів.
final projectListProvider = FutureProvider<List<ProjectSummary>>((ref) async {
  final dir = await ref.watch(settingsProvider.selectAsync((s) => s.projectsDir));
  return ref.watch(projectStoreProvider).list(dir);
});

class ProjectSession {
  const ProjectSession({
    required this.dir,
    required this.project,
    this.selectedClipId,
    this.progress = const {},
    this.recovered = false,
    this.savedAt,
    this.message,
  });

  final String dir;
  final Project project;
  final String? selectedClipId;

  /// Прогрес proxy за id кліпу, 0..1.
  final Map<String, double> progress;

  /// Проєкт відкрито після аварійного завершення програми.
  final bool recovered;
  final DateTime? savedAt;

  /// Повідомлення для користувача (наприклад, пропущені файли).
  final String? message;

  Clip? get selectedClip =>
      project.clips.where((clip) => clip.id == selectedClipId).firstOrNull;

  String absolute(String relative) => p.join(dir, relative);

  ProjectSession copyWith({
    Project? project,
    String? selectedClipId,
    Map<String, double>? progress,
    bool? recovered,
    DateTime? savedAt,
    String? message,
    bool clearMessage = false,
  }) =>
      ProjectSession(
        dir: dir,
        project: project ?? this.project,
        selectedClipId: selectedClipId ?? this.selectedClipId,
        progress: progress ?? this.progress,
        recovered: recovered ?? this.recovered,
        savedAt: savedAt ?? this.savedAt,
        message: clearMessage ? null : message ?? this.message,
      );
}

/// Відкритий проєкт: імпорт кліпів, proxy у фоні, автозбереження.
class ProjectController extends Notifier<ProjectSession?> {
  Timer? _autosave;
  bool _dirty = false;
  Future<void>? _running;
  Completer<void>? _cancelCurrent;
  String? _currentClipId;

  ProjectStore get _store => ref.read(projectStoreProvider);

  void _cancel() {
    final current = _cancelCurrent;
    if (current != null && !current.isCompleted) current.complete();
  }

  @override
  ProjectSession? build() {
    ref.onDispose(() {
      _autosave?.cancel();
      _cancel();
    });
    return null;
  }

  // ---------- відкриття й закриття ----------

  /// Відкриває останній проєкт, якщо він є. Викликається при запуску.
  Future<void> restoreLast() async {
    final settings = await ref.read(settingsProvider.future);
    final dir = settings.lastProjectDir;
    if (state != null || dir.isEmpty || !await _store.projectFile(dir).exists()) return;
    await open(dir);
  }

  Future<void> create(String name) async {
    final settings = await ref.read(settingsProvider.future);
    final dir = await _store.create(settings.projectsDir, Project.create(name.trim()));
    await open(dir);
  }

  Future<void> open(String dir) async {
    await close();
    final project = await _store.load(dir);
    if (project == null) throw MediaException('Не вдалося прочитати проєкт у $dir');
    final crashed = await _store.lock(dir);
    state = ProjectSession(
      dir: dir,
      project: project,
      selectedClipId: project.clips.firstOrNull?.id,
      recovered: crashed,
      savedAt: project.updatedAt,
    );
    _autosave = Timer.periodic(ref.read(autosaveIntervalProvider), (_) => save());
    await ref.read(settingsProvider.notifier).setLastProject(dir).catchError((Object _) {});
    unawaited(_processQueue()); // докінчити proxy, перервані вимкненням
  }

  /// Зберігає й закриває. Позначка «відкритий» знімається: наступний запуск не аварійний.
  Future<void> close({bool forget = false}) async {
    final session = state;
    if (session == null) return;
    _autosave?.cancel();
    _autosave = null;
    _cancel();
    await save();
    await _store.unlock(session.dir);
    state = null;
    if (forget) {
      await ref.read(settingsProvider.notifier).setLastProject('').catchError((Object _) {});
    }
    ref.invalidate(projectListProvider);
  }

  /// Зберігає, якщо були зміни. Викликається таймером кожні 30 с.
  Future<void> save() async {
    final session = state;
    if (session == null || !_dirty) return;
    _dirty = false;
    final project = session.project.copyWith(updatedAt: DateTime.now());
    try {
      await _store.save(session.dir, project);
      if (state?.dir == session.dir) state = state!.copyWith(savedAt: project.updatedAt);
    } on FileSystemException catch (e) {
      _dirty = true; // спробуємо наступного разу
      _setMessage('Не вдалося зберегти проєкт: ${e.message}');
    }
  }

  // ---------- кліпи ----------

  /// Додає відео; інші файли й повтори пропускає. Повертає кількість доданих.
  Future<int> addFiles(Iterable<String> paths) async {
    final session = state;
    if (session == null) return 0;
    final known = {for (final clip in session.project.clips) p.normalize(clip.sourcePath)};
    final added = <Clip>[];
    final skipped = <String>[];
    for (final path in paths) {
      final normalized = p.normalize(path);
      final isVideo = kVideoExtensions.contains(p.extension(path).toLowerCase());
      if (!isVideo || known.contains(normalized) || !await File(path).exists()) {
        skipped.add(p.basename(path));
        continue;
      }
      known.add(normalized);
      added.add(Clip(id: newId(), sourcePath: path, name: p.basenameWithoutExtension(path)));
    }
    if (added.isNotEmpty) {
      _update((s) => s.copyWith(
            project: s.project.copyWith(clips: [...s.project.clips, ...added]),
            selectedClipId: s.selectedClipId ?? added.first.id,
          ));
      await save(); // список кліпів важливий: не чекаємо 30 с
      unawaited(_processQueue());
    }
    _setMessage(skipped.isEmpty
        ? null
        : 'Пропущено (не відео або вже є): ${skipped.take(5).join(', ')}'
            '${skipped.length > 5 ? ' і ще ${skipped.length - 5}' : ''}');
    return added.length;
  }

  Future<void> removeClip(String clipId) async {
    final session = state;
    if (session == null) return;
    final clip = session.project.clips.where((c) => c.id == clipId).firstOrNull;
    if (clip == null) return;
    if (_currentClipId == clipId) _cancel();
    final rest = [for (final c in session.project.clips) if (c.id != clipId) c];
    _update((s) => ProjectSession(
          dir: s.dir,
          project: s.project.copyWith(clips: rest),
          selectedClipId: s.selectedClipId == clipId ? rest.firstOrNull?.id : s.selectedClipId,
          progress: {...s.progress}..remove(clipId),
          recovered: s.recovered,
          savedAt: s.savedAt,
        ));
    await save();
    for (final relative in [clip.thumbPath, clip.proxyPath]) {
      if (relative == null) continue;
      final file = File(session.absolute(relative));
      if (await file.exists()) await file.delete().catchError((Object _) => file);
    }
  }

  void select(String clipId) => state = state?.copyWith(selectedClipId: clipId);

  void retry(String clipId) {
    _update((s) => s.copyWith(
          project: s.project.updateClip(
              clipId, (c) => c.copyWith(proxyState: ProxyState.pending, clearError: true)),
        ));
    unawaited(_processQueue());
  }

  void dismissMessage() => state = state?.copyWith(clearMessage: true, recovered: false);

  // ---------- обробка у фоні ----------

  /// Завершується, коли всі кліпи в черзі оброблено.
  Future<void> whenIdle() async {
    while (_running != null) {
      await _running;
    }
  }

  Future<void> _processQueue() => _running ??= _runQueue().whenComplete(() {
        _running = null;
        final pending = state?.project.clips.any((c) => c.proxyState == ProxyState.pending);
        if (pending ?? false) unawaited(_processQueue()); // додали, поки черга завершувалась
      });

  Future<void> _runQueue() async {
    while (true) {
      final session = state;
      if (session == null) break;
      final next =
          session.project.clips.where((c) => c.proxyState == ProxyState.pending).firstOrNull;
      if (next == null) break;
      await _processClip(session.dir, next);
    }
  }

  Future<void> _processClip(String dir, Clip clip) async {
    final settings = await ref.read(settingsProvider.future);
    final tools = MediaTools(
      ref.read(processRunnerProvider),
      ffmpeg: settings.path(Tool.ffmpeg),
      ffprobe: settings.path(Tool.ffprobe),
    );
    final cancel = Completer<void>();
    _cancelCurrent = cancel;
    _currentClipId = clip.id;
    bool stillHere() => state?.dir == dir && state!.project.clips.any((c) => c.id == clip.id);
    void change(Clip Function(Clip) update) {
      if (stillHere()) _update((s) => s.copyWith(project: s.project.updateClip(clip.id, update)));
    }

    try {
      if (!File(clip.sourcePath).existsSync()) {
        throw const MediaException('Оригінал не знайдено: файл перемістили або видалили');
      }
      change((c) => c.copyWith(proxyState: ProxyState.working, clearError: true));
      var current = clip;
      if (!current.probed) {
        final info = await tools.probe(clip.sourcePath);
        current = current.copyWith(
          durationMs: info.durationMs,
          width: info.width,
          height: info.height,
          fps: info.fps,
          hasAudio: info.hasAudio,
        );
        change((_) => current.copyWith(proxyState: ProxyState.working));
      }
      if (!stillHere()) return;

      final thumb = p.join('thumbs', '${clip.id}.jpg');
      if (!File(p.join(dir, thumb)).existsSync()) {
        await Directory(p.join(dir, 'thumbs')).create(recursive: true);
        await tools.thumbnail(clip.sourcePath, p.join(dir, thumb), current.duration);
      }
      change((c) => c.copyWith(thumbPath: thumb));
      if (!stillHere()) return;

      final proxy = p.join('proxy', '${clip.id}.mp4');
      if (!File(p.join(dir, proxy)).existsSync()) {
        await Directory(p.join(dir, 'proxy')).create(recursive: true);
        await tools.proxy(
          clip.sourcePath,
          p.join(dir, proxy),
          current.duration,
          cancel: cancel.future,
          onProgress: (value) {
            if (stillHere()) {
              state = state!.copyWith(progress: {...state!.progress, clip.id: value});
            }
          },
        );
      }
      change((c) => c.copyWith(proxyPath: proxy, proxyState: ProxyState.ready));
    } on MediaException catch (e) {
      if (cancel.isCompleted) return; // скасовано: кліп видалили або проєкт закрили
      change((c) => c.copyWith(proxyState: ProxyState.failed, error: e.message));
    } on FileSystemException catch (e) {
      change((c) => c.copyWith(proxyState: ProxyState.failed, error: e.message));
    } on Object catch (e) {
      // Будь-яка інша помилка: позначаємо кліп, щоб черга не крутилась по колу.
      change((c) => c.copyWith(proxyState: ProxyState.failed, error: '$e'));
    } finally {
      if (state?.dir == dir) {
        state = state!.copyWith(progress: {...state!.progress}..remove(clip.id));
        await save(); // готовий proxy одразу фіксуємо в проєкті
      }
      _currentClipId = null;
    }
  }

  void _update(ProjectSession Function(ProjectSession) change) {
    final session = state;
    if (session == null) return;
    state = change(session);
    _dirty = true;
  }

  void _setMessage(String? message) {
    final session = state;
    if (session == null) return;
    state = message == null ? session.copyWith(clearMessage: true) : session.copyWith(message: message);
  }
}

final projectControllerProvider =
    NotifierProvider<ProjectController, ProjectSession?>(ProjectController.new);
