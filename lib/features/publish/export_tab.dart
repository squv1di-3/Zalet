import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/publication.dart';
import '../../models/reminder.dart';
import '../../state/export_controller.dart';
import '../../state/providers.dart';
import '../../state/publish_controller.dart';
import '../../state/reminder_controller.dart';
import '../../state/render_controller.dart';
import '../../theme/app_colors.dart';
import '../../widgets/panel.dart';

/// Вкладка «Експорт»: файли для платформ, зараз або з нагадуванням.
class ExportTab extends ConsumerStatefulWidget {
  const ExportTab({super.key, required this.publication});

  final Publication publication;

  @override
  ConsumerState<ExportTab> createState() => _ExportTabState();
}

class _ExportTabState extends ConsumerState<ExportTab> {
  bool _later = false;
  late DateTime _at = () {
    final next = DateTime.now().add(const Duration(hours: 2));
    return DateTime(next.year, next.month, next.day, next.hour);
  }();

  Future<void> _pickDate() async {
    final today = DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: _at,
      firstDate: DateTime(today.year, today.month, today.day),
      lastDate: today.add(const Duration(days: 365)),
    );
    if (day != null) {
      setState(() => _at = DateTime(day.year, day.month, day.day, _at.hour, _at.minute));
    }
  }

  Future<void> _pickTime() async {
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_at));
    if (time != null) {
      setState(() => _at = DateTime(_at.year, _at.month, _at.day, time.hour, time.minute));
    }
  }

  @override
  Widget build(BuildContext context) {
    final publication = widget.publication;
    final job = ref.watch(exportProvider);
    final render = ref.watch(renderControllerProvider);
    final resumable = ref.watch(resumableRenderProvider).value != null;
    final permanent = ref.watch(settingsProvider).value?.hashtags ?? const <String>[];
    final reminders = ref.watch(reminderProvider).value ?? const <Reminder>[];
    final controller = ref.read(exportProvider.notifier);
    const title = TextStyle(fontWeight: FontWeight.w600, fontSize: 16);
    const muted = TextStyle(fontSize: 12, color: AppColors.textMuted);
    String two(int v) => v.toString().padLeft(2, '0');

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Panel(
            child: ListView(
              children: [
                const Text('Куди', style: title),
                for (final platform in PublishPlatform.values)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(platform.label),
                    value: publication.platforms.contains(platform),
                    onChanged: job.busy
                        ? null
                        : (v) => ref
                              .read(publicationProvider.notifier)
                              .edit(
                                (x) => x.copyWith(
                                  platforms: v == true
                                      ? {...x.platforms, platform}
                                      : x.platforms.difference({platform}),
                                ),
                              ),
                  ),
                const SizedBox(height: 8),
                const Text('Коли', style: title),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SegmentedButton<bool>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: false, label: Text('Зараз')),
                        ButtonSegment(value: true, label: Text('Запланувати')),
                      ],
                      selected: {_later},
                      onSelectionChanged: (v) => setState(() => _later = v.first),
                    ),
                    if (_later) ...[
                      OutlinedButton(
                        onPressed: _pickDate,
                        child: Text('${two(_at.day)}.${two(_at.month)}.${_at.year}'),
                      ),
                      OutlinedButton(
                        onPressed: _pickTime,
                        child: Text('${two(_at.hour)}:${two(_at.minute)}'),
                      ),
                    ],
                  ],
                ),
                if (_later)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text(
                      'ZALET нагадає й покладе опис у буфер обміну. '
                      'Нагадування працює, поки програма відкрита.',
                      style: muted,
                    ),
                  ),
                const SizedBox(height: 16),
                if (job.busy) ...[
                  LinearProgressIndicator(value: render.busy ? render.progress : null),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(child: Text(render.busy ? render.message : job.message)),
                      TextButton(onPressed: controller.cancel, child: const Text('Скасувати')),
                    ],
                  ),
                ] else
                  FilledButton.icon(
                    onPressed: publication.platforms.isEmpty
                        ? null
                        : () => controller.export(at: _later ? _at : null),
                    icon: const Icon(Icons.rocket_launch_outlined, size: 18),
                    label: Text(resumable ? 'Продовжити експорт' : 'Експортувати'),
                  ),
                if (job.error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(job.error!, style: const TextStyle(color: AppColors.orange)),
                  ),
                if (job.folder != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    job.at == null ? 'Готово.' : 'Готово. Нагадаю ${formatMoment(job.at!)}.',
                    style: const TextStyle(color: AppColors.teal),
                  ),
                  SelectableText(job.folder!, style: muted),
                  for (final note in job.notes)
                    Text(note, style: const TextStyle(color: AppColors.orange)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () => revealInExplorer(job.folder!),
                        icon: const Icon(Icons.folder_open, size: 16),
                        label: const Text('Відкрити папку'),
                      ),
                      for (final platform in publication.platforms)
                        OutlinedButton.icon(
                          onPressed: () => Clipboard.setData(
                            ClipboardData(text: publication.fullText(platform, permanent)),
                          ),
                          icon: const Icon(Icons.copy, size: 16),
                          label: Text(platform.label),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(width: 16),
        SizedBox(
          width: 340,
          child: Panel(
            child: ListView(
              children: [
                const Text('Заплановано', style: title),
                const SizedBox(height: 8),
                if (reminders.isEmpty) const Text('Поки нічого.', style: muted),
                for (final r in reminders)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(r.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(formatMoment(r.at)),
                    trailing: IconButton(
                      tooltip: 'Прибрати нагадування',
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => ref.read(reminderProvider.notifier).remove(r.id),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
