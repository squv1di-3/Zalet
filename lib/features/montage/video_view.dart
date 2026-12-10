import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

/// Як показати відеофайл. У тестах підміняється заглушкою (там немає libmpv).
final videoViewBuilderProvider = Provider<Widget Function(String path)>(
  (ref) => (path) => ClipVideoView(key: ValueKey(path), path: path),
);

class ClipVideoView extends StatefulWidget {
  const ClipVideoView({super.key, required this.path});

  final String path;

  @override
  State<ClipVideoView> createState() => _ClipVideoViewState();
}

class _ClipVideoViewState extends State<ClipVideoView> {
  late final Player _player = Player();
  late final VideoController _controller = VideoController(_player);

  @override
  void initState() {
    super.initState();
    _player.open(Media(widget.path), play: false);
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Video(
        controller: _controller,
        fit: BoxFit.contain,
        fill: Colors.black,
        controls: MaterialDesktopVideoControls,
      );
}
