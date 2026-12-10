import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../models/edit_plan.dart';
import '../models/project.dart';
import '../models/publication.dart';
import '../models/transcript.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import 'render_graph.dart';

/// Шматки оригіналів у тому порядку, в якому вони йдуть у ролику.
List<({Clip clip, int startMs, int endMs})> videoPieces(Project project, EditPlan? plan) {
  final clips = {for (final c in project.clips) c.id: c};
  if (plan != null) {
    return [
      for (final s in plan.segments)
        if (clips[s.clipId] case final clip?)
          (clip: clip, startMs: s.sourceStartMs, endMs: s.sourceEndMs),
    ];
  }
  // Без плану — усі кліпи по черзі, з вирізаними паузами.
  return [
    for (final clip in project.clips.where((c) => c.durationMs > 0))
      for (final TimeRange r in keepRanges(clip.durationMs, project.cutsFor(clip)))
        (clip: clip, startMs: r.startMs, endMs: r.endMs),
  ];
}

int piecesLength(List<({Clip clip, int startMs, int endMs})> pieces) =>
    pieces.fold(0, (sum, p) => sum + p.endMs - p.startMs);

/// Де в оригіналі кадр, що в ролику на [ms].
({Clip clip, int sourceMs})? frameSource(
  List<({Clip clip, int startMs, int endMs})> pieces,
  int ms,
) {
  var left = ms < 0 ? 0 : ms;
  for (final piece in pieces) {
    final length = piece.endMs - piece.startMs;
    if (left < length) return (clip: piece.clip, sourceMs: piece.startMs + left);
    left -= length;
  }
  if (pieces.isEmpty) return null;
  // Самий кінець: трохи раніше, щоб кадр точно існував.
  final last = pieces.last;
  return (clip: last.clip, sourceMs: last.endMs > 100 ? last.endMs - 100 : 0);
}

/// ffmpeg: один кадр 1080×1920, скадрований так само, як у рендері.
List<String> frameArgs(Clip clip, int sourceMs, String output, {int? width}) => [
  '-hide_banner', '-nostdin', '-y', //
  '-ss', (sourceMs / 1000).toStringAsFixed(3),
  '-i', clip.sourcePath,
  '-filter_complex',
  [
    ...verticalChains(clip.width, clip.height),
    if (width != null) '[base]scale=$width:-2[small]',
  ].join(';'),
  '-map', width == null ? '[base]' : '[small]', '-frames:v', '1',
  output,
];

const _width = 1080.0;
const _height = 1920.0;

/// Текст обкладинки: найбільший шрифт, за якого слова не рвуться
/// й рядків не більше чотирьох.
({TextPainter fill, TextPainter stroke}) _layout(String text, bool accent, {double largest = 160}) {
  const maxWidth = 920.0;
  final upper = text.trim().toUpperCase();
  final words = upper.split(RegExp(r'\s+'));
  TextPainter build(double size, Paint? stroke) => TextPainter(
    text: TextSpan(
      text: upper,
      style: TextStyle(
        fontFamily: kHeadingFont,
        fontWeight: FontWeight.w700,
        fontSize: size,
        height: 1.15,
        color: stroke == null ? (accent ? AppColors.lime : const Color(0xFFFFFFFF)) : null,
        foreground: stroke,
      ),
    ),
    textAlign: TextAlign.center,
    textDirection: TextDirection.ltr,
  )..layout(minWidth: maxWidth, maxWidth: maxWidth);

  bool wordsFit(double size) => words.every((word) {
    final painter = TextPainter(
      text: TextSpan(
        text: word,
        style: TextStyle(fontFamily: kHeadingFont, fontWeight: FontWeight.w700, fontSize: size),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    return painter.width <= maxWidth;
  });

  var size = largest;
  while (size > 48 && !(wordsFit(size) && build(size, null).computeLineMetrics().length <= 4)) {
    size -= 4;
  }
  final outline = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = size * 0.18
    ..strokeJoin = StrokeJoin.round
    ..color = AppColors.background;
  return (fill: build(size, null), stroke: build(size, outline));
}

/// Малює обкладинку в координатах 1080×1920. Те саме йде і в перегляд, і в PNG.
void paintCover(
  Canvas canvas, {
  ui.Image? frame,
  required String text,
  required CoverPosition position,
  bool accent = false,
}) {
  const bounds = Rect.fromLTWH(0, 0, _width, _height);
  canvas.drawRect(bounds, Paint()..color = AppColors.panel);
  if (frame != null) {
    canvas.drawImageRect(
      frame,
      Rect.fromLTWH(0, 0, frame.width.toDouble(), frame.height.toDouble()),
      bounds,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }
  if (text.trim().isEmpty) return;
  final painters = _layout(text, accent);
  final height = painters.fill.height;
  // Сітка профілю обрізає верх і низ, тому текст не туляється до країв.
  final top = switch (position) {
    CoverPosition.top => 340.0,
    CoverPosition.center => (_height - height) / 2,
    CoverPosition.bottom => _height - 460 - height,
  };
  final offset = Offset((_width - painters.fill.width) / 2, top);
  painters.stroke.paint(canvas, offset);
  painters.fill.paint(canvas, offset);
}

Future<List<int>> _png(void Function(Canvas canvas) draw) async {
  final recorder = ui.PictureRecorder();
  draw(Canvas(recorder));
  final picture = recorder.endRecording();
  final image = await picture.toImage(_width.toInt(), _height.toInt());
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  picture.dispose();
  image.dispose();
  return data!.buffer.asUint8List();
}

/// Напис на тизері: прозора картинка 1080×1920, яку ffmpeg кладе поверх відео.
Future<List<int>> teaserOverlayPng(String text) => _png((canvas) {
  final painters = _layout(text, true, largest: 92);
  final offset = Offset((_width - painters.fill.width) / 2, 300);
  painters.stroke.paint(canvas, offset);
  painters.fill.paint(canvas, offset);
});

/// PNG 1080×1920.
Future<List<int>> coverPng({
  ui.Image? frame,
  required String text,
  required CoverPosition position,
  bool accent = false,
}) => _png(
  (canvas) =>
      paintCover(canvas, frame: frame, text: text, position: position, accent: accent),
);
