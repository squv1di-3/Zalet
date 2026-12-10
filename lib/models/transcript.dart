import 'dart:convert';
import 'dart:math';

/// Відрізок часу в мілісекундах від початку кліпу.
class TimeRange {
  const TimeRange(this.startMs, this.endMs);

  factory TimeRange.fromJson(Object? json) {
    final list = json is List ? json : const [];
    return TimeRange(
      list.isNotEmpty ? (list[0] as num).toInt() : 0,
      list.length > 1 ? (list[1] as num).toInt() : 0,
    );
  }

  final int startMs;
  final int endMs;

  int get durationMs => endMs - startMs;

  bool contains(int ms) => ms >= startMs && ms < endMs;

  List<int> toJson() => [startMs, endMs];

  @override
  bool operator ==(Object other) =>
      other is TimeRange && other.startMs == startMs && other.endMs == endMs;

  @override
  int get hashCode => Object.hash(startMs, endMs);

  @override
  String toString() => '[$startMs–$endMs]';
}

/// Слово з часом, коли воно звучить.
class Word {
  const Word(this.text, this.startMs, this.endMs, [this.probability = 1]);

  factory Word.fromJson(Map<String, Object?> json) => Word(
        json['t'] as String? ?? '',
        (json['s'] as num?)?.toInt() ?? 0,
        (json['e'] as num?)?.toInt() ?? 0,
        (json['p'] as num?)?.toDouble() ?? 1,
      );

  final String text;
  final int startMs;
  final int endMs;

  /// Наскільки whisper упевнений у слові, 0..1. Низька — варто перевірити.
  final double probability;

  bool get doubtful => probability < 0.4;

  Map<String, Object?> toJson() => {
        't': text,
        's': startMs,
        'e': endMs,
        'p': double.parse(probability.toStringAsFixed(3)),
      };

  @override
  String toString() => '$text@$startMs-$endMs';
}

/// Розпізнаний текст кліпу.
class Transcript {
  const Transcript({required this.language, required this.words});

  factory Transcript.fromJson(Map<String, Object?> json) => Transcript(
        language: json['language'] as String? ?? '',
        words: [
          for (final word in (json['words'] as List? ?? const []))
            if (word is Map<String, Object?>) Word.fromJson(word),
        ],
      );

  static const formatVersion = 1;

  final String language;
  final List<Word> words;

  String get text => words.map((w) => w.text).join(' ');

  Map<String, Object?> toJson() => {
        'version': formatVersion,
        'language': language,
        'words': [for (final word in words) word.toJson()],
      };

  /// Збирає слова з JSON, який пише `whisper-cli -ojf`.
  ///
  /// Whisper ділить текст на токени; кирилична літера може розірватися між
  /// двома токенами, тому байти склеюються до слова й тільки потім декодуються.
  /// Нове слово починається з токена, що починається пробілом.
  ///
  /// Час: якщо whisper запущений з `-dtw`, початок слова береться з `t_dtw`
  /// (точніше), інакше з `offsets`. Кінець — початок наступного слова або паузи.
  /// Паузи [silences] уточнюють час і відсіюють фрази, які whisper «вигадує»
  /// на тиші (на кшталт «Дякую за перегляд!»).
  static Transcript fromWhisper(List<int> bytes, {List<TimeRange> silences = const []}) {
    final Object? decoded;
    try {
      // latin1 зберігає кожен байт як є: розірвані літери не псуються.
      decoded = jsonDecode(latin1.decode(bytes));
    } on FormatException {
      throw const FormatException('whisper записав незрозумілий файл');
    }
    if (decoded is! Map) throw const FormatException('whisper записав незрозумілий файл');
    final result = decoded['result'];
    final language = result is Map ? '${result['language'] ?? ''}' : '';

    final raw = <_RawWord>[];
    _WordBuilder? current;
    void flush() {
      final word = current?.build();
      current = null;
      if (word != null) raw.add(word);
    }

    for (final segment in (decoded['transcription'] as List? ?? const []).whereType<Map>()) {
      flush(); // слово не переходить через межу сегмента
      for (final token in (segment['tokens'] as List? ?? const []).whereType<Map>()) {
        final text = '${token['text'] ?? ''}';
        if (text.isEmpty || text.startsWith('[_')) continue; // службові токени
        final tokenBytes = _bytesOf(text);
        final offsets = token['offsets'] is Map ? token['offsets'] as Map : const {};
        final from = (offsets['from'] as num?)?.toInt() ?? 0;
        final dtw = (token['t_dtw'] as num?)?.toInt() ?? -1;
        final p = (token['p'] as num?)?.toDouble() ?? 1;
        if (tokenBytes.first == 0x20 || current == null) {
          flush();
          current = _WordBuilder();
        }
        current!.add(
          tokenBytes,
          start: dtw >= 0 ? dtw * 10 : from, // t_dtw у сотих частках секунди
          p: p,
          punctuation: _isAsciiPunctuation(tokenBytes),
        );
      }
    }
    flush();
    return Transcript(language: language, words: _timeWords(raw, silences));
  }

  /// Найдовше слово, якщо далі немає ні слова, ні паузи.
  static const _maxWordMs = 1500;

  static List<Word> _timeWords(List<_RawWord> raw, List<TimeRange> silences) {
    // 1. Початки: монотонні; слово, що почалося трохи після паузи, насправді
    //    почалося з її кінцем (whisper трохи запізнюється).
    final kept = <_RawWord>[];
    for (final word in raw) {
      var start = word.startMs;
      final silence = silences.where((s) => s.contains(start)).firstOrNull;
      if (silence != null) {
        final deep = silence.durationMs >= 700 &&
            start > silence.startMs + 250 &&
            start < silence.endMs - 400;
        if (deep) continue; // посеред довгої тиші мови немає: вигадка
        if (start >= silence.endMs - 400) start = silence.endMs;
      } else {
        // Мова почалась із кінцем паузи, а whisper позначив слово трохи пізніше.
        final before = silences.where((s) => s.endMs <= start && start - s.endMs <= 300);
        if (before.isNotEmpty) start = before.last.endMs;
      }
      if (kept.isNotEmpty && start < kept.last.startMs) start = kept.last.startMs;
      kept.add(word.at(start));
    }
    // 2. Кінці: до наступного слова або до паузи, що почалась після слова.
    return [
      for (var i = 0; i < kept.length; i++)
        () {
          final start = kept[i].startMs;
          var end = start + _maxWordMs;
          if (i + 1 < kept.length) end = min(end, kept[i + 1].startMs);
          for (final s in silences) {
            if (s.startMs > start) {
              end = min(end, s.startMs);
              break;
            }
          }
          return Word(kept[i].text, start, max(end, start + 80), kept[i].probability);
        }(),
    ];
  }
  static List<int> _bytesOf(String text) {
    final out = <int>[];
    for (final rune in text.runes) {
      if (rune < 0x100) {
        out.add(rune);
      } else {
        out.addAll(utf8.encode(String.fromCharCode(rune)));
      }
    }
    return out;
  }

  static bool _isAsciiPunctuation(List<int> bytes) => bytes.every((b) =>
      b < 0x80 &&
      !(b >= 0x30 && b <= 0x39) &&
      !(b >= 0x41 && b <= 0x5A) &&
      !(b >= 0x61 && b <= 0x7A));
}

class _RawWord {
  const _RawWord(this.text, this.startMs, this.probability);

  final String text;
  final int startMs;
  final double probability;

  _RawWord at(int ms) => _RawWord(text, ms, probability);
}

class _WordBuilder {
  int? startMs;
  final bytes = <int>[];
  final probabilities = <double>[];

  void add(List<int> tokenBytes, {required int start, required double p, required bool punctuation}) {
    bytes.addAll(tokenBytes);
    if (punctuation) return; // кома чи крапка не впливають на час і впевненість
    startMs ??= start;
    probabilities.add(p);
  }

  _RawWord? build() {
    final text = utf8.decode(bytes, allowMalformed: true).trim();
    if (text.isEmpty || probabilities.isEmpty) return null;
    // [Музика], (сміх), ♪ — не мова.
    if (RegExp(r'^[\[\(♪*]').hasMatch(text)) return null;
    final p = probabilities.reduce((a, b) => a + b) / probabilities.length;
    return _RawWord(text, startMs!, p);
  }
}
// ---------- тиша ----------

/// Розбирає вивід ffmpeg `silencedetect` (пише в stderr).
List<TimeRange> parseSilences(String log, int durationMs) {
  final ranges = <TimeRange>[];
  int? start;
  final pattern = RegExp(r'silence_(start|end):\s*(-?[\d.]+)');
  for (final match in pattern.allMatches(log)) {
    final ms = ((double.tryParse(match.group(2)!) ?? 0) * 1000).round().clamp(0, durationMs);
    if (match.group(1) == 'start') {
      start = ms;
    } else if (start != null) {
      if (ms > start) ranges.add(TimeRange(start, ms));
      start = null;
    }
  }
  // Тиша до самого кінця файлу: ffmpeg не пише silence_end.
  if (start != null && durationMs > start) ranges.add(TimeRange(start, durationMs));
  return ranges;
}

/// Що вирізати: паузи не коротші за [minPauseMs], звужені на [padMs] з боку мови,
/// щоб не з'їдати початок і кінець слів. Тиша на краях кліпу ріжеться повністю.
List<TimeRange> pausesToCut(
  List<TimeRange> silences,
  int durationMs, {
  required int minPauseMs,
  int padMs = 100,
}) {
  final cuts = <TimeRange>[];
  for (final s in silences) {
    if (s.durationMs < minPauseMs) continue;
    final start = s.startMs <= 0 ? 0 : s.startMs + padMs;
    final end = s.endMs >= durationMs ? durationMs : s.endMs - padMs;
    if (end - start >= 100) cuts.add(TimeRange(start, end));
  }
  return cuts;
}

/// Те, що лишається після вирізання [cuts].
List<TimeRange> keepRanges(int durationMs, List<TimeRange> cuts) {
  final keep = <TimeRange>[];
  var position = 0;
  for (final cut in cuts) {
    if (cut.startMs > position) keep.add(TimeRange(position, cut.startMs));
    position = max(position, cut.endMs);
  }
  if (durationMs > position) keep.add(TimeRange(position, durationMs));
  return keep;
}

int totalMs(Iterable<TimeRange> ranges) => ranges.fold(0, (sum, r) => sum + r.durationMs);
