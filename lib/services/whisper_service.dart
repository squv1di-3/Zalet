import 'dart:async';
import 'dart:io';
import 'dart:math';

import '../models/transcript.dart';
import 'media_tools.dart';
import 'process_runner.dart';

/// Мова, яку розпізнає whisper.
const kSpeechLanguage = 'uk';

/// Розпізнавання мови локально через whisper.cpp (`whisper-cli`).
class WhisperService {
  WhisperService(this._runner, {required this.executable, required this.model});

  final ProcessRunner _runner;
  final String executable;
  final String model;

  static final _progress = RegExp(r'progress\s*=\s*(\d+)%');

  /// Розпізнає [audio] (WAV 16 кГц) і повертає слова з таймкодами.
  /// [workBase] — шлях без розширення для тимчасового файлу whisper.
  Future<Transcript> transcribe(
    String audio,
    String workBase,
    Duration duration, {
    List<TimeRange> silences = const [],
    String language = kSpeechLanguage,
    void Function(double progress)? onProgress,
    Future<void>? cancel,
  }) async {
    final raw = File('$workBase.json');
    final ProcessOutput out;
    try {
      out = await _runner.run(
        executable,
        [
          '-m', model, //
          '-f', audio,
          '-l', language,
          '-ojf', '-of', workBase,
          '-np', '-pp',
          // Точні таймкоди слів (DTW); з flash attention DTW не працює.
          if (dtwPreset(model) case final preset?) ...['-dtw', preset, '-nfa'],
        ],
        // Модель вантажиться кілька секунд; на відеокарті хвилина мови — секунди,
        // на процесорі може бути в рази довше.
        timeout: Duration(seconds: 120 + max(60, duration.inSeconds * 3)),
        onStderrLine: (line) {
          final match = _progress.firstMatch(line);
          if (match != null && onProgress != null) {
            onProgress((int.parse(match.group(1)!) / 100).clamp(0.0, 1.0));
          }
        },
        cancel: cancel,
      );
    } on ProcessException catch (e) {
      throw MediaException('Не вдалося запустити whisper: ${e.message}');
    }
    try {
      if (out.cancelled) throw const MediaException('Скасовано');
      if (out.timedOut) throw const MediaException('whisper працював задовго й був зупинений');
      if (!out.ok || !await raw.exists()) {
        throw MediaException('whisper не зміг розпізнати мову: ${_reason(out)}');
      }
      try {
        return Transcript.fromWhisper(await raw.readAsBytes(), silences: silences);
      } on FormatException catch (e) {
        throw MediaException(e.message);
      }
    } finally {
      await MediaTools.deleteQuietly(raw.path);
    }
  }

  /// Назва набору DTW для моделі за іменем файлу, наприклад
  /// `ggml-large-v3-turbo-q5_0.bin` → `large.v3.turbo`. Невідома модель — без DTW.
  static String? dtwPreset(String modelPath) {
    final name = modelPath.split(RegExp(r'[\\/]')).last.toLowerCase();
    const presets = [
      'large-v3-turbo', 'large-v3', 'large-v2', 'large-v1', //
      'medium.en', 'medium', 'small.en', 'small', 'base.en', 'base', 'tiny.en', 'tiny',
    ];
    for (final preset in presets) {
      if (name.contains(preset)) return preset.replaceAll('-', '.');
    }
    return null;
  }

  static String _reason(ProcessOutput out) {
    final log = out.combined.toLowerCase();
    if (log.contains('out of memory') || log.contains('cudamalloc')) {
      return 'бракує пам’яті відеокарти. Закрийте ігри чи інші важкі програми й спробуйте ще раз';
    }
    if (log.contains('failed to load model') || log.contains('failed to initialize')) {
      return 'не вдалося завантажити модель. Перевірте шлях у налаштуваннях';
    }
    return out.tail(2);
  }
}
