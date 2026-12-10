import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../models/edit_plan.dart';
import '../services/censor.dart';
import '../services/json_file.dart';
import '../services/media_tools.dart';
import '../services/renderer.dart';
import 'export_controller.dart';
import 'plan_controller.dart';
import 'processing.dart';
import 'project_controller.dart';
import 'providers.dart';
import 'publish_controller.dart';
import 'render_controller.dart';

/// Текст скрипта розмиття з асетів програми. У тестах підміняється.
final blurScriptProvider = Provider<Future<String> Function()>(
  (ref) => () => rootBundle.loadString('assets/tools/blur.py'),
);

/// Обличчя чи номер, знайдені у відео.
class BlurTrack {
  const BlurTrack({
    required this.id,
    required this.face,
    required this.fromMs,
    required this.toMs,
    required this.thumb,
    required this.weight,
  });

  factory BlurTrack.fromJson(Map<String, Object?> json) {
    var weight = 0;
    for (final box in json['boxes'] as List? ?? const []) {
      if (box is List && box.length == 5) weight += (box[3] as num).toInt() * (box[4] as num).toInt();
    }
    return BlurTrack(
      id: (json['id'] as num).toInt(),
      face: json['kind'] == 'face',
      fromMs: (json['from_ms'] as num?)?.toInt() ?? 0,
      toMs: (json['to_ms'] as num?)?.toInt() ?? 0,
      thumb: '${json['thumb'] ?? ''}',
      weight: weight,
    );
  }

  final int id;
  final bool face;
  final int fromMs;
  final int toMs;
  final String thumb;

  /// Скільки «місця» займає у відео: найбільше обличчя — мабуть, автор.
  final int weight;
}

/// Обличчя, яке найімовірніше належить авторові: його типово не розмиваємо.
int? mainFace(List<BlurTrack> tracks) {
  BlurTrack? best;
  for (final t in tracks) {
    if (t.face && (best == null || t.weight > best.weight)) best = t;
  }
  return best?.id;
}

/// Відбиток картинки: цензура міняє тільки субтитри й не скасовує знайдене.
String blurKey(ProjectSession session, EditPlan plan) =>
    planHash(plan, renderParts(session, plan));

String blurTracksPath(ProjectSession session) => p.join(session.dir, 'render', 'blur', 'tracks.json');

/// Знайдене у відео поточного плану; null — ще не шукали.
final blurTracksProvider = FutureProvider<List<BlurTrack>?>((ref) async {
  final session = ref.watch(projectControllerProvider);
  final plan = await ref.watch(editPlanProvider.future);
  if (session == null || plan == null) return null;
  final json = await readJsonWithBackup(File(blurTracksPath(session)));
  if (json == null || json['key'] != blurKey(session, plan)) return null;
  return [
    for (final t in json['tracks'] as List? ?? const [])
      if (t is Map<String, Object?>) BlurTrack.fromJson(t),
  ];
});

/// Запускає скрипт розмиття; відсотки приходять рядками `progress=N`.
Future<void> runBlurScript(
  Ref ref,
  List<String> args, {
  Future<void>? cancel,
  void Function(double value)? onProgress,
}) async {
  final settings = await ref.read(settingsProvider.future);
  final script = File(p.join(ref.read(settingsStoreProvider).file.parent.path, 'blur.py'));
  await script.parent.create(recursive: true);
  await script.writeAsString(await ref.read(blurScriptProvider)());
  try {
    final out = await ref.read(processRunnerProvider).run(
      settings.python.isEmpty ? 'python' : settings.python,
      ['-u', script.path, ...args],
      timeout: const Duration(hours: 1),
      cancel: cancel,
      onStdoutLine: (line) {
        if (!line.startsWith('progress=')) return;
        final percent = int.tryParse(line.substring('progress='.length).trim());
        if (percent != null) onProgress?.call(percent / 100);
      },
    );
    if (out.cancelled) throw const MediaException('Скасовано');
    if (!out.ok) {
      throw MediaException(
        out.stderr.contains('No module named')
            ? 'Для розмиття потрібні Python з бібліотекою OpenCV (pip install opencv-python).'
            : 'Розмиття не вдалося: ${out.tail(3)}',
      );
    }
  } on ProcessException {
    throw const MediaException('Не знайдено Python. Вкажіть шлях до python.exe в налаштуваннях.');
  }
}

class BlurJob {
  const BlurJob({this.busy = false, this.progress, this.message = '', this.error});

  final bool busy;
  final double? progress;
  final String message;
  final String? error;
}

class BlurController extends Notifier<BlurJob> {
  Completer<void>? _cancel;

  @override
  BlurJob build() {
    ref.onDispose(_stop);
    ref.watch(projectControllerProvider.select((s) => s?.dir));
    return const BlurJob();
  }

  void _stop() {
    final c = _cancel;
    if (c != null && !c.isCompleted) c.complete();
  }

  void cancel() {
    _stop();
    ref.read(renderControllerProvider.notifier).cancel();
  }

  /// Шукає обличчя й номери в готовому відео (за потреби спершу рендерить).
  Future<void> detect() async {
    final session = ref.read(projectControllerProvider);
    if (state.busy || session == null) return;
    state = const BlurJob(busy: true, message: 'Готую відео');
    final cancel = _cancel = Completer<void>();
    final keep = [
      ref.listen(publicationProvider, (_, _) {}),
      ref.listen(renderControllerProvider, (_, _) {}),
      ref.listen(exportProvider, (_, _) {}),
    ];
    try {
      final plan = await ref.read(editPlanProvider.future);
      if (plan == null) throw const MediaException('Спершу зробіть план монтажу в «Монтажі».');
      final video = await ref
          .read(exportProvider.notifier)
          .master(maskPlan(plan, await activeHits(ref)));
      state = const BlurJob(busy: true, progress: 0, message: 'Шукаю обличчя й номери');
      await runBlurScript(
        ref,
        ['detect', video, blurTracksPath(session), blurKey(session, plan)],
        cancel: cancel.future,
        onProgress: (v) =>
            state = BlurJob(busy: true, progress: v, message: 'Шукаю обличчя й номери'),
      );
      ref.invalidate(blurTracksProvider);
      final tracks = await ref.read(blurTracksProvider.future) ?? const <BlurTrack>[];
      final main = mainFace(tracks);
      ref.read(publicationProvider.notifier).edit((x) => x.copyWith(blurSkip: {?main}));
      state = const BlurJob();
    } on MediaException catch (e) {
      state = e.message == 'Скасовано' ? const BlurJob() : BlurJob(error: e.message);
    } on FileSystemException catch (e) {
      state = BlurJob(error: 'Не вдалося записати файли: ${e.message}');
    } finally {
      for (final sub in keep) {
        sub.close();
      }
      _cancel = null;
    }
  }
}

final blurProvider = NotifierProvider<BlurController, BlurJob>(BlurController.new);
