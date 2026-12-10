import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zalet/models/app_settings.dart';
import 'package:zalet/services/process_runner.dart';
import 'package:zalet/services/settings_store.dart';
import 'package:zalet/services/voice_recorder.dart';
import 'package:zalet/state/create_controller.dart';
import 'package:zalet/state/providers.dart';
import 'package:zalet/state/voice_controller.dart';

import 'fakes.dart';

const deviceLog = '''
[dshow @ 000] "Integrated Camera" (video)
[dshow @ 000]   Alternative name "@device_pnp_x"
[dshow @ 000] "Microphone (Realtek(R) Audio)" (audio)
[dshow @ 000]   Alternative name "@device_cm_y"
[dshow @ 000] "Мікрофон гарнітури" (audio)
dummy: Immediate exit requested
''';

void main() {
  late Directory root;
  late ProviderContainer c;
  late FakeRunner runner;

  /// Скільки секунд «записує» фейковий ffmpeg.
  var seconds = 3;
  var devices = deviceLog;

  ProcessOutput handle(String exe, List<String> args, void Function(String)? onLine) {
    if (args.contains('-list_devices')) return out('', code: 1, stderr: devices);
    if (args.contains('dshow')) {
      File(args.last).writeAsBytesSync(List.filled(32000 * seconds + 44, 0));
      return out('');
    }
    if (args.any((a) => a.startsWith('silencedetect'))) return out('');
    return fakeMedia(exe, args, onLine);
  }

  setUp(() async {
    seconds = 3;
    devices = deviceLog;
    root = await Directory.systemTemp.createTemp('zalet_voice_');
    final settingsFile = File(p.join(root.path, 'settings.json'));
    var settings = const AppSettings().withProjectsDir(root.path);
    for (final tool in Tool.values) {
      settings = settings.withTool(tool, '${tool.name}.exe');
    }
    await SettingsStore(settingsFile).save(settings);
    runner = FakeRunner(handle);
    c = ProviderContainer(
      overrides: [
        settingsStoreProvider.overrideWithValue(SettingsStore(settingsFile)),
        processRunnerProvider.overrideWithValue(runner),
        voiceDirProvider.overrideWithValue(p.join(root.path, 'voice')),
      ],
    );
    c.listen(ideaControllerProvider, (_, _) {});
    c.listen(voiceControllerProvider, (_, _) {});
    await c.read(ideaControllerProvider.future);
    c.read(ideaControllerProvider.notifier).add();
  });

  tearDown(() async {
    await c.read(ideaControllerProvider.notifier).flush();
    c.dispose();
    for (var i = 0; ; i++) {
      try {
        return await root.delete(recursive: true);
      } on FileSystemException {
        if (i == 10) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
  });

  String id() => c.read(ideaControllerProvider).value!.selectedId!;
  String text() => c.read(ideaControllerProvider).value!.selected!.text;
  VoiceState voice() => c.read(voiceControllerProvider);
  VoiceController controller() => c.read(voiceControllerProvider.notifier);

  Future<void> recording() async {
    for (var i = 0; i < 200 && voice().phase != VoicePhase.recording; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(voice().phase, VoicePhase.recording, reason: voice().error);
  }

  List<File> leftovers() {
    final dir = Directory(p.join(root.path, 'voice'));
    return dir.existsSync() ? dir.listSync().whereType<File>().toList() : [];
  }

  test('only microphones are listed', () {
    expect(VoiceRecorder.parseDevices(deviceLog), [
      'Microphone (Realtek(R) Audio)',
      'Мікрофон гарнітури',
    ]);
  });

  test('records until stop, appends the words and removes the audio', () async {
    c.read(ideaControllerProvider.notifier).edit(id(), (i) => i.copyWith(text: 'Ідея:'));
    final done = controller().start(id());
    await recording();
    expect(text(), 'Ідея:');
    controller().stop();
    await done;
    expect(voice().phase, VoicePhase.idle);
    expect(voice().error, isNull);
    expect(text(), startsWith('Ідея: Привіт, друзі.'));
    expect(runner.calls.any((a) => a.contains('audio=Microphone (Realtek(R) Audio)')), isTrue);
    expect(leftovers(), isEmpty);
  });

  test('uses the chosen microphone', () async {
    await c.read(settingsProvider.notifier).setMicrophone('Мікрофон гарнітури');
    final done = controller().start(id());
    await recording();
    controller().stop();
    await done;
    expect(runner.calls.any((a) => a.contains('audio=Мікрофон гарнітури')), isTrue);
  });

  test('no microphone and a too short recording are explained', () async {
    devices = '[dshow @ 000] "Integrated Camera" (video)';
    await controller().start(id());
    expect(voice().error, contains('Мікрофон не знайдено'));

    devices = deviceLog;
    seconds = 0;
    final done = controller().start(id());
    await recording();
    controller().stop();
    await done;
    expect(voice().error, contains('занадто короткий'));
    expect(text(), '');
    expect(leftovers(), isEmpty);
  });

  test('deleting the idea throws the recording away', () async {
    final done = controller().start(id());
    await recording();
    c.read(ideaControllerProvider.notifier).delete(id());
    await done;
    expect(voice().phase, VoicePhase.idle);
    expect(voice().error, isNull);
    expect(runner.calls.any((a) => a.first.startsWith('whisper')), isFalse);
    expect(leftovers(), isEmpty);
  });
}
