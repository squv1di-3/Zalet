import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../models/app_settings.dart';
import '../services/media_tools.dart';
import '../services/voice_recorder.dart';
import '../services/whisper_service.dart';
import 'create_controller.dart';
import 'providers.dart';

/// Тимчасова папка для голосових записів.
final voiceDirProvider = Provider<String>(
  (ref) => p.join(Directory.systemTemp.path, 'zalet-voice'),
);

enum VoicePhase { idle, starting, recording, recognizing }

class VoiceState {
  const VoiceState({
    this.phase = VoicePhase.idle,
    this.ideaId,
    this.startedAt,
    this.error,
  });

  final VoicePhase phase;

  /// Ідея, для якої йде запис або яка показує [error].
  final String? ideaId;
  final DateTime? startedAt;
  final String? error;
}

/// Голосовий ввід: мікрофон → whisper → текст у полі ідеї.
class VoiceController extends Notifier<VoiceState> {
  Completer<void>? _stop;
  Completer<void>? _cancel;

  @override
  VoiceState build() {
    ref.onDispose(_complete);
    // Видалили ідею, поки диктували, — запис більше нікуди класти.
    ref.listen(ideaControllerProvider, (_, next) {
      final bank = next.value;
      final id = state.ideaId;
      if (bank == null || id == null || state.phase == VoicePhase.idle) return;
      if (!bank.ideas.any((i) => i.id == id)) cancel();
    });
    return const VoiceState();
  }

  void _complete() {
    for (final c in [_cancel, _stop]) {
      if (c != null && !c.isCompleted) c.complete();
    }
  }

  /// Перестати слухати й розпізнати записане.
  void stop() {
    final c = _stop;
    if (c != null && !c.isCompleted) c.complete();
  }

  /// Відкинути запис.
  void cancel() => _complete();

  void dismissError() {
    if (state.phase == VoicePhase.idle) state = const VoiceState();
  }

  Future<VoiceRecorder> _recorder() async {
    final settings = await ref.read(settingsProvider.future);
    return VoiceRecorder(ref.read(processRunnerProvider), ffmpeg: settings.path(Tool.ffmpeg));
  }

  Future<List<String>> devices() async => (await _recorder()).devices();

  /// Записує, розпізнає й дописує текст в ідею [id].
  Future<void> start(String id) async {
    if (state.phase != VoicePhase.idle) return;
    state = VoiceState(phase: VoicePhase.starting, ideaId: id);
    final stop = _stop = Completer<void>();
    final cancel = _cancel = Completer<void>();
    File? audio;
    String? error;
    try {
      final settings = await ref.read(settingsProvider.future);
      final recorder = await _recorder();
      final devices = await recorder.devices();
      if (devices.isEmpty) {
        throw const MediaException(
          'Мікрофон не знайдено. Перевірте, чи він під’єднаний і дозволений '
          'у параметрах Windows (Конфіденційність → Мікрофон).',
        );
      }
      final device = devices.contains(settings.microphone) ? settings.microphone : devices.first;
      final dir = await Directory(ref.read(voiceDirProvider)).create(recursive: true);
      audio = File(p.join(dir.path, 'voice-${DateTime.now().millisecondsSinceEpoch}.wav'));
      if (cancel.isCompleted) return;

      state = VoiceState(phase: VoicePhase.recording, ideaId: id, startedAt: DateTime.now());
      final length = await recorder.record(
        device,
        audio.path,
        stop: stop.future,
        cancel: cancel.future,
      );

      if (cancel.isCompleted) return;
      state = VoiceState(phase: VoicePhase.recognizing, ideaId: id);
      final runner = ref.read(processRunnerProvider);
      final media = MediaTools(
        runner,
        ffmpeg: settings.path(Tool.ffmpeg),
        ffprobe: settings.path(Tool.ffprobe),
      );
      // Поріг нижчий, ніж у монтажі: тихий мікрофон не має зійти за тишу.
      final silences = await media.detectSilence(
        audio.path,
        length,
        noiseDb: -45,
        cancel: cancel.future,
      );
      final transcript = await WhisperService(
        runner,
        executable: settings.path(Tool.whisper),
        model: settings.path(Tool.whisperModel),
      ).transcribe(
        audio.path,
        p.withoutExtension(audio.path),
        length,
        silences: silences,
        cancel: cancel.future,
      );
      if (cancel.isCompleted) return;
      final said = transcript.text.trim();
      if (said.isEmpty) {
        throw const MediaException(
          'Не почув слів. Говоріть ближче до мікрофона або виберіть інший.',
        );
      }
      ref.read(ideaControllerProvider.notifier).edit(id, (idea) {
        final before = idea.text.trimRight();
        return idea.copyWith(text: before.isEmpty ? said : '$before $said');
      });
    } on MediaException catch (e) {
      if (!cancel.isCompleted) error = e.message;
    } on FileSystemException catch (e) {
      error = 'Не вдалося зберегти запис: ${e.message}';
    } finally {
      if (audio != null) await MediaTools.deleteQuietly(audio.path);
      _stop = null;
      _cancel = null;
      if (ref.mounted) {
        state = error == null ? const VoiceState() : VoiceState(ideaId: id, error: error);
      }
    }
  }
}

final voiceControllerProvider = NotifierProvider<VoiceController, VoiceState>(VoiceController.new);
