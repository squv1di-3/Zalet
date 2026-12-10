import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

import '../models/reminder.dart';
import '../services/json_file.dart';
import 'providers.dart';

/// Нагадування всіх проєктів: лежать поруч із налаштуваннями.
class ReminderController extends AsyncNotifier<List<Reminder>> {
  Future<void> _writing = Future.value();

  File get _file =>
      File(p.join(ref.read(settingsStoreProvider).file.parent.path, 'reminders.json'));

  @override
  Future<List<Reminder>> build() async {
    final json = await readJsonWithBackup(_file);
    return [
      for (final item in json?['items'] as List? ?? const [])
        if (item is Map<String, Object?>) Reminder.fromJson(item),
    ];
  }

  Future<void> _set(List<Reminder> Function(List<Reminder> current) change) async {
    final next = change([...(state.value ?? await future)])..sort((a, b) => a.at.compareTo(b.at));
    state = AsyncData(next);
    await (_writing = _writing.then(
      (_) => writeJsonAtomic(_file, {'items': [for (final r in next) r.toJson()]}),
    ));
  }

  /// Одна папка — одне нагадування: повторний експорт замінює старе.
  Future<void> add(Reminder reminder) =>
      _set((all) => [...all.where((r) => r.folder != reminder.folder), reminder]);

  Future<void> remove(String id) => _set((all) => [...all.where((r) => r.id != id)]);

  Future<void> postpone(String id, Duration by) => _set(
    (all) => [for (final r in all) r.id == id ? r.postpone(DateTime.now().add(by)) : r],
  );
}

final reminderProvider = AsyncNotifierProvider<ReminderController, List<Reminder>>(
  ReminderController.new,
);

/// Виводить вікно наперед, коли настав час. У тестах підміняється.
final bringToFrontProvider = Provider<Future<void> Function()>(
  (ref) => () async {
    if (!Platform.isWindows) return;
    await windowManager.show();
    await windowManager.focus();
  },
);
