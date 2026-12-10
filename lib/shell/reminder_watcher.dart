import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/reminder.dart';
import '../state/reminder_controller.dart';
import '../state/render_controller.dart' show revealInExplorer;

/// Раз на 20 секунд перевіряє, чи не настав час викладати.
class ReminderWatcher extends ConsumerStatefulWidget {
  const ReminderWatcher({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<ReminderWatcher> createState() => _ReminderWatcherState();
}

class _ReminderWatcherState extends ConsumerState<ReminderWatcher> {
  Timer? _timer;
  bool _open = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 20), (_) => _check());
    // Прострочені нагадування показуємо одразу після запуску.
    ref.listenManual(reminderProvider, (_, _) => _check(), fireImmediately: true);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _check() async {
    final now = DateTime.now();
    final due = ref.read(reminderProvider).value?.where((r) => r.due(now)).firstOrNull;
    if (due == null || _open || !mounted) return;
    _open = true;
    try {
      // Перший опис одразу в буфері: лишається вставити.
      final first = due.texts.values.firstOrNull;
      if (first != null) await Clipboard.setData(ClipboardData(text: first));
      await ref.read(bringToFrontProvider)();
      if (!mounted) return;
      final done = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) => _ReminderDialog(due),
      );
      final reminders = ref.read(reminderProvider.notifier);
      if (done == true) {
        await reminders.remove(due.id);
      } else {
        await reminders.postpone(due.id, const Duration(minutes: 10));
      }
    } finally {
      _open = false;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _ReminderDialog extends StatelessWidget {
  const _ReminderDialog(this.reminder);

  final Reminder reminder;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Час викладати: ${reminder.title}'),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Заплановано на ${formatMoment(reminder.at)}.'
            '${reminder.texts.isEmpty ? '' : ' Опис для ${reminder.texts.keys.first.label} уже в буфері обміну.'}',
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final e in reminder.texts.entries)
                OutlinedButton.icon(
                  onPressed: () => Clipboard.setData(ClipboardData(text: e.value)),
                  icon: const Icon(Icons.copy, size: 16),
                  label: Text(e.key.label),
                ),
              OutlinedButton.icon(
                onPressed: () => revealInExplorer(reminder.folder),
                icon: const Icon(Icons.folder_open, size: 16),
                label: const Text('Папка'),
              ),
            ],
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: const Text('Нагадати за 10 хв'),
      ),
      FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Готово')),
    ],
  );
}
