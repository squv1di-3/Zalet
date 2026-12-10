import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../models/transcript.dart';
import 'process_runner.dart';

class MediaException implements Exception {
  const MediaException(this.message);

  final String message;

  @override
  String toString() => message;
}

class MediaInfo {
  const MediaInfo({
    required this.durationMs,
    required this.width,
    required this.height,
    required this.fps,
    required this.hasAudio,
  });

  final int durationMs;

  /// Розміри з урахуванням повороту (вертикальне відео з телефона — висота більша).
  final int width;
  final int height;
  final double fps;
  final bool hasAudio;

  /// Розбирає JSON від `ffprobe -show_format -show_streams`.
  static MediaInfo parse(String json) {
    final Object? decoded;
    try {
      decoded = jsonDecode(json);
    } on FormatException {
      throw const MediaException('ffprobe повернув незрозумілу відповідь');
    }
    if (decoded is! Map) throw const MediaException('ffprobe повернув незрозумілу відповідь');
    final streams = (decoded['streams'] as List? ?? const []).whereType<Map>().toList();
    final video = streams.where((s) {
      final disposition = s['disposition'];
      final isCover = disposition is Map && disposition['attached_pic'] == 1;
      return s['codec_type'] == 'video' && !isCover;
    }).firstOrNull;
    if (video == null) throw const MediaException('У файлі немає відео');

    var width = (video['width'] as num?)?.toInt() ?? 0;
    var height = (video['height'] as num?)?.toInt() ?? 0;
    if (_rotation(video).abs() % 180 == 90) (width, height) = (height, width);

    final format = decoded['format'] is Map ? decoded['format'] as Map : const {};
    final seconds = double.tryParse('${format['duration'] ?? video['duration'] ?? ''}') ?? 0;
    if (seconds <= 0) throw const MediaException('Не вдалося визначити тривалість');

    return MediaInfo(
      durationMs: (seconds * 1000).round(),
      width: width,
      height: height,
      fps: _rate('${video['avg_frame_rate']}') ?? _rate('${video['r_frame_rate']}') ?? 0,
      hasAudio: streams.any((s) => s['codec_type'] == 'audio'),
    );
  }

  static int _rotation(Map stream) {
    for (final item in (stream['side_data_list'] as List? ?? const []).whereType<Map>()) {
      final value = item['rotation'];
      if (value is num) return value.round();
    }
    final tags = stream['tags'];
    if (tags is Map) return int.tryParse('${tags['rotate'] ?? ''}') ?? 0;
    return 0;
  }

  static double? _rate(String value) {
    final parts = value.split('/');
    final a = double.tryParse(parts.first);
    final b = parts.length > 1 ? double.tryParse(parts[1]) : 1.0;
    if (a == null || b == null || a <= 0 || b <= 0) return null;
    return a / b;
  }
}

/// Робота з ffmpeg і ffprobe: аналіз кліпу, мініатюра, proxy.
class MediaTools {
  MediaTools(this._runner, {required this.ffmpeg, required this.ffprobe});

  final ProcessRunner _runner;
  final String ffmpeg;
  final String ffprobe;

  /// Коротша сторона proxy-копії.
  static const proxyShortSide = 540;
  static const thumbShortSide = 240;

  static String scaleShortSide(int size) =>
      "scale='if(gt(iw,ih),-2,$size)':'if(gt(iw,ih),$size,-2)'";

  Future<MediaInfo> probe(String path) async {
    final out = await _start(ffprobe, [
      '-v', 'error', '-print_format', 'json', '-show_format', '-show_streams', path, //
    ], const Duration(minutes: 1));
    if (!out.ok) throw MediaException('ffprobe не зміг прочитати файл: ${out.tail(2)}');
    return MediaInfo.parse(out.stdout);
  }

  Future<void> thumbnail(String source, String output, Duration duration) async {
    final at = Duration(milliseconds: min(1000, duration.inMilliseconds ~/ 2));
    final out = await _start(ffmpeg, [
      '-hide_banner', '-nostdin', '-y', //
      '-ss', (at.inMilliseconds / 1000).toStringAsFixed(3),
      '-i', source,
      '-frames:v', '1', '-vf', scaleShortSide(thumbShortSide), '-q:v', '4',
      output,
    ], const Duration(minutes: 1));
    if (!out.ok) throw MediaException('Не вдалося зробити мініатюру: ${out.tail(2)}');
  }

  /// Легка копія для перегляду. Пише спершу в .part, щоб недороблений файл
  /// після вимкнення світла ніколи не вважався готовим.
  Future<void> proxy(
    String source,
    String output,
    Duration duration, {
    void Function(double progress)? onProgress,
    Future<void>? cancel,
  }) async {
    final part = '$output.part';
    final totalUs = max(1, duration.inMicroseconds);
    final out = await _start(
      ffmpeg,
      [
        '-hide_banner', '-nostdin', '-y', '-nostats', //
        '-i', source,
        '-map', '0:v:0', '-map', '0:a:0?',
        '-vf', '${scaleShortSide(proxyShortSide)},format=yuv420p',
        '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '26', '-g', '15',
        '-c:a', 'aac', '-b:a', '128k', '-ac', '2',
        '-movflags', '+faststart',
        '-progress', 'pipe:1',
        '-f', 'mp4', part,
      ],
      Duration(seconds: max(600, duration.inSeconds * 10)),
      onStdoutLine: (line) {
        if (onProgress == null || !line.startsWith('out_time_us=')) return;
        final us = int.tryParse(line.substring('out_time_us='.length));
        if (us != null && us >= 0) onProgress((us / totalUs).clamp(0.0, 1.0));
      },
      cancel: cancel,
    );
    await _finish(out, part, output, 'зробити proxy');
  }

  /// Вирізає фрагмент у новий файл. Перекодовує, щоб межі були точні,
  /// а не по найближчому ключовому кадру.
  Future<void> cut(
    String source,
    String output,
    Duration start,
    Duration length, {
    void Function(double progress)? onProgress,
    Future<void>? cancel,
  }) async {
    final part = '$output.part';
    final totalUs = max(1, length.inMicroseconds);
    String seconds(Duration d) => (d.inMilliseconds / 1000).toStringAsFixed(3);
    final out = await _start(
      ffmpeg,
      [
        '-hide_banner', '-nostdin', '-y', '-nostats', //
        '-ss', seconds(start), '-i', source, '-t', seconds(length),
        '-map', '0:v:0', '-map', '0:a:0?',
        '-vf', 'format=yuv420p',
        '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '18',
        '-c:a', 'aac', '-b:a', '192k',
        '-movflags', '+faststart',
        '-progress', 'pipe:1',
        '-f', 'mp4', part,
      ],
      Duration(seconds: max(600, length.inSeconds * 20)),
      onStdoutLine: (line) {
        if (onProgress == null || !line.startsWith('out_time_us=')) return;
        final us = int.tryParse(line.substring('out_time_us='.length));
        if (us != null && us >= 0) onProgress((us / totalUs).clamp(0.0, 1.0));
      },
      cancel: cancel,
    );
    await _finish(out, part, output, 'вирізати фрагмент');
  }

  /// Звук для whisper і пошуку тиші: 16 кГц, моно, WAV.
  Future<void> extractAudio(String source, String output, Duration duration,
      {Future<void>? cancel}) async {
    final part = '$output.part';
    final out = await _start(
      ffmpeg,
      [
        '-hide_banner', '-nostdin', '-y', '-nostats', //
        '-i', source,
        '-map', '0:a:0', '-vn', '-ac', '1', '-ar', '16000', '-c:a', 'pcm_s16le',
        '-f', 'wav', part,
      ],
      Duration(seconds: max(300, duration.inSeconds * 2)),
      cancel: cancel,
    );
    await _finish(out, part, output, 'витягти звук');
  }

  /// Паузи в записі. [noiseDb]: тихіше за це вважається тишею.
  Future<List<TimeRange>> detectSilence(String audio, Duration duration,
      {double noiseDb = -35, Future<void>? cancel}) async {
    final out = await _start(
      ffmpeg,
      [
        '-hide_banner', '-nostdin', '-nostats', //
        '-i', audio,
        '-af', 'silencedetect=noise=${noiseDb}dB:d=0.25',
        '-f', 'null', '-',
      ],
      Duration(seconds: max(300, duration.inSeconds * 2)),
      cancel: cancel,
    );
    if (out.cancelled) throw const MediaException('Скасовано');
    if (!out.ok) throw MediaException('ffmpeg не зміг знайти паузи: ${out.tail(2)}');
    return parseSilences(out.stderr, duration.inMilliseconds);
  }

  static Future<void> _finish(ProcessOutput out, String part, String output, String what) async {
    if (out.cancelled) {
      await _deleteQuietly(part);
      throw const MediaException('Скасовано');
    }
    if (!out.ok) {
      await _deleteQuietly(part);
      throw MediaException('ffmpeg не зміг $what: ${out.tail(2)}');
    }
    await _deleteQuietly(output);
    await File(part).rename(output);
  }

  Future<ProcessOutput> _start(
    String exe,
    List<String> args,
    Duration timeout, {
    void Function(String)? onStdoutLine,
    Future<void>? cancel,
  }) async {
    try {
      return await _runner.run(exe, args,
          timeout: timeout, onStdoutLine: onStdoutLine, cancel: cancel);
    } on ProcessException catch (e) {
      throw MediaException('Не вдалося запустити ${exe.split(r'\').last}: ${e.message}');
    }
  }

  static Future<void> deleteQuietly(String path) => _deleteQuietly(path);

  static Future<void> _deleteQuietly(String path) async {
    try {
      await File(path).delete();
    } on FileSystemException {
      // файлу могло й не бути
    }
  }
}
