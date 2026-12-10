import 'dart:io';

import 'media_tools.dart';
import 'process_runner.dart';

/// Найдовший голосовий запис: далі ffmpeg зупиняється сам.
const kMaxVoice = Duration(minutes: 3);

/// Запис з мікрофона через ffmpeg (DirectShow).
class VoiceRecorder {
  const VoiceRecorder(this._runner, {required this.ffmpeg});

  final ProcessRunner _runner;
  final String ffmpeg;

  /// Назви мікрофонів, які бачить Windows.
  Future<List<String>> devices() async {
    // Список пишеться в stderr, а код виходу завжди помилковий: це нормально.
    final out = await _run(
      ['-hide_banner', '-list_devices', 'true', '-f', 'dshow', '-i', 'dummy'],
      timeout: const Duration(seconds: 20),
    );
    return parseDevices(out.stderr);
  }

  static List<String> parseDevices(String log) => [
    for (final match in RegExp(r'"([^"]+)"\s*\(audio\)').allMatches(log)) match.group(1)!,
  ];

  /// Пише [device] у [output] (WAV 16 кГц, моно), доки не завершиться [stop].
  Future<Duration> record(
    String device,
    String output, {
    required Future<void> stop,
    Future<void>? cancel,
  }) async {
    final out = await _run(
      [
        '-hide_banner', '-y', '-nostats', //
        '-f', 'dshow', '-audio_buffer_size', '50', '-i', 'audio=$device',
        '-t', '${kMaxVoice.inSeconds}',
        '-ac', '1', '-ar', '16000', '-c:a', 'pcm_s16le', '-f', 'wav', output,
      ],
      timeout: kMaxVoice + const Duration(seconds: 30),
      stop: stop,
      cancel: cancel,
    );
    if (out.cancelled) throw const MediaException('Скасовано');
    final file = File(output);
    if (!out.ok || !await file.exists()) {
      throw MediaException('Не вдалося записати з мікрофона «$device»: ${out.tail(2)}');
    }
    // 16 кГц × 2 байти; заголовок WAV малий і на оцінку не впливає.
    final length = Duration(milliseconds: await file.length() ~/ 32);
    if (length < const Duration(milliseconds: 500)) {
      throw const MediaException('Запис занадто короткий. Натисніть «Стоп» після того, як скажете.');
    }
    return length;
  }

  Future<ProcessOutput> _run(
    List<String> args, {
    required Duration timeout,
    Future<void>? stop,
    Future<void>? cancel,
  }) async {
    try {
      return await _runner.run(ffmpeg, args, timeout: timeout, stop: stop, cancel: cancel);
    } on ProcessException catch (e) {
      throw MediaException('Не вдалося запустити ffmpeg: ${e.message}');
    }
  }
}
