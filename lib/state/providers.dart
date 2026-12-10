import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/app_section.dart';
import '../models/app_settings.dart';
import '../models/zone.dart';
import '../services/process_runner.dart';
import '../services/settings_store.dart';
import '../services/tool_check.dart';

final processRunnerProvider = Provider<ProcessRunner>((ref) => const ProcessRunner());

final settingsStoreProvider = Provider<SettingsStore>((ref) => SettingsStore.standard());

final toolCheckerProvider =
    Provider<ToolChecker>((ref) => ToolChecker(ref.watch(processRunnerProvider)));

// ---------- навігація ----------

class SectionNotifier extends Notifier<AppSection> {
  @override
  AppSection build() => AppSection.montage;

  void select(AppSection section) => state = section;
}

final sectionProvider = NotifierProvider<SectionNotifier, AppSection>(SectionNotifier.new);

// ---------- налаштування ----------

class SettingsNotifier extends AsyncNotifier<AppSettings> {
  @override
  Future<AppSettings> build() async {
    final store = ref.watch(settingsStoreProvider);
    final checker = ref.watch(toolCheckerProvider);
    var settings = await store.load() ?? const AppSettings();
    var changed = false;

    // Порожні шляхи пробуємо знайти самі (PATH і типові папки).
    for (final tool in Tool.values) {
      if (settings.path(tool).isNotEmpty) continue;
      final found = await checker.detect(tool, settings);
      if (found != null) {
        settings = settings.withTool(tool, found);
        changed = true;
      }
    }
    if (settings.projectsDir.isEmpty) {
      settings = settings.withProjectsDir(defaultProjectsDir());
      changed = true;
    }
    if (changed) {
      try {
        await store.save(settings);
      } on Exception {
        // Не зберіглося: працюємо з тим, що знайшли, спробуємо при наступній зміні.
      }
    }
    return settings;
  }

  Future<void> _apply(AppSettings Function(AppSettings) change) async {
    final next = change(state.value ?? await future);
    state = AsyncData(next);
    await ref.read(settingsStoreProvider).save(next);
  }

  Future<void> setTool(Tool tool, String path) => _apply((s) => s.withTool(tool, path));

  Future<void> setProjectsDir(String dir) => _apply((s) => s.withProjectsDir(dir));

  Future<void> setLastProject(String dir) => _apply((s) => s.withLastProject(dir));

  Future<void> setMicrophone(String name) => _apply((s) => s.withMicrophone(name));

  Future<void> setHashtags(List<String> tags) => _apply((s) => s.withHashtags(tags));

  Future<void> setLogo({String? path, LogoCorner? corner, double? opacity}) =>
      _apply((s) => s.withLogo(path: path, corner: corner, opacity: opacity));

  Future<void> setPython(String path) => _apply((s) => s.withPython(path));

  Future<void> setZones(List<Zone> zones) => _apply((s) => s.withZones(zones));

  /// Повертає знайдений шлях або null.
  Future<String?> detect(Tool tool) async {
    final current = state.value ?? await future;
    final found = await ref.read(toolCheckerProvider).detect(tool, current);
    if (found != null) await setTool(tool, found);
    return found;
  }
}

final settingsProvider =
    AsyncNotifierProvider<SettingsNotifier, AppSettings>(SettingsNotifier.new);

/// Перевірка всіх інструментів; повторюється при кожній зміні налаштувань.
final toolStatusProvider = FutureProvider<Map<Tool, ToolStatus>>((ref) async {
  // Лише шляхи до інструментів: зміна останнього проєкту не запускає перевірку.
  final tools = await ref.watch(settingsProvider.selectAsync((s) => s.tools));
  return ref.watch(toolCheckerProvider).checkAll(AppSettings(tools: tools));
});

/// Інструменти, які зараз не працюють (порожньо, поки перевірка триває).
final missingToolsProvider = Provider<List<Tool>>((ref) {
  final statuses = ref.watch(toolStatusProvider).value;
  if (statuses == null) return const [];
  return [for (final tool in Tool.values) if (statuses[tool]?.ok != true) tool];
});
