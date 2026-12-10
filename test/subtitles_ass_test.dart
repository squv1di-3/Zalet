import 'package:flutter_test/flutter_test.dart';
import 'package:zalet/models/edit_plan.dart';
import 'package:zalet/services/subtitles_ass.dart';

const words = [
  SubtitleWord('Привіт,', 0, 400),
  SubtitleWord('друзі.', 450, 900, lineBreakAfter: true),
  SubtitleWord('Кава', 1500, 1900),
  SubtitleWord('{вдома}', 1950, 2600, lineBreakAfter: true),
];

List<String> events(String ass) => ass.split('\n').where((l) => l.startsWith('Dialogue:')).toList();

void main() {
  test('colors are written BGR and time in centiseconds', () {
    expect(assColor('#C6F432'), '&H0032F4C6');
    expect(assColor('0B0B0E'), '&H000E0B0B');
    expect(assTime(1234), '0:00:01.23');
    expect(assTime(3723450), '1:02:03.45');
    expect(assTime(-5), '0:00:00.00');
  });

  test('lines follow line breaks', () {
    expect(subtitleLines(words).map((l) => l.length), [2, 2]);
  });

  test('each word is highlighted in turn and stays lit until the next word', () {
    final ass = buildAss(words, const SubtitleStyle(), fontFamily: 'Unbounded');
    expect(ass, contains('PlayResX: 1080'));
    expect(ass, contains('Style: Main,Unbounded,78,'));
    final e = events(ass);
    expect(e, hasLength(4));
    const lime = r'{\c&H0032F4C6\fscx108\fscy108}';
    expect(e[0], startsWith('Dialogue: 0,0:00:00.00,0:00:00.45,Main'));
    expect(e[0], endsWith('$limeПривіт,{\\c&H00FFFFFF\\fscx100\\fscy100} друзі.'));
    expect(e[1], contains('0:00:00.45,0:00:00.90'));
    expect(
      e[1],
      contains(
        'Привіт, $lime'
        'друзі.',
      ),
    );
    // Фігурні дужки — команди ASS, у тексті вони замінені.
    expect(e[3], contains('(вдома)'));
    expect(e[3], isNot(contains('{вдома}')));
  });

  test('a part gets only its own words, shifted to start from zero', () {
    final e = events(
      buildAss(words, const SubtitleStyle(), fontFamily: 'Unbounded', fromMs: 700, toMs: 2000),
    );
    // «друзі.» з 0,7 с (обрізано), «Кава» повністю, «вдома» — до кінця частини.
    expect(e, hasLength(3));
    expect(e[0], contains('0:00:00.00,0:00:00.20'));
    expect(e[1], contains('0:00:00.80,0:00:01.25'));
    expect(e[2], contains('0:00:01.25,0:00:01.30'));
  });

  test('uppercase style', () {
    final e = events(
      buildAss(
        words.take(1).toList(),
        const SubtitleStyle(uppercase: true),
        fontFamily: 'Unbounded',
      ),
    );
    expect(e.single, contains('ПРИВІТ,'));
  });
}
