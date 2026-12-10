import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:zalet/services/process_runner.dart';

typedef FakeHandler = ProcessOutput Function(
  String exe,
  List<String> args,
  void Function(String line)? onLine,
);

/// Підміна запуску програм: відповідає за правилами з тесту.
class FakeRunner implements ProcessRunner {
  FakeRunner(this.handler);

  FakeHandler handler;
  final calls = <List<String>>[];

  /// Останній запуск: що пішло в stdin і з яким оточенням.
  String? lastStdin;
  Map<String, String>? lastEnvironment;
  bool? lastIncludeParent;
  String? lastWorkingDirectory;

  @override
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
    calls.add([executable, ...arguments]);
    lastStdin = stdin;
    lastEnvironment = environment;
    lastIncludeParent = includeParentEnvironment;
    lastWorkingDirectory = workingDirectory;
    fakeWorkingDirectory = workingDirectory;
    await Future<void>.delayed(Duration.zero);
    // Запис триває, доки його не зупинять.
    if (stop != null) await Future.any([stop, ?cancel]);
    // Обробник пише прогрес туди, де його слухають (ffmpeg — stdout, whisper — stderr).
    return handler(executable, arguments, onStdoutLine ?? onStderrLine);
  }
}

/// Робоча папка поточного запуску: відносні шляхи рахуються від неї, як у справжніх програм.
String? fakeWorkingDirectory;

ProcessOutput out(String stdout, {int code = 0, String stderr = ''}) =>
    ProcessOutput(exitCode: code, stdout: stdout, stderr: stderr);

const probeJson = '''
{"streams": [
  {"codec_type": "video", "width": 1920, "height": 1080, "avg_frame_rate": "30000/1001",
   "side_data_list": [{"side_data_type": "Display Matrix", "rotation": -90}]},
  {"codec_type": "audio"}
 ],
 "format": {"duration": "12.480000"}}
''';

/// Лог silencedetect: пауза на початку, посередині й у кінці (кліп 12,48 с).
const silenceLog = '''
[silencedetect @ 0000] silence_start: -0.0213
[silencedetect @ 0000] silence_end: 0.82 | silence_duration: 0.84
[silencedetect @ 0000] silence_start: 4.2
[silencedetect @ 0000] silence_end: 7.0 | silence_duration: 2.8
[silencedetect @ 0000] silence_start: 11.9
''';

Map<String, Object?> token(String text, int from, int to, [double p = 0.9]) => {
  'text': text,
  'offsets': {'from': from, 'to': to},
  'p': p,
};

/// Вивід whisper: «Привіт, друзі. Сьогодні кава» + вигадка в довгій тиші.
/// Літера «д» у «друзі» розірвана між токенами (байти D0 | B4).
String whisperJson() {
  String raw(List<int> bytes) => String.fromCharCodes(bytes);
  final u = utf8.encode;
  final tokens = [
    token('[_BEG_]', 0, 0),
    token(raw(u(' Привіт')), 900, 1300),
    token(',', 1300, 1350, 0.1),
    token(raw([...u(' '), 0xD0]), 1400, 1450),
    token(raw([0xB4, ...u('рузі')]), 1450, 1900, 0.2),
    token('.', 1900, 1950),
    token('[_TT_100]', 2000, 2000),
  ];
  final second = [token(raw(u(' Сьогодні')), 2500, 3100), token(raw(u(' кава')), 3200, 3900)];
  final hallucination = [
    token(raw(u(' Дякую')), 4500, 5200),
    token(raw(u(' [Музика]')), 5300, 6000),
  ];
  final json = jsonEncode({
    'result': {'language': 'uk'},
    'transcription': [
      {'tokens': tokens},
      {'tokens': second},
      {'tokens': hallucination},
    ],
  });
  // whisper пише сирі байти, а не \u-послідовності: імітуємо це.
  return json;
}

/// Вивід `claude -p --output-format json` з готовим structured_output.
ProcessOutput claudeOut(Map<String, Object?> data) => out(
  jsonEncode({
    'type': 'result',
    'subtype': 'success',
    'is_error': false,
    'result': jsonEncode(data),
    'structured_output': data,
    'modelUsage': {'claude-sonnet-5-5': {}},
  }),
);

/// Що «відповідає Claude» у фейковому запуску.
Map<String, Object?> Function(String prompt) claudeAnswer = (_) => const {
  'segments': [],
  'dropped': [],
  'fixes': [],
  'effects': [],
  'sfx': [],
  'notes': '',
};

/// Поводиться як справжні ffprobe, ffmpeg і whisper: створює вихідні файли.
ProcessOutput fakeMedia(String exe, List<String> args, void Function(String)? onLine) {
  final name = p.basename(exe);
  if (name.startsWith('ffprobe')) return out(probeJson);
  if (name.startsWith('claude')) return claudeOut(claudeAnswer(''));
  if (name.startsWith('whisper')) {
    onLine?.call('whisper_print_progress_callback: progress =  50%');
    final base = args[args.indexOf('-of') + 1];
    File('$base.json').writeAsBytesSync(latin1.encode(whisperJson()));
    return out('');
  }
  if (args.any((a) => a.startsWith('silencedetect'))) return out('', stderr: silenceLog);
  final output = args.last;
  if (args.contains('-progress')) {
    onLine?.call('out_time_us=6240000');
    onLine?.call('progress=end');
  }
  final dir = fakeWorkingDirectory;
  File(dir == null || p.isAbsolute(output) ? output : p.join(dir, output))
      .writeAsStringSync('video');
  return out('');
}
