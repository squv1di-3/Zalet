import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/project.dart';
import '../../state/project_controller.dart';

/// Прохання перемотати програвач (наприклад, клік по слову).
class SeekRequest {
  const SeekRequest(this.path, this.ms);

  final String path;
  final int ms;
}

class SeekNotifier extends Notifier<SeekRequest?> {
  @override
  SeekRequest? build() => null;

  void seek(String path, int ms) => state = SeekRequest(path, ms);
}

final seekRequestProvider = NotifierProvider<SeekNotifier, SeekRequest?>(SeekNotifier.new);

/// Де зараз програвач: який файл і яка мілісекунда.
class PlayerPosition {
  const PlayerPosition(this.path, this.ms);

  final String path;
  final int ms;
}

class PlayerPositionNotifier extends Notifier<PlayerPosition?> {
  @override
  PlayerPosition? build() => null;

  void set(String path, int ms) {
    final current = state;
    if (current != null && current.path == path && (current.ms - ms).abs() < 40) return;
    state = PlayerPosition(path, ms);
  }
}

final playerPositionProvider =
    NotifierProvider<PlayerPositionNotifier, PlayerPosition?>(PlayerPositionNotifier.new);

/// Що показує програвач для кліпу: proxy, а поки її немає — оригінал.
/// Час у proxy й оригіналі однаковий, тому таймкоди слів підходять до обох.
String? previewPathFor(ProjectSession session, Clip? clip) {
  if (clip == null) return null;
  if (clip.proxyState == ProxyState.ready && clip.proxyPath != null) {
    return session.absolute(clip.proxyPath!);
  }
  return File(clip.sourcePath).existsSync() ? clip.sourcePath : null;
}
