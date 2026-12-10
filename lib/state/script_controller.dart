import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/app_settings.dart';
import '../models/idea.dart';
import '../models/script.dart';
import '../services/claude_service.dart';
import '../services/prompt_files.dart';
import '../services/script_prompt.dart';
import 'create_controller.dart';
import 'plan_controller.dart' show claudeWorkDirProvider;
import 'providers.dart';

/// Вбудовані зразки промптів. У тестах підміняється.
final promptDefaultsProvider = Provider<Future<String> Function(String name)>(
  (ref) => (name) => rootBundle.loadString('assets/prompts/$name'),
);

/// Файли промптів у поточній папці проєктів.
final promptFilesProvider = FutureProvider<PromptFiles>((ref) async {
  final dir = await ref.watch(settingsProvider.selectAsync((s) => s.projectsDir));
  return PromptFiles(dir, ref.watch(promptDefaultsProvider));
});

/// Стан запиту сценарію.
class ScriptJob {
  const ScriptJob({this.busyId, this.errorId, this.error, this.limited = false});

  /// Ідея, для якої Claude зараз пише.
  final String? busyId;

  /// Ідея, на якій сталася помилка [error].
  final String? errorId;
  final String? error;
  final bool limited;
}

class ScriptController extends Notifier<ScriptJob> {
  Completer<void>? _cancel;

  @override
  ScriptJob build() {
    ref.onDispose(cancel);
    return const ScriptJob();
  }

  void cancel() {
    final c = _cancel;
    if (c != null && !c.isCompleted) c.complete();
  }

  void dismissError() => state = ScriptJob(busyId: state.busyId);

  /// Пише сценарій для ідеї [id] і зберігає його в банку.
  Future<bool> generate(String id) async {
    if (state.busyId != null) return false;
    Idea? idea() => ref.read(ideaControllerProvider).value?.ideas.where((i) => i.id == id).firstOrNull;
    final source = idea();
    if (source == null) return false;
    if (source.isEmpty) {
      state = ScriptJob(errorId: id, error: 'Спершу опишіть ідею.');
      return false;
    }

    state = ScriptJob(busyId: id);
    final cancel = _cancel = Completer<void>();
    try {
      final files = await ref.read(promptFilesProvider.future);
      await files.ensureAll();
      final settings = await ref.read(settingsProvider.future);
      final claude = ClaudeService(
        ref.read(processRunnerProvider),
        executable: settings.path(Tool.claude),
        workDir: ref.read(claudeWorkDirProvider),
      );
      final reply = await claude.ask(
        buildScriptPrompt(
          idea: source,
          template: await files.format(source.format),
          bible: await files.bible(),
        ),
        scriptSchema(),
        cancel: cancel.future,
      );
      final script = Script.fromJson(reply.data).copyWith(
        model: reply.model,
        createdAt: DateTime.now(),
      );
      if (!script.isValid) {
        throw const ClaudeException('Claude повернув порожній сценарій. Спробуйте ще раз.');
      }
      if (idea() == null) return false; // ідею тим часом видалили
      ref.read(ideaControllerProvider.notifier).edit(id, (i) => i.copyWith(script: script));
      state = const ScriptJob();
      return true;
    } on ClaudeLimitException {
      state = ScriptJob(
        errorId: id,
        error: 'Ліміт Claude Pro вичерпано. Спробуйте пізніше: ідея збережена.',
        limited: true,
      );
    } on ClaudeException catch (e) {
      state = e.message == 'Скасовано' ? const ScriptJob() : ScriptJob(errorId: id, error: e.message);
    } on FileSystemException catch (e) {
      state = ScriptJob(errorId: id, error: 'Не вдалося прочитати файл промпту: ${e.message}');
    } finally {
      _cancel = null;
    }
    return false;
  }
}

final scriptControllerProvider = NotifierProvider<ScriptController, ScriptJob>(ScriptController.new);
