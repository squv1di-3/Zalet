import 'dart:math';

import '../models/app_settings.dart';
import '../models/edit_plan.dart';
import '../models/zone.dart';
import 'censor.dart';
import 'post_process.dart';

/// Попередження. Публікацію воно не блокує.
class Warn {
  const Warn(this.title, this.detail, {this.atMs, this.box});

  final String title;
  final String detail;
  final int? atMs;

  /// Що саме в кадрі: left, top, right, bottom у відсотках.
  final ({double left, double top, double right, double bottom})? box;
}

String _sec(int ms) => (ms / 1000).toStringAsFixed(1).replaceAll('.', ',');

/// Де закінчується перша фраза: на розділовому знаку або паузі.
int hookEndMs(EditPlan plan) {
  final words = plan.subtitles;
  if (words.isEmpty) return 0;
  for (var i = 0; i < words.length; i++) {
    if (RegExp(r'[.!?…]$').hasMatch(words[i].text)) return words[i].endMs;
    if (i + 1 < words.length && words[i + 1].startMs - words[i].endMs >= 400) {
      return words[i].endMs;
    }
  }
  return words.last.endMs;
}

/// Рядки субтитрів: текст і з якої мілісекунди.
List<({String text, int startMs})> subtitleLines(EditPlan plan) {
  final lines = <({String text, int startMs})>[];
  final words = <String>[];
  var start = 0;
  for (final w in plan.subtitles) {
    if (words.isEmpty) start = w.startMs;
    words.add(w.text);
    if (w.lineBreakAfter) {
      lines.add((text: words.join(' '), startMs: start));
      words.clear();
    }
  }
  if (words.isNotEmpty) lines.add((text: words.join(' '), startMs: start));
  return lines;
}

/// Приблизний прямокутник рядка субтитрів у відсотках кадру.
({double left, double top, double right, double bottom}) lineBox(
  String text,
  SubtitleStyle style,
) {
  // Unbounded широкий: літера — близько 0,62 розміру шрифту.
  final full = text.length * style.sizePx * 0.62;
  // Поля субтитрів у рендері — по 90 пікселів з боків.
  const widest = EditPlan.width - 180.0;
  final rows = max(1, (full / widest).ceil());
  final width = min(full, widest) / EditPlan.width * 100;
  final bottom = 100.0 - style.bottomPercent;
  final height = rows * style.sizePx * 1.25 / EditPlan.height * 100;
  return (left: 50 - width / 2, top: bottom - height, right: 50 + width / 2, bottom: bottom);
}

({double left, double top, double right, double bottom}) logoBox(LogoCorner corner) {
  // Висота логотипа наперед невідома: вважаємо його квадратним.
  const w = kLogoWidth / EditPlan.width * 100;
  const h = kLogoWidth / EditPlan.height * 100;
  const x = 48 / EditPlan.width * 100;
  final left = corner.left ? x : 100 - x - w;
  final top = corner.top ? 200 / EditPlan.height * 100 : 100 - 480 / EditPlan.height * 100 - h;
  return (left: left, top: top, right: left + w, bottom: top + h);
}

/// Перевірки, для яких не треба Claude.
List<Warn> localChecks(
  EditPlan plan, {
  required List<Zone> zones,
  required List<CensorHit> uncensored,
  LogoCorner? logo,
}) {
  final warnings = <Warn>[];

  if (plan.subtitles.isNotEmpty) {
    final first = plan.subtitles.first.startMs;
    final end = hookEndMs(plan);
    if (first > 1000) {
      warnings.add(
        Warn('Пізній старт', 'Перші ${_sec(first)} с ніхто нічого не каже.', atMs: 0),
      );
    }
    if (end > 2000) {
      warnings.add(
        Warn(
          'Довгий хук',
          'Перша фраза закінчується на ${_sec(end)} с. Краще вкластися у 2 с.',
          atMs: 0,
        ),
      );
    }
  }

  final lines = subtitleLines(plan);
  for (final zone in zones) {
    ({String text, int startMs})? firstHit;
    var count = 0;
    for (final line in lines) {
      final b = lineBox(line.text, plan.style);
      if (!zone.overlaps(b.left, b.top, b.right, b.bottom)) continue;
      firstHit ??= line;
      count++;
    }
    if (firstHit != null) {
      warnings.add(
        Warn(
          'Субтитри в небезпечній зоні',
          '${zone.name}: рядків — $count, наприклад «${firstHit.text}».',
          atMs: firstHit.startMs,
          box: lineBox(firstHit.text, plan.style),
        ),
      );
    }
    if (logo != null) {
      final b = logoBox(logo);
      if (zone.overlaps(b.left, b.top, b.right, b.bottom)) {
        warnings.add(
          Warn('Водяний знак у небезпечній зоні', zone.name, atMs: 0, box: b),
        );
      }
    }
  }

  for (final hit in uncensored) {
    warnings.add(Warn('Мат без цензури', '«${hit.text}»', atMs: hit.startMs));
  }
  return warnings;
}

/// Цифри ролика для порівняння з попередніми.
class VideoStats {
  const VideoStats({
    required this.name,
    required this.seconds,
    required this.hookSeconds,
    required this.cutsPer10s,
    required this.wordsPerSecond,
    required this.opening,
  });

  factory VideoStats.of(String name, EditPlan plan) {
    final seconds = plan.durationMs / 1000;
    return VideoStats(
      name: name,
      seconds: seconds,
      hookSeconds: hookEndMs(plan) / 1000,
      cutsPer10s: seconds == 0 ? 0 : max(0, plan.segments.length - 1) / seconds * 10,
      wordsPerSecond: seconds == 0 ? 0 : plan.subtitles.length / seconds,
      opening: plan.subtitles.take(12).map((w) => w.text).join(' '),
    );
  }

  final String name;
  final double seconds;
  final double hookSeconds;
  final double cutsPer10s;
  final double wordsPerSecond;
  final String opening;

  String describe() =>
      '«$name»: ${seconds.toStringAsFixed(0)} с, хук ${hookSeconds.toStringAsFixed(1)} с, '
      'склейок на 10 с ${cutsPer10s.toStringAsFixed(1)}, слів на секунду '
      '${wordsPerSecond.toStringAsFixed(1)}, початок: $opening';
}
