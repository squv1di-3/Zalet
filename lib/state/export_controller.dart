import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../models/edit_plan.dart';
import '../models/publication.dart';
import '../models/reminder.dart';
import '../services/media_tools.dart';
import '../services/renderer.dart';
import 'cover_controller.dart' show kCoverFile;
import 'plan_controller.dart';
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

class ExportJob {
  const ExportJob({this.busy = false, this.message = '', this.error, this.folder, this.at});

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

      state = const ExportJob(busy: true, message: 'Рендер відео');
      final video = await master(plan);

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
      state = ExportJob(folder: folder, at: at);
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
