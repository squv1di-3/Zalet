import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/montage/montage_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/stubs/stub_screen.dart';
import '../models/app_section.dart';
import '../state/providers.dart';
import 'side_menu.dart';

class AppShell extends ConsumerWidget {
  const AppShell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final section = ref.watch(sectionProvider);
    return Scaffold(
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SideMenu(),
          Expanded(
            child: switch (section) {
              AppSection.montage => const MontageScreen(),
              AppSection.settings => const SettingsScreen(),
              _ => StubScreen(section: section),
            },
          ),
        ],
      ),
    );
  }
}
