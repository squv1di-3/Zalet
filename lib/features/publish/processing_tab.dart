import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/app_settings.dart';
import '../../models/project.dart';
import '../../models/publication.dart';
import '../../services/claude_service.dart';
import '../../state/export_controller.dart';
import '../../state/plan_controller.dart';
import '../../state/processing.dart';
import '../../state/providers.dart';
import '../../state/publish_controller.dart';
import '../../theme/app_colors.dart';
import '../../widgets/panel.dart';
import 'blur_section.dart';

const _muted = TextStyle(fontSize: 12, color: AppColors.textMuted);

String _time(int ms) => formatDuration(Duration(milliseconds: ms));

/// Вкладка «Обробка»: що зробити з відео перед експортом.
class ProcessingTab extends ConsumerStatefulWidget {
  const ProcessingTab({super.key, required this.publication});

  final Publication publication;

  @override
  ConsumerState<ProcessingTab> createState() => _ProcessingTabState();
}

class _ProcessingTabState extends ConsumerState<ProcessingTab> {
  bool _picking = false;
  String? _teaserError;

  void _edit(Publication Function(Publication p) change) =>
      ref.read(publicationProvider.notifier).edit(change);

  Future<void> _pickLogo() async {
    final files = await FilePicker.pickFiles(
      dialogTitle: 'PNG логотипа',
      type: FileType.custom,
      allowedExtensions: const ['png'],
    );
    final path = files.firstOrNull?.path;
    if (path != null) await ref.read(settingsProvider.notifier).setLogo(path: path);
  }

  Future<void> _pickTeaser() async {
    final plan = await ref.read(editPlanProvider.future);
    if (plan == null) {
      setState(() => _teaserError = 'Спершу зробіть план монтажу.');
      return;
    }
    setState(() {
      _picking = true;
      _teaserError = null;
    });
    try {
      await ref.read(exportProvider.notifier).pickTeaser(plan, null);
    } on ClaudeException catch (e) {
      _teaserError = e.message;
    }
    if (mounted) setState(() => _picking = false);
  }

  @override
  Widget build(BuildContext context) {
    final publication = widget.publication;
    final settings = ref.watch(settingsProvider).value ?? const AppSettings();
    ref.watch(exportProvider); // щоб контролер жив, поки Claude вибирає тизер

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: Panel(child: _censor(publication))),
        const SizedBox(width: 16),
        SizedBox(
          width: 380,
          child: Panel(
            child: ListView(
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Водяний знак'),
                  value: publication.watermark,
                  onChanged: (v) => _edit((p) => p.copyWith(watermark: v)),
                ),
                if (publication.watermark) ...[
                  OutlinedButton.icon(
                    onPressed: _pickLogo,
                    icon: const Icon(Icons.image_outlined, size: 18),
                    label: Text(
                      settings.logo.isEmpty ? 'Вибрати PNG логотипа' : 'Інший логотип',
                    ),
                  ),
                  if (settings.logo.isNotEmpty) Text(settings.logo, style: _muted),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final corner in LogoCorner.values)
                        ChoiceChip(
                          label: Text(corner.label),
                          selected: settings.logoCorner == corner,
                          onSelected: (_) =>
                              ref.read(settingsProvider.notifier).setLogo(corner: corner),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text('Непрозорість: ${(settings.logoOpacity * 100).round()}%'),
                  Slider(
                    value: settings.logoOpacity,
                    min: 0.1,
                    divisions: 18,
                    onChanged: (v) => ref.read(settingsProvider.notifier).setLogo(opacity: v),
                  ),
                ],
                const Divider(height: 24),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Тизер для сторіс'),
                  subtitle: const Text(
                    '3 с з написом «$kTeaserText», окремий файл $kTeaserFile',
                    style: _muted,
                  ),
                  value: publication.teaser,
                  onChanged: (v) => _edit((p) => p.copyWith(teaser: v)),
                ),
                if (publication.teaser) ...[
                  Text(
                    publication.teaserMs == null
                        ? 'Момент вибере Claude під час експорту.'
                        : 'Момент: з ${_time(publication.teaserMs!)}',
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _picking ? null : _pickTeaser,
                    icon: const Icon(Icons.auto_awesome, size: 18),
                    label: Text(_picking ? 'Claude вибирає…' : 'Вибрати момент'),
                  ),
                  if (_teaserError != null)
                    Text(_teaserError!, style: const TextStyle(color: AppColors.orange)),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _censor(Publication publication) {
    final hits = publication.censor ? ref.watch(censorHitsProvider) : null;
    final found = hits?.value ?? const [];
    final list = publication.censor ? ref.watch(profanityListProvider).value : null;
    return ListView(
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Автоцензура мату'),
          subtitle: const Text('«Біп» поверх звуку й зірочки в субтитрах', style: _muted),
          value: publication.censor,
          onChanged: (v) => _edit((p) => p.copyWith(censor: v)),
        ),
        if (publication.censor) ...[
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: list == null ? null : () => Process.start('notepad.exe', [list.path]),
                icon: const Icon(Icons.edit_note, size: 18),
                label: const Text('Список слів'),
              ),
              TextButton(
                onPressed: () => ref.invalidate(profanityListProvider),
                child: const Text('Перечитати'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (hits == null || hits.isLoading)
            const Text('Шукаю…', style: _muted)
          else if (found.isEmpty)
            const Text('Нічого не знайдено. Видно лише те, що розпізнав whisper.', style: _muted)
          else
            for (final h in found)
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text('${_time(h.startMs)}  ${h.text}'),
                value: !publication.censorSkip.contains(h.startMs),
                onChanged: (v) => _edit(
                  (p) => p.copyWith(
                    censorSkip: v == true
                        ? p.censorSkip.difference({h.startMs})
                        : {...p.censorSkip, h.startMs},
                  ),
                ),
              ),
        ],
        const Divider(height: 24),
        BlurSection(publication: publication),
      ],
    );
  }
}
