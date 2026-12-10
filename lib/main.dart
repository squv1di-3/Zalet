import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/window_manager.dart';

import 'app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  // Потрібно для повного екрана телесуфлера.
  if (Platform.isWindows) await windowManager.ensureInitialized();
  runApp(const ProviderScope(child: ZaletApp()));
}
