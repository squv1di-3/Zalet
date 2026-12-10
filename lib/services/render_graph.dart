import 'dart:math';

import '../models/edit_plan.dart';

/// Ефекти, які вміє рендер (id з каталогу).
const kRenderableEffects = {'zoom_in', 'zoom_out', 'punch_in', 'shake', 'flash'};

const _sampleRate = 48000;

/// Аудіо-семплів на кадр: 48000 / 30 = 1600, тож звук і відео кожної частини
/// мають однакову довжину до семпла.
const samplesPerFrame = _sampleRate ~/ EditPlan.fps;

int frameAt(int ms) => (ms * EditPlan.fps / 1000).round();
int msAtFrame(int frame) => (frame * 1000 / EditPlan.fps).round();

/// Одна частина рендеру: один шматок плану.
class RenderPart {
  const RenderPart({
    required this.index,
    required this.clipId,
    required this.sourcePath,
    required this.sourceStartMs,
    required this.startFrame,
    required this.frames,
    required this.hasAudio,
    required this.sourceWidth,
    required this.sourceHeight,
    this.effects = const [],
  });

  final int index;
  final String clipId;
  final String sourcePath;
  final int sourceStartMs;

  /// Перший кадр частини на фінальному відео й кількість кадрів.
  final int startFrame;
  final int frames;
  final bool hasAudio;
  final int sourceWidth;
  final int sourceHeight;

  /// Ефекти з часом відносно початку частини.
  final List<PlacedCue> effects;

  int get outStartMs => msAtFrame(startFrame);
  int get outEndMs => msAtFrame(startFrame + frames);
  double get seconds => frames / EditPlan.fps;

  String get name => 'part_${index.toString().padLeft(3, '0')}';
}

/// Ділить план на частини. Межі рахуються в кадрах від початку відео,
/// тому похибки округлення не накопичуються.
List<RenderPart> splitPlan(
  EditPlan plan,
  Map<String, ({String path, int width, int height, bool hasAudio})> clips,
) {
  final parts = <RenderPart>[];
  for (final seg in plan.segments) {
    final clip = clips[seg.clipId];
    if (clip == null) continue;
    final start = frameAt(seg.outStartMs);
    final frames = frameAt(seg.outEndMs) - start;
    if (frames <= 0) continue;
    final from = msAtFrame(start);
    final to = msAtFrame(start + frames);
    parts.add(
      RenderPart(
        index: parts.length,
        clipId: seg.clipId,
        sourcePath: clip.path,
        sourceStartMs: seg.sourceStartMs,
        startFrame: start,
        frames: frames,
        hasAudio: clip.hasAudio,
        sourceWidth: clip.width,
        sourceHeight: clip.height,
        effects: [
          for (final e in plan.effects)
            if (kRenderableEffects.contains(e.id) && e.atMs < to && e.endMs > from)
              PlacedCue(e.id, e.atMs - from, e.durationMs),
        ],
      ),
    );
  }
  return parts;
}

String _n(double v) => v.toStringAsFixed(3);

/// Вирази ffmpeg для ефектів: масштаб, зсув кадру, яскравість. Час t — секунди частини.
({String zoom, String x, String y, String bright}) effectExpressions(List<PlacedCue> effects) {
  final zoom = <String>[];
  final x = <String>[];
  final y = <String>[];
  final bright = <String>[];
  for (final e in effects) {
    final a = _n(e.atMs / 1000);
    final d = _n(max(40, e.durationMs) / 1000);
    final b = _n((e.atMs + max(40, e.durationMs)) / 1000);
    final during = 'between(t,$a,$b)';
    switch (e.id) {
      case 'zoom_in': // плавно наближається й лишається наближеним до кінця шматка
        zoom.add('0.12*clip((t-$a)/$d,0,1)');
      case 'zoom_out': // різко наближений кадр плавно віддаляється
        zoom.add('0.12*$during*(1-(t-$a)/$d)');
      case 'punch_in': // миттєвий зум на акценті
        zoom.add('0.15*$during');
      case 'shake': // трохи наближаємо, щоб краї не виїжджали за кадр
        zoom.add('0.06*$during');
        x.add('$during*18*sin(t*71)');
        y.add('$during*14*cos(t*53)');
      case 'flash': // спалах, що згасає
        bright.add('0.45*$during*(1-(t-$a)/$d)');
    }
  }
  String sum(List<String> parts) => parts.isEmpty ? '0' : parts.join('+');
  return (zoom: sum(zoom), x: sum(x), y: sum(y), bright: sum(bright));
}

/// Чи вертикальне відео вже майже 9:16 — тоді просто обрізаємо краї.
bool isNearVertical(int width, int height) {
  if (width <= 0 || height <= 0) return true;
  final ratio = width / height;
  return ratio >= 0.5 && ratio <= 0.63;
}

/// Фільтри, що приводять кадр джерела до 9:16; результат — `[base]`.
List<String> verticalChains(int width, int height) {
  const w = EditPlan.width;
  const h = EditPlan.height;
  if (isNearVertical(width, height)) {
    return ['[0:v]scale=$w:$h:force_original_aspect_ratio=increase,crop=$w:$h,setsar=1[base]'];
  }
  // Горизонтальне відео: цілим кадром поверх розмитої копії себе.
  return [
    '[0:v]split=2[bg][fg]',
    '[bg]scale=$w:$h:force_original_aspect_ratio=increase,crop=$w:$h,'
        'boxblur=24:2,eq=brightness=-0.08[bgb]',
    '[fg]scale=$w:$h:force_original_aspect_ratio=decrease[fgs]',
    '[bgb][fgs]overlay=(W-w)/2:(H-h)/2,setsar=1[base]',
  ];
}

/// Граф фільтрів однієї частини. Шляхи до субтитрів і шрифтів — відносні
/// (ffmpeg запускається в папці рендеру), тому екранувати диск не треба.
String partGraph(RenderPart part, {String? assFile, String fontsDir = 'fonts'}) {
  const w = EditPlan.width;
  const h = EditPlan.height;
  final chains = <String>[];

  // 1. Кадр 9:16.
  chains.addAll(verticalChains(part.sourceWidth, part.sourceHeight));

  // 2. Рівно потрібна кількість кадрів (tpad — на випадок, якщо оригінал коротший).
  final video = <String>[
    'fps=${EditPlan.fps}',
    'tpad=stop_mode=clone:stop_duration=1',
    'trim=end_frame=${part.frames}',
    'setpts=PTS-STARTPTS',
  ];

  // 3. Ефекти.
  final fx = effectExpressions(part.effects);
  if (fx.zoom != '0' || fx.x != '0' || fx.y != '0') {
    final z = '(1+${fx.zoom})';
    video
      ..add("scale=w='2*trunc($w*$z/2)':h='2*trunc($h*$z/2)':eval=frame")
      ..add("crop=$w:$h:x='(iw-$w)/2+(${fx.x})':y='(ih-$h)/2+(${fx.y})'");
  }
  if (fx.bright != '0') video.add("eq=brightness='${fx.bright}':eval=frame");

  // 4. Субтитри й формат кадру.
  if (assFile != null) video.add("subtitles='$assFile':fontsdir='$fontsDir'");
  video.add('format=yuv420p');
  chains.add('[base]${video.join(',')}[v]');

  // 5. Звук рівно на довжину частини.
  final samples = part.frames * samplesPerFrame;
  chains.add(
    part.hasAudio
        ? '[0:a]aresample=$_sampleRate,aformat=sample_fmts=s16:channel_layouts=stereo,'
              'apad,atrim=end_sample=$samples,asetpts=PTS-STARTPTS[a]'
        : 'anullsrc=r=$_sampleRate:cl=stereo,atrim=end_sample=$samples[a]',
  );

  return '${chains.join(';\n')}\n';
}

/// Аргументи ffmpeg для частини. Пише в `.part`, щоб недороблений файл
/// після вимкнення світла не вважався готовим.
List<String> partArgs(RenderPart part, {required String graphFile, required String output}) => [
  '-hide_banner', '-nostdin', '-y', '-nostats', //
  '-ss', _n(part.sourceStartMs / 1000),
  '-t', _n(part.seconds + 1),
  '-i', part.sourcePath,
  '-/filter_complex', graphFile,
  '-map', '[v]', '-map', '[a]',
  '-c:v', 'libx264', '-preset', 'fast', '-crf', '18',
  '-profile:v', 'high', '-pix_fmt', 'yuv420p', '-r', '${EditPlan.fps}', '-g', '60',
  '-c:a', 'pcm_s16le',
  '-progress', 'pipe:1',
  '-f', 'matroska', output,
];

/// Звук, який накладається на готове відео: файл і момент (для звуків).
class MixSound {
  const MixSound(this.file, [this.atMs = 0]);

  final String file;
  final int atMs;
}

/// Гучність музики й звуків відносно голосу.
const _musicVolume = 0.25;
const _sfxVolume = 0.6;

/// Граф зведення: голос + музика (стишується, поки звучить голос) + звуки.
/// Входи ffmpeg: 0 — склеєне відео, далі музика (якщо є), далі звуки по черзі.
String mixGraph({required int durationMs, MixSound? music, List<MixSound> sfx = const []}) {
  const format = 'aresample=$_sampleRate,aformat=sample_fmts=fltp:channel_layouts=stereo';
  final seconds = _n(durationMs / 1000);
  final chains = <String>[];
  final mix = <String>['[voice]'];
  var input = 1;
  if (music != null) {
    final fade = min(1000, durationMs);
    chains
      ..add('[0:a]$format,asplit=2[voice][key]')
      ..add('[${input++}:a]$format,volume=$_musicVolume,atrim=duration=$seconds,'
          'afade=t=out:st=${_n((durationMs - fade) / 1000)}:d=${_n(fade / 1000)}[bg]')
      ..add('[bg][key]sidechaincompress=threshold=0.02:ratio=8:attack=20:release=400[ducked]');
    mix.add('[ducked]');
  } else {
    chains.add('[0:a]$format[voice]');
  }
  for (final (i, sound) in sfx.indexed) {
    chains.add('[${input++}:a]$format,volume=$_sfxVolume,adelay=${sound.atMs}:all=1[s$i]');
    mix.add('[s$i]');
  }
  chains.add('${mix.join()}amix=inputs=${mix.length}:duration=first:normalize=0,'
      'alimiter=limit=0.95:level=disabled[a]');
  return '${chains.join(';\n')}\n';
}

/// Склеює готові частини без перекодування відео; звук стискається в AAC.
/// З [graphFile] накладає музику й звуки (див. [mixGraph]).
List<String> concatArgs({
  required String listFile,
  required String output,
  String? graphFile,
  MixSound? music,
  List<MixSound> sfx = const [],
}) => [
  '-hide_banner', '-nostdin', '-y', '-nostats', //
  '-f', 'concat', '-safe', '0', '-i', listFile,
  if (music != null) ...['-stream_loop', '-1', '-i', music.file],
  for (final sound in sfx) ...['-i', sound.file],
  if (graphFile != null) ...['-/filter_complex', graphFile],
  '-map', '0:v', '-map', graphFile == null ? '0:a' : '[a]',
  '-c:v', 'copy',
  '-c:a', 'aac', '-b:a', '192k',
  '-movflags', '+faststart',
  '-progress', 'pipe:1',
  '-f', 'mp4', output,
];
