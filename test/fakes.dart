import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:zalet/services/process_runner.dart';

typedef FakeHandler = ProcessOutput Function(
    String exe, List<String> args, void Function(String line)? onLine);

/// Підміна запуску програм: відповідає за правилами з тесту.
class FakeRunner implements ProcessRunner {
  FakeRunner(this.handler);

  FakeHandler handler;
  final calls = <List<String>>[];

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
    Future<void>? cancel,
  }) async {
    calls.add([executable, ...arguments]);
    await Future<void>.delayed(Duration.zero);
    return handler(executable, arguments, onStdoutLine);
  }
}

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

/// Поводиться як справжні ffprobe й ffmpeg: створює вихідні файли.
ProcessOutput fakeMedia(String exe, List<String> args, void Function(String)? onLine) {
  final name = p.basename(exe);
  if (name.startsWith('ffprobe')) return out(probeJson);
  final output = args.last;
  if (args.contains('-progress')) {
    onLine?.call('out_time_us=6240000');
    onLine?.call('progress=end');
  }
  File(output).writeAsStringSync('video');
  return out('');
}
