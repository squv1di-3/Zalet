import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'player_state.dart';

/// Як показати відеофайл. У тестах підміняється заглушкою (там немає libmpv).
final videoViewBuilderProvider = Provider<Widget Function(String path)>(
  (ref) => (path) => ClipVideoView(key: ValueKey(path), path: path),
);

class ClipVideoView extends ConsumerStatefulWidget {
  const ClipVideoView({super.key, required this.path});

  final String path;

  @override
  ConsumerState<ClipVideoView> createState() => _ClipVideoViewState();
}

class _ClipVideoViewState extends ConsumerState<ClipVideoView> {
  late final Player _player = Player();
  late final VideoController _controller = VideoController(_player);
  StreamSubscription<Duration>? _position;

  @override
  void initState() {
    super.initState();
    // Прохання перемотати могло прийти разом із вибором кліпу, ще до створення
    // програвача: тоді відкриваємо файл одразу з того місця.
    final pending = ref.read(seekRequestProvider);
    final start = pending?.path == widget.path ? Duration(milliseconds: pending!.ms) : null;
    _player.open(Media(widget.path, start: start), play: false);
    _position = _player.stream.position.listen((d) {
      if (mounted) ref.read(playerPositionProvider.notifier).set(widget.path, d.inMilliseconds);
    });
  }

  @override
  void dispose() {
    _position?.cancel();
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(seekRequestProvider, (_, request) {
      if (request != null && request.path == widget.path) {
        _player.seek(Duration(milliseconds: request.ms));
      }
    });
    return Video(
      controller: _controller,
      fit: BoxFit.contain,
      fill: Colors.black,
      controls: MaterialDesktopVideoControls,
    );
  }
}
