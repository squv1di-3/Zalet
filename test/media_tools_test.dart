import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zalet/services/media_tools.dart';

import 'fakes.dart';

void main() {
  group('MediaInfo.parse', () {
    test('swaps sides for rotated phone video and reads fps and audio', () {
      final info = MediaInfo.parse(probeJson);
      expect(info.width, 1080);
      expect(info.height, 1920);
      expect(info.durationMs, 12480);
      expect(info.fps, closeTo(29.97, 0.01));
      expect(info.hasAudio, isTrue);
    });

    test('ignores cover art and rejects files without video', () {
      const audioOnly = '{"streams": [{"codec_type": "audio"}, '
          '{"codec_type": "video", "disposition": {"attached_pic": 1}}], '
          '"format": {"duration": "3"}}';
      expect(() => MediaInfo.parse(audioOnly), throwsA(isA<MediaException>()));
      expect(() => MediaInfo.parse('oops'), throwsA(isA<MediaException>()));
    });

    test('reads old-style rotate tag', () {
      const json = '{"streams": [{"codec_type": "video", "width": 640, "height": 360, '
          '"r_frame_rate": "25/1", "tags": {"rotate": "90"}}], "format": {"duration": "1.5"}}';
      final info = MediaInfo.parse(json);
      expect((info.width, info.height, info.fps, info.hasAudio), (360, 640, 25.0, false));
    });
  });

  group('proxy', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('zalet_media_'));
    tearDown(() => dir.delete(recursive: true));

    test('writes through .part, reports progress, scales short side to 540', () async {
      final runner = FakeRunner(fakeMedia);
      final tools = MediaTools(runner, ffmpeg: 'ffmpeg.exe', ffprobe: 'ffprobe.exe');
      final output = p.join(dir.path, 'a.mp4');
      final progress = <double>[];
      await tools.proxy('in.mov', output, const Duration(milliseconds: 12480),
          onProgress: progress.add);
      expect(File(output).existsSync(), isTrue);
      expect(File('$output.part').existsSync(), isFalse);
      expect(progress, [closeTo(0.5, 0.001)]);
      final args = runner.calls.single;
      expect(args.last, '$output.part');
      expect(args.join(' '), contains("if(gt(iw,ih),-2,540)"));
    });

    test('failed ffmpeg leaves no file and explains why', () async {
      final runner = FakeRunner((_, args, _) {
        File(args.last).writeAsStringSync('half');
        return out('', code: 1, stderr: 'line1\nInvalid data found when processing input');
      });
      final tools = MediaTools(runner, ffmpeg: 'ffmpeg.exe', ffprobe: 'ffprobe.exe');
      final output = p.join(dir.path, 'a.mp4');
      await expectLater(
        tools.proxy('in.mov', output, const Duration(seconds: 1)),
        throwsA(isA<MediaException>()
            .having((e) => e.message, 'message', contains('Invalid data'))),
      );
      expect(File(output).existsSync(), isFalse);
      expect(File('$output.part').existsSync(), isFalse);
    });
  });
}
