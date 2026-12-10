import '../models/app_settings.dart';
import '../models/transcript.dart';

String _n(num v) => v.toStringAsFixed(3);

/// Проміжки для «біпа»: з запасом, бо час слів приблизний; близькі злиті.
List<TimeRange> beepRanges(Iterable<TimeRange> words, {int padMs = 80}) {
  final sorted = [
    for (final w in words) TimeRange(w.startMs > padMs ? w.startMs - padMs : 0, w.endMs + padMs),
  ]..sort((a, b) => a.startMs.compareTo(b.startMs));
  final merged = <TimeRange>[];
  for (final r in sorted) {
    if (merged.isNotEmpty && r.startMs <= merged.last.endMs) {
      final last = merged.removeLast();
      merged.add(TimeRange(last.startMs, r.endMs > last.endMs ? r.endMs : last.endMs));
    } else {
      merged.add(r);
    }
  }
  return merged;
}

/// Ширина логотипа на кадрі 1080×1920.
const kLogoWidth = 216;

/// Позиція логотипа. Відступи тримають його поза кнопками TikTok і Reels.
String logoPosition(LogoCorner corner) {
  final x = corner.left ? '48' : 'W-w-48';
  final y = corner.top ? '200' : 'H-h-480';
  return '$x:$y';
}

const _encode = [
  '-c:v', 'libx264', '-preset', 'fast', '-crf', '18', //
  '-profile:v', 'high', '-pix_fmt', 'yuv420p',
];

/// Накладає на готове відео логотип і «біп». Відео перекодовується лише з логотипом.
List<String> postArgs({
  required String input,
  required String output,
  String? logo,
  LogoCorner corner = LogoCorner.topLeft,
  double opacity = 0.8,
  List<TimeRange> beeps = const [],
  required int durationMs,
}) {
  final chains = <String>[];
  if (logo != null) {
    chains
      ..add('[1:v]scale=$kLogoWidth:-1,format=rgba,colorchannelmixer=aa=${_n(opacity)}[logo]')
      ..add('[0:v][logo]overlay=${logoPosition(corner)}[v]');
  }
  if (beeps.isNotEmpty) {
    final during = beeps
        .map((r) => 'between(t,${_n(r.startMs / 1000)},${_n(r.endMs / 1000)})')
        .join('+');
    const format = 'aformat=sample_fmts=fltp:sample_rates=48000:channel_layouts=stereo';
    chains
      ..add("[0:a]$format,volume=0:enable='$during'[voice]")
      ..add(
        'sine=frequency=1000:sample_rate=48000:duration=${_n(durationMs / 1000)},'
        "volume=2,$format,volume=0:enable='not($during)'[beep]",
      )
      ..add('[voice][beep]amix=inputs=2:duration=first:normalize=0[a]');
  }
  return [
    '-hide_banner', '-nostdin', '-y', '-nostats', //
    '-i', input,
    if (logo != null) ...['-i', logo],
    if (chains.isNotEmpty) ...['-filter_complex', chains.join(';')],
    '-map', logo == null ? '0:v' : '[v]',
    '-map', beeps.isEmpty ? '0:a?' : '[a]',
    if (logo == null) ...['-c:v', 'copy'] else ..._encode,
    if (beeps.isEmpty) ...['-c:a', 'copy'] else ...['-c:a', 'aac', '-b:a', '192k'],
    '-movflags', '+faststart',
    '-f', 'mp4', output,
  ];
}

/// Довжина тизера.
const kTeaserMs = 3000;

/// Вирізає три секунди й кладе поверх прозору картинку з текстом.
List<String> teaserArgs({
  required String input,
  required String overlay,
  required String output,
  required int startMs,
}) => [
  '-hide_banner', '-nostdin', '-y', '-nostats', //
  '-ss', _n(startMs / 1000),
  '-t', _n(kTeaserMs / 1000),
  '-i', input,
  '-i', overlay,
  '-filter_complex', '[0:v][1:v]overlay=0:0[v]',
  '-map', '[v]', '-map', '0:a?',
  ..._encode,
  '-c:a', 'aac', '-b:a', '192k',
  '-movflags', '+faststart',
  '-f', 'mp4', output,
];
