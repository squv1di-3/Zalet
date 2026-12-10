import 'dart:async';
import 'dart:convert';
import 'dart:io';

class ProcessOutput {
  const ProcessOutput({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
    this.timedOut = false,
    this.cancelled = false,
  });

  final int exitCode;
  final String stdout;
  final String stderr;
  final bool timedOut;
  final bool cancelled;

  bool get ok => exitCode == 0 && !timedOut && !cancelled;

  String get combined => '$stdout\n$stderr';

  /// Останні рядки stderr: там ffmpeg і whisper пишуть причину помилки.
  String tail([int lines = 4]) {
    final all = stderr.trim().split(RegExp(r'\r?\n'));
    return all.skip(all.length > lines ? all.length - lines : 0).join('\n');
  }
}

/// Запуск зовнішніх програм (ffmpeg, whisper, claude) з тайм-аутом і скасуванням.
class ProcessRunner {
  const ProcessRunner();

  static const _decoder = Utf8Decoder(allowMalformed: true);

  /// Кидає [ProcessException], якщо програму не вдалося запустити.
  ///
  /// [onStdoutLine] і [onStderrLine] отримують кожен рядок одразу
  /// (прогрес ffmpeg приходить у stdout, прогрес whisper у stderr).
  /// Коли завершується [cancel], процес зупиняється.
  /// Коли завершується [stop], у stdin пишеться `q`: так ffmpeg закінчує запис
  /// і дописує файл.
  Future<ProcessOutput> run(
    String executable,
    List<String> arguments, {
    Duration timeout = const Duration(seconds: 30),
    String? stdin,
    Map<String, String>? environment,
    bool includeParentEnvironment = true,
    String? workingDirectory,
    void Function(String line)? onStdoutLine,
    void Function(String line)? onStderrLine,
    Future<void>? cancel,
    Future<void>? stop,
  }) async {
    final process = await Process.start(
      executable,
      arguments,
      environment: environment,
      includeParentEnvironment: includeParentEnvironment,
      workingDirectory: workingDirectory,
    );

    final outBuffer = StringBuffer();
    final outDone = process.stdout
        .transform(_decoder)
        .transform(const LineSplitter())
        .forEach((line) {
      outBuffer.writeln(line);
      onStdoutLine?.call(line);
    });
    final errBuffer = StringBuffer();
    final errDone = process.stderr
        .transform(_decoder)
        .transform(const LineSplitter())
        .forEach((line) {
      errBuffer.writeln(line);
      onStderrLine?.call(line);
    });
    if (stdin != null) process.stdin.add(utf8.encode(stdin));
    if (stop == null) {
      await process.stdin.close().catchError((Object _) {});
    } else {
      unawaited(process.stdin.done.catchError((Object _) {}));
      unawaited(stop.then((_) async {
        try {
          process.stdin.write('q');
          await process.stdin.close();
        } on Object {
          // процес уже завершився
        }
      }));
    }

    var cancelled = false;
    unawaited(cancel?.then((_) {
      cancelled = true;
      process.kill();
    }));

    var timedOut = false;
    final exitCode = await process.exitCode.timeout(timeout, onTimeout: () {
      timedOut = true;
      process.kill();
      return -1;
    });
    // Дочірні процеси можуть тримати потоки відкритими: не чекаємо вічно.
    const grace = Duration(seconds: 5);
    await outDone.timeout(grace, onTimeout: () {});
    await errDone.timeout(grace, onTimeout: () {});
    return ProcessOutput(
      exitCode: exitCode,
      stdout: outBuffer.toString(),
      stderr: errBuffer.toString(),
      timedOut: timedOut,
      cancelled: cancelled,
    );
  }
}
