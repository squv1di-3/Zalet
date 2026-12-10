import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:zalet/models/project.dart';
import 'package:zalet/models/transcript.dart';

import 'fakes.dart';

void main() {
  final silences = parseSilences(silenceLog, 12480);

  test('silencedetect log: clamps negatives, closes silence at the end', () {
    expect(silences, const [TimeRange(0, 820), TimeRange(4200, 7000), TimeRange(11900, 12480)]);
    expect(parseSilences('no silence here', 5000), isEmpty);
  });

  test('pauses to cut keep a margin next to speech, edges go fully', () {
    final cuts = pausesToCut(silences, 12480, minPauseMs: 500, padMs: 100);
    expect(cuts, const [TimeRange(0, 720), TimeRange(4300, 6900), TimeRange(12000, 12480)]);
    expect(totalMs(cuts), 3800);
    expect(pausesToCut(silences, 12480, minPauseMs: 1000), const [TimeRange(4300, 6900)]);
    expect(keepRanges(12480, cuts), const [TimeRange(720, 4300), TimeRange(6900, 12000)]);
    expect(keepRanges(1000, const []), const [TimeRange(0, 1000)]);
  });

  test('whisper words: joins split Cyrillic bytes, keeps punctuation, drops noise', () {
    final t = Transcript.fromWhisper(latin1.encode(whisperJson()), silences: silences);
    expect(t.language, 'uk');
    expect(t.words.map((w) => w.text), ['Привіт,', 'друзі.', 'Сьогодні', 'кава']);
    // Мова почалась із кінцем паузи (0,82 с), whisper позначив 0,9 с.
    expect(t.words.first.startMs, 820);
    final friends = t.words[1];
    // Кінець слова — початок наступного.
    expect((friends.startMs, friends.endMs), (1400, 2500));
    // Останнє слово перед паузою закінчується з її початком.
    expect(t.words.last.endMs, 4200);
    expect(friends.probability, closeTo(0.55, 0.001));
    expect(friends.doubtful, isFalse);
    expect(t.words.first.probability, closeTo(0.9, 0.001)); // кома не знижує впевненість
  });

  test('without silences the made-up phrase stays (nothing to check against)', () {
    final t = Transcript.fromWhisper(latin1.encode(whisperJson()));
    expect(t.words.map((w) => w.text), contains('Дякую'));
    expect(t.words.map((w) => w.text), isNot(contains('[Музика]')));
  });

  test('DTW time wins over offsets; words just inside a pause edge are kept', () {
    String raw(String s) => String.fromCharCodes(utf8.encode(s));
    Map<String, Object?> tok(String text, int from, int dtw) => {
          'text': raw(text),
          'offsets': {'from': from, 'to': from},
          't_dtw': dtw,
          'p': 0.9,
        };
    final json = jsonEncode({
      'transcription': [
        {
          'tokens': [tok(' Привіт', 0, 136), tok(' друзі', 2000, 182), tok('.', 2000, 244)],
        },
        {
          'tokens': [tok(' Кава', 3000, 312), tok(' вдома', 3000, 446), tok(' ой', 3000, 600)],
        },
      ],
    });
    final t = Transcript.fromWhisper(latin1.encode(json),
        silences: const [TimeRange(0, 1130), TimeRange(4523, 7891)]);
    expect(t.words.map((w) => (w.text, w.startMs, w.endMs)), [
      ('Привіт', 1130, 1820), // DTW 1,36 с → до кінця паузи 1,13 с
      ('друзі.', 1820, 3120),
      ('Кава', 3120, 4460),
      ('вдома', 4460, 4540), // до паузи 4,523 с, але не коротше 80 мс
      // «ой» на 6,0 с — посеред паузи 4,5–7,9 с: вигадка, відкинуте
    ]);
  });

  test('transcript survives a round trip and rejects garbage', () {
    final t = Transcript.fromWhisper(latin1.encode(whisperJson()), silences: silences);
    final back = Transcript.fromJson(jsonDecode(jsonEncode(t.toJson())) as Map<String, Object?>);
    expect(back.text, 'Привіт, друзі. Сьогодні кава');
    expect(back.words[1].endMs, 2500);
    expect(() => Transcript.fromWhisper(utf8.encode('{oops')), throwsFormatException);
  });

  test('project cut settings and edited duration', () {
    final clip = Clip(id: 'a', sourcePath: 'a.mp4', name: 'a', durationMs: 12480,
        silences: silences, analysisState: AnalysisState.ready);
    var project = Project.create('x').copyWith(clips: [clip]);
    expect(project.editedDuration, const Duration(milliseconds: 12480 - 3800));
    project = project.copyWith(cutPauses: false);
    expect(project.editedDuration, const Duration(milliseconds: 12480));
    final restored = Project.fromJson(
        jsonDecode(jsonEncode(project.copyWith(minPauseMs: 900).toJson())) as Map<String, Object?>);
    expect((restored.cutPauses, restored.minPauseMs), (false, 900));
    expect(restored.clips.single.silences, silences);
  });
}
