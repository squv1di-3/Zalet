import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../models/app_settings.dart';
import '../models/edit_plan.dart';
import '../services/media_tools.dart';
import '../services/render_graph.dart';
import '../services/renderer.dart';
import 'plan_controller.dart';
import 'project_controller.dart';
import 'providers.dart';

/// Шрифт субтитрів: файл з асетів програми й назва гарнітури всередині нього.
const kSubtitleFontAsset = 'assets/fonts/Unbounded-Bold.ttf';
const kSubtitleFontFamily = 'Unbounded';

/// Байти шрифту субтитрів. У тестах підміняється.
final subtitleFontProvider = FutureProvider<List<int>>(
  (ref) async => (await rootBundle.load(kSubtitleFontAsset)).buffer.asUint8List(),
);

/// Байти звуку чи музики з асетів (шлях з каталогу). У тестах підміняється.
final soundBytesProvider = FutureProvider.family<List<int>, String>(
  (ref, path) async => (await rootBundle.load('assets/$path')).buffer.asUint8List(),
);

/// Частини рендеру для плану: кожен шматок — з оригіналу (не з proxy).
List<RenderPart> renderParts(ProjectSession session, EditPlan plan) => splitPlan(plan, {
  for (final c in session.project.clips)
    if (c.probed)
      c.id: (path: c.sourcePath, width: c.width, height: c.height, hasAudio: c.hasAudio),
});

String renderRoot(ProjectSession session) => p.join(session.dir, 'render');

/// Недороблений рендер поточного плану (після вимкнення світла чи скасування).
final resumableRenderProvider = FutureProvider<RenderJournal?>((ref) async {
  final session = ref.watch(projectControllerProvider);
  final plan = await ref.watch(editPlanProvider.future);
  if (session == null || plan == null) return null;
  final parts = renderParts(session, plan);
  if (parts.isEmpty) return null;
  final journal = await Renderer.findResumable(renderRoot(session), planHash(plan, parts));
  return journal == null || journal.done.isEmpty ? null : journal;
});

/// Назва готового файлу: «Назва проєкту 2026-12-10 19-05.mp4».
String exportPath(ProjectSession session, DateTime now) {
  final safe = session.project.name.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '').trim();
  String two(int v) => v.toString().padLeft(2, '0');
  final stamp = '${now.year}-${two(now.month)}-${two(now.day)} ${two(now.hour)}-${two(now.minute)}';
  return p.join(session.dir, 'export', '${safe.isEmpty ? 'Відео' : safe} $stamp.mp4');
}

class RenderJob {
  const RenderJob({
    this.busy = false,
    this.progress = 0,
    this.message = '',
    this.error,
    this.output,
  });

  final bool busy;
  final double progress;
  final String message;
  final String? error;

  /// Останнє готове відео.
  final String? output;
}

class RenderController extends Notifier<RenderJob> {
  Completer<void>? _cancel;

  @override
  RenderJob build() {
    ref.onDispose(cancel);
    // Інший проєкт — інший стан.
    ref.watch(projectControllerProvider.select((s) => s?.dir));
    return const RenderJob();
  }

  void cancel() {
    final c = _cancel;
    if (c != null && !c.isCompleted) c.complete();
  }

  void dismiss() => state = RenderJob(output: state.output);

  /// Рендерить поточний план. Якщо є недороблений рендер цього плану,
  /// продовжує його з першої неготової частини.
  /// [override] — змінений план (наприклад, із замаскованими словами).
  Future<String?> render({EditPlan? override}) async {
    if (state.busy) return null;
    final session = ref.read(projectControllerProvider);
    if (session == null) return null;
    final EditPlan? plan = override ?? await ref.read(editPlanProvider.future);
    if (plan == null) {
      state = const RenderJob(error: 'Спершу зробіть план монтажу.');
      return null;
    }
    final parts = renderParts(session, plan);
    if (parts.isEmpty) {
      state = const RenderJob(error: 'У плані немає жодного шматка з робочого кліпу.');
      return null;
    }

    state = const RenderJob(busy: true, message: 'Готуюся');
    final cancel = _cancel = Completer<void>();
    try {
      final settings = await ref.read(settingsProvider.future);
      final font = await ref.read(subtitleFontProvider.future);
      final catalog = await ref.read(catalogProvider.future);
      final sounds = <String, SoundAsset>{};
      for (final id in {?plan.music, for (final cue in plan.sfx) cue.id}) {
        final path = catalog.byId(id)?.path;
        if (path == null) continue;
        sounds[id] = (
          fileName: p.basename(path),
          bytes: await ref.read(soundBytesProvider(path).future),
        );
      }
      final output =
          await Renderer(
            ref.read(processRunnerProvider),
            ffmpeg: settings.path(Tool.ffmpeg),
          ).render(
            plan: plan,
            parts: parts,
            renderRoot: renderRoot(session),
            output: exportPath(session, DateTime.now()),
            fontBytes: font,
            fontFileName: p.basename(kSubtitleFontAsset),
            fontFamily: kSubtitleFontFamily,
            sounds: sounds,
            cancel: cancel.future,
            onProgress: (pr) {
              if (ref.mounted) {
                state = RenderJob(busy: true, progress: pr.value, message: pr.message);
              }
            },
          );
      if (!ref.mounted) return output;
      state = RenderJob(output: output);
      return output;
    } on MediaException catch (e) {
      if (ref.mounted) {
        state = e.message == 'Скасовано' ? const RenderJob() : RenderJob(error: e.message);
      }
    } on FileSystemException catch (e) {
      if (ref.mounted) {
        state = RenderJob(
          error: 'Не вдалося записати відео: ${e.message}${e.path == null ? '' : ' (${e.path})'}',
        );
      }
    } finally {
      _cancel = null;
      if (ref.mounted) ref.invalidate(resumableRenderProvider);
    }
    return null;
  }
}

final renderControllerProvider = NotifierProvider<RenderController, RenderJob>(
  RenderController.new,
);

/// Показує файл у Провіднику.
Future<void> revealInExplorer(String path) async {
  if (!Platform.isWindows) return;
  await Process.start('explorer.exe', ['/select,', path]);
}
