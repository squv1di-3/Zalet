import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/app_settings.dart';
import 'process_runner.dart';

/// Типова папка для ffmpeg, whisper.cpp і моделі (див. README).
const kToolsDir = r'D:\zalet\tools';

const kModelNames = [
  'ggml-large-v3-turbo-q5_0.bin',
  'ggml-large-v3-turbo.bin',
  'ggml-medium.bin',
  'ggml-small.bin',
];

class ToolStatus {
  const ToolStatus(this.ok, this.message);

  final bool ok;
  final String message;
}

class ToolChecker {
  ToolChecker(
    this._runner, {
    Map<String, String>? environment,
    this.minModelBytes = 20 * 1024 * 1024,
    this.toolsDir = kToolsDir,
  }) : _env = environment ?? Platform.environment;

  final ProcessRunner _runner;
  final Map<String, String> _env;
  final int minModelBytes;

  /// Де шукати інструменти, якщо їх немає в PATH.
  final String toolsDir;

  Future<Map<Tool, ToolStatus>> checkAll(AppSettings settings) async {
    final results = await Future.wait(
      Tool.values.map((tool) async => MapEntry(tool, await check(tool, settings.path(tool)))),
    );
    return Map.fromEntries(results);
  }

  Future<ToolStatus> check(Tool tool, String path) async {
    if (path.isEmpty) return const ToolStatus(false, 'Шлях не вказано');
    final file = File(path);
    if (!await file.exists()) return const ToolStatus(false, 'Файл не знайдено');
    if (!tool.isExecutable) return _checkModel(file);

    final ProcessOutput out;
    try {
      out = await _runner.run(path, _probeArguments(tool), timeout: const Duration(seconds: 20));
    } on ProcessException catch (e) {
      return ToolStatus(false, 'Не запускається: ${e.message}');
    }
    if (out.timedOut) return const ToolStatus(false, 'Програма не відповідає');

    final text = out.combined;
    final firstLine = text
        .split(RegExp(r'\r?\n'))
        .map((line) => line.trim())
        .firstWhere((line) => line.isNotEmpty, orElse: () => '');
    final looksRight = switch (tool) {
      Tool.ffmpeg || Tool.ffprobe => out.exitCode == 0 && text.contains('version'),
      Tool.whisper => text.toLowerCase().contains('usage'),
      Tool.claude => out.exitCode == 0 && text.contains('Claude Code'),
      Tool.whisperModel => false,
    };
    if (!looksRight) {
      return ToolStatus(false, 'Це не схоже на ${tool.label}: ${_short(firstLine)}');
    }
    return ToolStatus(true, tool == Tool.whisper ? 'whisper-cli працює' : _short(firstLine));
  }

  List<String> _probeArguments(Tool tool) => switch (tool) {
        Tool.ffmpeg || Tool.ffprobe => ['-hide_banner', '-version'],
        Tool.whisper => ['--help'],
        Tool.claude => ['--version'],
        Tool.whisperModel => const [],
      };

  Future<ToolStatus> _checkModel(File file) async {
    final size = await file.length();
    if (size < minModelBytes) return const ToolStatus(false, 'Файл замалий для моделі');
    final raf = await file.open();
    try {
      // Моделі whisper.cpp починаються з байтів "lmgg" (магічне число ggml).
      final magic = String.fromCharCodes(await raf.read(4));
      if (magic != 'lmgg') {
        return const ToolStatus(false, 'Це не модель whisper.cpp (потрібен файл ggml-….bin)');
      }
    } finally {
      await raf.close();
    }
    return ToolStatus(true, '${p.basename(file.path)}, ${(size / (1024 * 1024)).round()} МБ');
  }

  static String _short(String line) {
    final cut = line.split(' Copyright').first;
    return cut.length > 80 ? '${cut.substring(0, 80)}…' : cut;
  }

  /// Шукає програму в PATH і типових місцях. Повертає null, якщо не знайшов.
  Future<String?> detect(Tool tool, AppSettings current) async {
    for (final candidate in candidates(tool, current)) {
      if (await File(candidate).exists()) return candidate;
    }
    return null;
  }

  List<String> candidates(Tool tool, AppSettings current) {
    final home = _env['USERPROFILE'] ?? '';
    String sibling(Tool other, String exe) =>
        current.path(other).isEmpty ? '' : p.join(p.dirname(current.path(other)), exe);

    return [
      if (tool == Tool.ffprobe) sibling(Tool.ffmpeg, 'ffprobe.exe'),
      if (tool == Tool.ffmpeg) sibling(Tool.ffprobe, 'ffmpeg.exe'),
      if (tool.exeName != null) ..._inPath(tool.exeName!),
      ...switch (tool) {
        Tool.ffmpeg => [p.join(toolsDir, 'ffmpeg', 'bin', 'ffmpeg.exe')],
        Tool.ffprobe => [p.join(toolsDir, 'ffmpeg', 'bin', 'ffprobe.exe')],
        Tool.whisper => [
            p.join(toolsDir, 'whisper', 'whisper-cli.exe'),
            p.join(toolsDir, 'whisper', 'Release', 'whisper-cli.exe'),
          ],
        Tool.whisperModel => [for (final name in kModelNames) p.join(toolsDir, 'models', name)],
        Tool.claude => [p.join(home, '.local', 'bin', 'claude.exe')],
      },
    ].where((path) => path.isNotEmpty).toList();
  }

  Iterable<String> _inPath(String exe) => (_env['PATH'] ?? _env['Path'] ?? '')
      .split(';')
      .map((dir) => dir.trim())
      .where((dir) => dir.isNotEmpty)
      .map((dir) => p.join(dir, exe));
}
