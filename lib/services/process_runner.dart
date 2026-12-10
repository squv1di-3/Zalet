import 'dart:async';
import 'dart:convert';
import 'dart:io';

class ProcessOutput {
  const ProcessOutput({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
    this.timedOut = false,
  });

  final int exitCode;
  final String stdout;
  final String stderr;
  final bool timedOut;

  String get combined => '$stdout\n$stderr';
}

/// Запуск зовнішніх програм (ffmpeg, whisper, claude) з тайм-аутом.
class ProcessRunner {
  const ProcessRunner();

  static const _decoder = Utf8Decoder(allowMalformed: true);

  /// Кидає [ProcessException], якщо програму не вдалося запустити.
  Future<ProcessOutput> run(
    String executable,
    List<String> arguments, {
    Duration timeout = const Duration(seconds: 30),
    String? stdin,
    Map<String, String>? environment,
    bool includeParentEnvironment = true,
    String? workingDirectory,
  }) async {
    final process = await Process.start(
      executable,
      arguments,
      environment: environment,
      includeParentEnvironment: includeParentEnvironment,
      workingDirectory: workingDirectory,
    );
    final out = process.stdout.transform(_decoder).join();
    final err = process.stderr.transform(_decoder).join();
    if (stdin != null) process.stdin.add(utf8.encode(stdin));
    await process.stdin.close().catchError((Object _) {});

    var timedOut = false;
    final exitCode = await process.exitCode.timeout(timeout, onTimeout: () {
      timedOut = true;
      process.kill();
      return -1;
    });
    // Дочірні процеси можуть тримати потоки відкритими: не чекаємо вічно.
    const grace = Duration(seconds: 5);
    return ProcessOutput(
      exitCode: exitCode,
      stdout: await out.timeout(grace, onTimeout: () => ''),
      stderr: await err.timeout(grace, onTimeout: () => ''),
      timedOut: timedOut,
    );
  }
}
