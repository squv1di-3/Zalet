import 'dart:math';

import '../models/edit_plan.dart';

/// Субтитри у форматі ASS для ffmpeg (libass).
///
/// Рядок показується від першого до останнього слова; слово, що звучить,
/// підсвічене кольором і трохи збільшене. Кожне слово — окрема подія,
/// яка триває до початку наступного слова, тож рядок не блимає.

/// #RRGGBB → &H00BBGGRR (ASS зберігає кольори задом наперед).
String assColor(String hex) {
  final h = hex.replaceFirst('#', '').padLeft(6, '0').toUpperCase();
  return '&H00${h.substring(4, 6)}${h.substring(2, 4)}${h.substring(0, 2)}';
}

/// 1234 мс → 0:00:01.23 (ASS рахує в сотих частках секунди).
String assTime(int ms) {
  final cs = (max(0, ms) / 10).round();
  final h = cs ~/ 360000;
  final m = (cs ~/ 6000) % 60;
  final s = (cs ~/ 100) % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return '$h:${two(m)}:${two(s)}.${two(cs % 100)}';
}

String _escape(String text) =>
    text.replaceAll(r'\', '/').replaceAll('{', '(').replaceAll('}', ')').replaceAll('\n', ' ');

/// Рядки субтитрів: слова до позначки [SubtitleWord.lineBreakAfter].
List<List<SubtitleWord>> subtitleLines(List<SubtitleWord> words) {
  final lines = <List<SubtitleWord>>[];
  var current = <SubtitleWord>[];
  for (final w in words) {
    current.add(w);
    if (w.lineBreakAfter) {
      lines.add(current);
      current = [];
    }
  }
  if (current.isNotEmpty) lines.add(current);
  return lines;
}

/// ASS для відрізка фінального відео [fromMs, toMs): час подій зсувається так,
/// щоб відрізок починався з нуля (кожна частина рендериться окремо).
String buildAss(
  List<SubtitleWord> words,
  SubtitleStyle style, {
  required String fontFamily,
  int fromMs = 0,
  int? toMs,
}) {
  final end = toMs ?? (1 << 31);
  final marginV = (EditPlan.height * style.bottomPercent / 100).round();
  final buffer = StringBuffer()
    ..writeln('[Script Info]')
    ..writeln('ScriptType: v4.00+')
    ..writeln('PlayResX: ${EditPlan.width}')
    ..writeln('PlayResY: ${EditPlan.height}')
    ..writeln('WrapStyle: 0')
    ..writeln('ScaledBorderAndShadow: yes')
    ..writeln()
    ..writeln('[V4+ Styles]')
    ..writeln(
      'Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, '
      'BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, '
      'BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding',
    )
    ..writeln(
      'Style: Main,$fontFamily,${style.sizePx},${assColor(style.color)},'
      '${assColor(style.color)},${assColor(style.outline)},&H80000000,-1,0,0,0,100,100,0,0,'
      '1,${style.outlinePx},0,2,90,90,$marginV,1',
    )
    ..writeln()
    ..writeln('[Events]')
    ..writeln('Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text');

  final color = assColor(style.color);
  final highlight = assColor(style.highlight);
  for (final line in subtitleLines(words)) {
    final texts = [for (final w in line) _escape(style.uppercase ? w.text.toUpperCase() : w.text)];
    for (var i = 0; i < line.length; i++) {
      final start = line[i].startMs;
      // Слово світиться до наступного слова; останнє — до свого кінця.
      final stop = i + 1 < line.length ? line[i + 1].startMs : line[i].endMs;
      final a = max(start, fromMs);
      final b = min(stop, end);
      if (b - a < 10) continue;
      final text = [
        for (var j = 0; j < texts.length; j++)
          j == i
              ? '{\\c$highlight\\fscx108\\fscy108}${texts[j]}{\\c$color\\fscx100\\fscy100}'
              : texts[j],
      ].join(' ');
      buffer.writeln(
        'Dialogue: 0,${assTime(a - fromMs)},${assTime(b - fromMs)},Main,,0,0,0,,$text',
      );
    }
  }
  return buffer.toString();
}
