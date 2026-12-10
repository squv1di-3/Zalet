import 'dart:math';

import 'edit_plan.dart';
import 'script.dart';
import 'transcript.dart';

/// Стан proxy-копії кліпу.
enum ProxyState { pending, working, ready, failed }

/// Стан аналізу звуку: паузи й розпізнавання мови.
enum AnalysisState { pending, working, ready, failed, noAudio }
String newId() {
  final random = Random.secure();
  return List.generate(8, (_) => random.nextInt(16).toRadixString(16)).join();
}

class Clip {
  const Clip({
    required this.id,
    required this.sourcePath,
    required this.name,
    this.durationMs = 0,
    this.width = 0,
    this.height = 0,
    this.fps = 0,
    this.hasAudio = false,
    this.thumbPath,
    this.proxyPath,
    this.proxyState = ProxyState.pending,
    this.error,
    this.analysisState = AnalysisState.pending,
    this.analysisError,
    this.silences = const [],
    this.transcriptPath,
    this.wordCount = 0,
  });

  factory Clip.fromJson(Map<String, Object?> json) {
    final state = ProxyState.values.asNameMap()[json['proxyState']] ?? ProxyState.pending;
    final analysis =
        AnalysisState.values.asNameMap()[json['analysisState']] ?? AnalysisState.pending;
    return Clip(
      id: json['id'] as String,
      sourcePath: json['sourcePath'] as String,
      name: json['name'] as String? ?? '',
      durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
      width: (json['width'] as num?)?.toInt() ?? 0,
      height: (json['height'] as num?)?.toInt() ?? 0,
      fps: (json['fps'] as num?)?.toDouble() ?? 0,
      hasAudio: json['hasAudio'] as bool? ?? false,
      thumbPath: json['thumbPath'] as String?,
      proxyPath: json['proxyPath'] as String?,
      // Перервана робота (вимкнули світло) починається заново.
      proxyState: state == ProxyState.working ? ProxyState.pending : state,
      error: json['error'] as String?,
      analysisState: analysis == AnalysisState.working ? AnalysisState.pending : analysis,
      analysisError: json['analysisError'] as String?,
      silences: [for (final r in (json['silences'] as List? ?? const [])) TimeRange.fromJson(r)],
      transcriptPath: json['transcriptPath'] as String?,
      wordCount: (json['wordCount'] as num?)?.toInt() ?? 0,
    );
  }

  final String id;

  /// Оригінал: з нього робиться фінальний рендер.
  final String sourcePath;
  final String name;
  final int durationMs;
  final int width;
  final int height;
  final double fps;
  final bool hasAudio;

  /// Шляхи відносно папки проєкту.
  final String? thumbPath;
  final String? proxyPath;
  final ProxyState proxyState;
  final String? error;

  final AnalysisState analysisState;
  final String? analysisError;

  /// Тиша, яку знайшов ffmpeg (від 0,25 с).
  final List<TimeRange> silences;

  /// Слова з таймкодами, відносно папки проєкту.
  final String? transcriptPath;
  final int wordCount;

  Duration get duration => Duration(milliseconds: durationMs);
  bool get probed => durationMs > 0;

  Clip copyWith({
    int? durationMs,
    int? width,
    int? height,
    double? fps,
    bool? hasAudio,
    String? thumbPath,
    String? proxyPath,
    ProxyState? proxyState,
    String? error,
    bool clearError = false,
    AnalysisState? analysisState,
    String? analysisError,
    bool clearAnalysisError = false,
    List<TimeRange>? silences,
    String? transcriptPath,
    int? wordCount,
  }) =>
      Clip(
        id: id,
        sourcePath: sourcePath,
        name: name,
        durationMs: durationMs ?? this.durationMs,
        width: width ?? this.width,
        height: height ?? this.height,
        fps: fps ?? this.fps,
        hasAudio: hasAudio ?? this.hasAudio,
        thumbPath: thumbPath ?? this.thumbPath,
        proxyPath: proxyPath ?? this.proxyPath,
        proxyState: proxyState ?? this.proxyState,
        error: clearError ? null : error ?? this.error,
        analysisState: analysisState ?? this.analysisState,
        analysisError: clearAnalysisError ? null : analysisError ?? this.analysisError,
        silences: silences ?? this.silences,
        transcriptPath: transcriptPath ?? this.transcriptPath,
        wordCount: wordCount ?? this.wordCount,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'sourcePath': sourcePath,
        'name': name,
        'durationMs': durationMs,
        'width': width,
        'height': height,
        'fps': fps,
        'hasAudio': hasAudio,
        'thumbPath': thumbPath,
        'proxyPath': proxyPath,
        'proxyState': proxyState.name,
        'error': error,
        'analysisState': analysisState.name,
        'analysisError': analysisError,
        'silences': [for (final r in silences) r.toJson()],
        'transcriptPath': transcriptPath,
        'wordCount': wordCount,
      };
}

class Project {
  const Project({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.updatedAt,
    this.clips = const [],
    this.cutPauses = true,
    this.minPauseMs = defaultMinPauseMs,
    this.tempo = Tempo.medium,
    this.script,
  });

  factory Project.create(String name, {Script? script}) {
    final now = DateTime.now();
    return Project(id: newId(), name: name, createdAt: now, updatedAt: now, script: script);
  }

  factory Project.fromJson(Map<String, Object?> json) => Project(
        id: json['id'] as String,
        name: json['name'] as String? ?? 'Без назви',
        createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now(),
        updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? '') ?? DateTime.now(),
        clips: [
          for (final clip in (json['clips'] as List? ?? const []))
            if (clip is Map<String, Object?>) Clip.fromJson(clip),
        ],
        cutPauses: json['cutPauses'] as bool? ?? true,
        minPauseMs: (json['minPauseMs'] as num?)?.toInt() ?? defaultMinPauseMs,
        tempo: Tempo.parse(json['tempo']),
        script: switch (json['script']) {
          final Map<String, Object?> s => Script.fromJson(s),
          _ => null,
        },
      );

  static const defaultMinPauseMs = 500;

  static const formatVersion = 1;

  final String id;
  final String name;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<Clip> clips;

  /// Вирізати паузи без Claude, лише за тишею.
  final bool cutPauses;

  /// Коротші паузи лишаються: вони звучать природно.
  final int minPauseMs;

  /// Темп монтажу: від нього залежать паузи, рядки субтитрів і поради Claude.
  final Tempo tempo;

  /// Сценарій з екрана «Створити»: Claude розставляє кліпи за його сценами.
  final Script? script;

  /// Скільки тиші лишати з боку мови, щоб не з'їсти початок і кінець слів.
  int get pausePadMs => tempo.padMs;

  Duration get totalDuration =>
      clips.fold(Duration.zero, (sum, clip) => sum + clip.duration);

  /// Що вирізати з кліпу з поточними налаштуваннями.
  List<TimeRange> cutsFor(Clip clip) => cutPauses
      ? pausesToCut(clip.silences, clip.durationMs, minPauseMs: minPauseMs, padMs: pausePadMs)
      : const [];

  /// Тривалість після вирізання пауз.
  Duration get editedDuration => Duration(
        milliseconds:
            clips.fold(0, (sum, clip) => sum + clip.durationMs - totalMs(cutsFor(clip))),
      );

  Project copyWith({
    String? name,
    DateTime? updatedAt,
    List<Clip>? clips,
    bool? cutPauses,
    int? minPauseMs,
    Tempo? tempo,
    Script? script,
  }) =>
      Project(
        id: id,
        name: name ?? this.name,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        clips: clips ?? this.clips,
        cutPauses: cutPauses ?? this.cutPauses,
        minPauseMs: minPauseMs ?? this.minPauseMs,
        tempo: tempo ?? this.tempo,
        script: script ?? this.script,
      );

  Project updateClip(String clipId, Clip Function(Clip) change) => copyWith(
        clips: [for (final clip in clips) clip.id == clipId ? change(clip) : clip],
      );

  Map<String, Object?> toJson() => {
        'version': formatVersion,
        'id': id,
        'name': name,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'clips': [for (final clip in clips) clip.toJson()],
        'cutPauses': cutPauses,
        'minPauseMs': minPauseMs,
        'tempo': tempo.name,
        'script': ?script?.toJson(),
      };
}

/// Коротка інформація для списку проєктів.
class ProjectSummary {
  const ProjectSummary({
    required this.dir,
    required this.name,
    required this.updatedAt,
    required this.clipCount,
  });

  final String dir;
  final String name;
  final DateTime updatedAt;
  final int clipCount;
}

String formatDuration(Duration d) {
  final minutes = d.inMinutes;
  final seconds = d.inSeconds % 60;
  return '$minutes:${seconds.toString().padLeft(2, '0')}';
}
