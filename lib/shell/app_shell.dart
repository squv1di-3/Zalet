import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/create/create_screen.dart';
import '../features/montage/montage_screen.dart';
import '../features/publish/publish_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/stubs/stub_screen.dart';
import '../models/app_section.dart';
import '../state/blur_controller.dart';
import '../state/create_controller.dart';
import '../state/export_controller.dart';
import '../state/long_cut_controller.dart';
import '../state/project_controller.dart';
import '../state/providers.dart';
import '../state/publish_controller.dart';
import '../state/review_controller.dart';
import '../state/voice_controller.dart';
import 'reminder_watcher.dart';
import 'side_menu.dart';

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Відкриваємо останній проєкт: так робота продовжується і після вимкнення світла.
    ref.read(projectControllerProvider.notifier).restoreLast().catchError((Object _) {});
    _lifecycle = AppLifecycleListener(onExitRequested: _beforeExit);
  }

  /// Перед закриттям вікна зберігаємо проєкт і знімаємо позначку «відкритий».
  Future<AppExitResponse> _beforeExit() async {
    try {
      // Мікрофон вимикаємо, тексти публікації й банк ідей дописуємо.
      if (ref.read(projectControllerProvider) != null) {
        await ref.read(publicationProvider.notifier).flush();
      }
      ref.read(voiceControllerProvider.notifier).cancel();
      // Щоб ffmpeg, Python і Claude не лишилися працювати без програми.
      ref.read(exportProvider.notifier).cancel();
      ref.read(blurProvider.notifier).cancel();
      ref.read(reviewProvider.notifier).cancel();
      ref.read(longCutControllerProvider.notifier).cancel();
      await ref.read(ideaControllerProvider.notifier).flush();
    } on Object {
      // Не заважаємо закрити програму.
    }
    try {
      await ref.read(projectControllerProvider.notifier).close();
    } on Object {
      // Не заважаємо закрити програму; автозбереження вже було.
    }
    return AppExitResponse.exit;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final section = ref.watch(sectionProvider);
    return ReminderWatcher(
      child: Scaffold(
        body: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SideMenu(),
            Expanded(
              child: switch (section) {
                AppSection.create => const CreateScreen(),
                AppSection.montage => const MontageScreen(),
                AppSection.publish => const PublishScreen(),
                AppSection.settings => const SettingsScreen(),
                _ => StubScreen(section: section),
              },
            ),
          ],
        ),
      ),
    );
  }
}
