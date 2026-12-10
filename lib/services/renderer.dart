import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import '../models/edit_plan.dart';
import 'json_file.dart';
import 'media_tools.dart';
import 'process_runner.dart';
import 'render_graph.dart';
import 'subtitles_ass.dart';

/// Журнал рендеру: що вже готово. Лежить у `render/<id>/journal.json`.
class RenderJournal {
  RenderJournal({
    required this.id,
    required this.planHash,
    required this.output,
    required this.parts,
    required this.createdAt,
    Set<int>? done,
    this.finished = false,
  }) : done = done ?? {};

  factory RenderJournal.fromJson(Map<String, Object?> json) => RenderJournal(
    id: '${json['id']}',
    planHash: '${json['planHash']}',
    output: '${json['output']}',
    parts: (json['parts'] as num?)?.toInt() ?? 0,
    createdAt: DateTime.tryParse('${json['createdAt']}') ?? DateTime.now(),
    done: {for (final i in (json['done'] as List? ?? const [])) (i as num).toInt()},
    finished: json['finished'] as bool? ?? false,
  );

  final String id;

  /// Відбиток плану: якщо план змінився, старий рендер не продовжується.
  final String planHash;
  final String output;
  final int parts;
  final DateTime createdAt;
  final Set<int> done;
  bool finished;

  Map<String, Object?> toJson() => {
    'version': 1,
    'id': id,
    'planHash': planHash,
    'output': output,
    'parts': parts,
    'createdAt': createdAt.toIso8601String(),
    'done': done.toList()..sort(),
    'finished': finished,
  };
}

/// Файл звуку чи музики з каталогу: назва й вміст.
typedef SoundAsset = ({String fileName, List<int> bytes});

/// Відбиток плану й оригіналів (FNV-1a), щоб знати, чи можна продовжити рендер.
String planHash(EditPlan plan, List<RenderPart> parts) {
  final text = jsonEncode({
    'plan': plan.toJson(),
    'sources': [for (final part in parts) part.sourcePath],
  });
  var hash = 0xcbf29ce484222325;
  for (final unit in utf8.encode(text)) {
    hash ^= unit;
    hash = (hash * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
  }
  return hash.toUnsigned(64).toRadixString(16).padLeft(16, '0');
}

/// Етап рендеру для показу людині.
class RenderProgress {
  const RenderProgress(this.value, this.message, {this.part, this.parts});

  final double value;
  final String message;
  final int? part;
  final int? parts;
}

/// Рендер плану частинами. Кожна частина — окремий запуск ffmpeg з оригіналу;
/// готові частини записані в журнал, тож після вимкнення світла рендер
/// продовжується з першої недоробленої.
class Renderer {
  Renderer(this._runner, {required this.ffmpeg});

  final ProcessRunner _runner;
  final String ffmpeg;

  static const journalName = 'journal.json';

  /// Знаходить недороблений рендер цього плану, якщо він є.
  static Future<RenderJournal?> findResumable(String renderRoot, String hash) async {
    final root = Directory(renderRoot);
    if (!await root.exists()) return null;
    RenderJournal? best;
    await for (final dir in root.list()) {
      if (dir is! Directory) continue;
      final json = await readJsonWithBackup(File(p.join(dir.path, journalName)));
      if (json == null) continue;
      final journal = RenderJournal.fromJson(json);
      if (journal.finished || journal.planHash != hash) continue;
      if (best == null || journal.createdAt.isAfter(best.createdAt)) best = journal;
    }
    return best;
  }

  /// Уже готове відео цього плану, щоб не рендерити вдруге.
  static Future<String?> findFinished(String renderRoot, String hash) async {
    final root = Directory(renderRoot);
    if (!await root.exists()) return null;
    RenderJournal? best;
    await for (final dir in root.list()) {
      if (dir is! Directory) continue;
      final json = await readJsonWithBackup(File(p.join(dir.path, journalName)));
      if (json == null) continue;
      final journal = RenderJournal.fromJson(json);
      if (!journal.finished || journal.planHash != hash) continue;
      if (!await File(journal.output).exists()) continue;
      if (best == null || journal.createdAt.isAfter(best.createdAt)) best = journal;
    }
    return best?.output;
  }

  /// Рендерить [plan] у [output]. [renderRoot] — `render\` у папці проєкту.
  /// Повертає шлях до готового відео.
  Future<String> render({
    required EditPlan plan,
    required List<RenderPart> parts,
    required String renderRoot,
    required String output,
    required List<int> fontBytes,
    required String fontFileName,
    required String fontFamily,
    Map<String, SoundAsset> sounds = const {},
    void Function(RenderProgress progress)? onProgress,
    Future<void>? cancel,
  }) async {
    if (parts.isEmpty) throw const MediaException('У плані немає що рендерити');
    for (final part in parts) {
      if (!await File(part.sourcePath).exists()) {
        throw MediaException('Оригінал не знайдено: ${part.sourcePath}');
      }
    }
    final hash = planHash(plan, parts);
    var journal = await findResumable(renderRoot, hash);
    journal ??= RenderJournal(
      id: await _freeId(renderRoot),
      planHash: hash,
      output: output,
      parts: parts.length,
      createdAt: DateTime.now(),
    );
    final dir = p.join(renderRoot, journal.id);
    final journalFile = File(p.join(dir, journalName));
    await Directory(p.join(dir, 'parts')).create(recursive: true);
    await Directory(p.join(dir, 'fonts')).create(recursive: true);
    await writeJsonAtomic(File(p.join(dir, 'plan.json')), plan.toJson());
    await writeJsonAtomic(journalFile, journal.toJson());

    // libass бере шрифт з папки рендеру: так не треба ставити його в систему.
    final fontCopy = File(p.join(dir, 'fonts', fontFileName));
    if (!await fontCopy.exists()) await fontCopy.writeAsBytes(fontBytes);
    // Продовжений рендер пише туди ж, куди й перший запуск.
    output = journal.output;

    final totalFrames = parts.fold<int>(0, (sum, part) => sum + part.frames);
    int doneFrames() => [
      for (final part in parts)
        if (journal!.done.contains(part.index)) part.frames,
    ].fold(0, (a, b) => a + b);
    // Склейка й стискання звуку — останні ~5 % роботи.
    // ffmpeg на старті частини іноді звітує час звуку, що випереджає відео:
    // прогрес ніколи не йде назад.
    var shown = 0.0;
    void report(double partsShare, String message, {int? part}) {
      shown = max(shown, partsShare * 0.95);
      onProgress?.call(RenderProgress(shown, message, part: part, parts: parts.length));
    }

    for (final part in parts) {
      final file = 'parts/${part.name}.mkv'; // ffmpeg і concat читають прямі риски
      if (journal.done.contains(part.index) && await File(p.join(dir, file)).exists()) continue;
      journal.done.remove(part.index);

      final message = 'Частина ${part.index + 1} з ${parts.length}';
      report(doneFrames() / totalFrames, message, part: part.index + 1);
      String? ass;
      if (plan.subtitles.isNotEmpty) {
        ass = 'parts/${part.name}.ass';
        await File(p.join(dir, ass)).writeAsString(
          buildAss(
            plan.subtitles,
            plan.style,
            fontFamily: fontFamily,
            fromMs: part.outStartMs,
            toMs: part.outEndMs,
          ),
        );
      }
      final graph = 'parts/${part.name}.graph';
      await File(p.join(dir, graph)).writeAsString(partGraph(part, assFile: ass));

      final before = doneFrames();
      final out = await _run(
        partArgs(part, graphFile: graph, output: '$file.part'),
        dir,
        Duration(seconds: 120 + part.frames), // ~1 с на кадр — з великим запасом
        cancel,
        (seconds) => report(
          (before + (seconds * EditPlan.fps).clamp(0, part.frames)) / totalFrames,
          message,
          part: part.index + 1,
        ),
      );
      final partFile = File(p.join(dir, '$file.part'));
      if (!out.ok) {
        await MediaTools.deleteQuietly(partFile.path);
        if (out.cancelled) throw const MediaException('Скасовано');
        throw MediaException('ffmpeg не зміг зробити частину ${part.index + 1}: ${out.tail(3)}');
      }
      await partFile.rename(p.join(dir, file));
      journal.done.add(part.index);
      await writeJsonAtomic(journalFile, journal.toJson());
    }

    // Склейка.
    report(1, 'Склеюю й стискаю звук');
    final list = StringBuffer();
    for (final part in parts) {
      list.writeln("file 'parts/${part.name}.mkv'");
    }
    await File(p.join(dir, 'concat.txt')).writeAsString(list.toString());

    // Музика й звуки: копії в папці рендеру, зведення під час склейки.
    Future<String?> soundFile(String id) async {
      final sound = sounds[id];
      if (sound == null) return null;
      final name = 'sounds/${sound.fileName}';
      final file = File(p.join(dir, name));
      await file.parent.create(recursive: true);
      await file.writeAsBytes(sound.bytes);
      return name;
    }

    final totalMs = msAtFrame(totalFrames);
    final musicFile = plan.music == null ? null : await soundFile(plan.music!);
    final music = musicFile == null ? null : MixSound(musicFile);
    final sfx = <MixSound>[];
    for (final cue in plan.sfx) {
      final file = await soundFile(cue.id);
      if (file != null && cue.atMs < totalMs) sfx.add(MixSound(file, cue.atMs));
    }
    String? mix;
    if (music != null || sfx.isNotEmpty) {
      mix = 'mix.graph';
      await File(p.join(dir, mix))
          .writeAsString(mixGraph(durationMs: totalMs, music: music, sfx: sfx));
    }
    await Directory(p.dirname(output)).create(recursive: true);
    final temp = '$output.part';
    final out = await _run(
      concatArgs(listFile: 'concat.txt', output: temp, graphFile: mix, music: music, sfx: sfx),
      dir,
      Duration(seconds: 300 + totalFrames ~/ 10),
      cancel,
      null,
    );
    if (!out.ok) {
      await MediaTools.deleteQuietly(temp);
      if (out.cancelled) throw const MediaException('Скасовано');
      throw MediaException('ffmpeg не зміг склеїти відео: ${out.tail(3)}');
    }
    await MediaTools.deleteQuietly(output);
    await File(temp).rename(output);
    journal.finished = true;
    await writeJsonAtomic(journalFile, journal.toJson());
    // Частини більше не потрібні: вони важать стільки ж, скільки відео.
    await Directory(p.join(dir, 'parts')).delete(recursive: true).catchError((Object _) {
      return Directory(dir);
    });
    onProgress?.call(RenderProgress(1, 'Готово', parts: parts.length));
    return output;
  }

  /// Нова папка рендеру: дата й час, а якщо така вже є — з номером.
  static Future<String> _freeId(String renderRoot) async {
    final stamp = DateTime.now()
        .toIso8601String()
        .replaceAll(RegExp(r'[^0-9]'), '')
        .substring(0, 14);
    var id = stamp;
    for (var n = 2; await Directory(p.join(renderRoot, id)).exists(); n++) {
      id = '${stamp}_$n';
    }
    return id;
  }

  Future<ProcessOutput> _run(
    List<String> args,
    String dir,
    Duration timeout,
    Future<void>? cancel,
    void Function(double seconds)? onSeconds,
  ) async {
    try {
      return await _runner.run(
        ffmpeg,
        args,
        timeout: timeout,
        workingDirectory: dir,
        cancel: cancel,
        onStdoutLine: onSeconds == null
            ? null
            : (line) {
                if (!line.startsWith('out_time_us=')) return;
                final us = int.tryParse(line.substring('out_time_us='.length));
                if (us != null && us >= 0) onSeconds(us / 1e6);
              },
      );
    } on ProcessException catch (e) {
      throw MediaException('Не вдалося запустити ffmpeg: ${e.message}');
    }
  }
}
