import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/app_section.dart';
import '../../models/publication.dart';
import '../../state/project_controller.dart';
import '../../state/providers.dart';
import '../../state/publish_controller.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';
import '../../widgets/panel.dart';
import '../../widgets/tools_banner.dart';
import 'cover_tab.dart';
import 'export_tab.dart';
import 'processing_tab.dart';
import 'review_tab.dart';

enum PublishTab {
  texts('Тексти'),
  cover('Обкладинка'),
  processing('Обробка'),
  review('Перевірка'),
  export('Експорт');

  const PublishTab(this.label);

  final String label;
}

class PublishTabNotifier extends Notifier<PublishTab> {
  @override
  PublishTab build() => PublishTab.texts;

  void select(PublishTab tab) => state = tab;
}

final publishTabProvider = NotifierProvider<PublishTabNotifier, PublishTab>(PublishTabNotifier.new);

/// Екран «Публікація» для відкритого проєкту монтажу.
class PublishScreen extends ConsumerWidget {
  const PublishScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(projectControllerProvider);
    final publication = ref.watch(publicationProvider).value;
    final tab = ref.watch(publishTabProvider);
    void toMontage() => ref.read(sectionProvider.notifier).select(AppSection.montage);

    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: 'Публікація',
            subtitle: session?.project.name ?? 'Спершу потрібне змонтоване відео',
            trailing: session == null
                ? null
                : OutlinedButton.icon(
                    onPressed: toMontage,
                    icon: const Icon(Icons.arrow_back, size: 18),
                    label: const Text('До монтажу'),
                  ),
          ),
          const ToolsBanner(),
          const SizedBox(height: 16),
          if (session != null) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: SegmentedButton<PublishTab>(
                showSelectedIcon: false,
                segments: [
                  for (final t in PublishTab.values) ButtonSegment(value: t, label: Text(t.label)),
                ],
                selected: {tab},
                onSelectionChanged: (v) => ref.read(publishTabProvider.notifier).select(v.first),
              ),
            ),
            const SizedBox(height: 12),
          ],
          Expanded(
            child: session == null
                ? Panel(
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text(
                            'Відкрийте проєкт у «Монтажі» й натисніть «Опублікувати».',
                            style: TextStyle(color: AppColors.textMuted),
                          ),
                          const SizedBox(height: 16),
                          FilledButton(onPressed: toMontage, child: const Text('Перейти до монтажу')),
                        ],
                      ),
                    ),
                  )
                : publication == null
                ? const Center(child: CircularProgressIndicator())
                : tab == PublishTab.review
                ? const ReviewTab()
                : tab == PublishTab.processing
                ? ProcessingTab(key: ValueKey('p${session.dir}'), publication: publication)
                : tab == PublishTab.export
                ? ExportTab(key: ValueKey('e${session.dir}'), publication: publication)
                : tab == PublishTab.cover
                ? CoverTab(key: ValueKey('c${session.dir}'), publication: publication)
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: _Captions(key: ValueKey(session.dir), publication: publication),
                      ),
                      const SizedBox(width: 16),
                      SizedBox(
                        width: 340,
                        child: _Hashtags(key: ValueKey('t${session.dir}'), publication: publication),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _Captions extends ConsumerWidget {
  const _Captions({super.key, required this.publication});

  final Publication publication;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final job = ref.watch(captionProvider);
    final controller = ref.read(captionProvider.notifier);
    final has = publication.captions.isNotEmpty;

    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text('Опис', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
              ),
              if (job.busy) ...[
                const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 8),
                const Text('Claude пише…', style: TextStyle(color: AppColors.textMuted)),
                TextButton(onPressed: controller.cancel, child: const Text('Скасувати')),
              ] else
                FilledButton.icon(
                  onPressed: controller.generate,
                  icon: const Icon(Icons.auto_awesome, size: 18),
                  label: Text(has ? 'Згенерувати ще' : 'Згенерувати описи'),
                ),
            ],
          ),
          if (job.error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(job.error!, style: const TextStyle(color: AppColors.orange)),
            ),
          const SizedBox(height: 12),
          SegmentedButton<CaptionStyle>(
            showSelectedIcon: false,
            segments: [
              for (final s in CaptionStyle.values) ButtonSegment(value: s, label: Text(s.label)),
            ],
            selected: {publication.style},
            onSelectionChanged: (v) => ref
                .read(publicationProvider.notifier)
                .edit((p) => p.copyWith(style: v.first)),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: ListView(
              children: [
                for (final platform in PublishPlatform.values)
                  _CaptionField(platform: platform, publication: publication),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CaptionField extends ConsumerStatefulWidget {
  const _CaptionField({required this.platform, required this.publication});

  final PublishPlatform platform;
  final Publication publication;

  @override
  ConsumerState<_CaptionField> createState() => _CaptionFieldState();
}

class _CaptionFieldState extends ConsumerState<_CaptionField> {
  late final _text = TextEditingController(text: widget.publication.caption(widget.platform));

  @override
  void didUpdateWidget(_CaptionField old) {
    super.didUpdateWidget(old);
    // Інший настрій або новий текст від Claude.
    final text = widget.publication.caption(widget.platform);
    if (text != _text.text) _text.text = text;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _copy() async {
    final messenger = ScaffoldMessenger.of(context);
    final tags = ref.read(settingsProvider).value?.hashtags ?? const <String>[];
    await Clipboard.setData(
      ClipboardData(text: widget.publication.fullText(widget.platform, tags)),
    );
    messenger.showSnackBar(
      SnackBar(content: Text('Скопійовано опис і хештеги для ${widget.platform.label}')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final platform = widget.platform;
    final tags = ref.watch(settingsProvider).value?.hashtags ?? const <String>[];
    // YouTube обмежує лише назву; на інших платформах хештеги входять у довжину.
    final length = platform == PublishPlatform.shorts
        ? widget.publication.caption(platform).characters.length
        : widget.publication.fullText(platform, tags).characters.length;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(platform.label, style: const TextStyle(fontWeight: FontWeight.w600)),
              if (platform == PublishPlatform.shorts)
                const Text(' · назва', style: TextStyle(color: AppColors.textMuted)),
              const Spacer(),
              Text(
                '$length / ${platform.limit}',
                style: TextStyle(
                  fontSize: 12,
                  color: length > platform.limit ? AppColors.orange : AppColors.textMuted,
                ),
              ),
              IconButton(
                tooltip: 'Копіювати з хештегами',
                visualDensity: VisualDensity.compact,
                onPressed: _copy,
                icon: const Icon(Icons.copy, size: 16, color: AppColors.textMuted),
              ),
            ],
          ),
          TextField(
            key: ValueKey('caption-${platform.name}'),
            controller: _text,
            minLines: 1,
            maxLines: 6,
            onChanged: (v) =>
                ref.read(publicationProvider.notifier).edit((p) => p.withCaption(platform, v)),
          ),
        ],
      ),
    );
  }
}

class _Hashtags extends ConsumerStatefulWidget {
  const _Hashtags({super.key, required this.publication});

  final Publication publication;

  @override
  ConsumerState<_Hashtags> createState() => _HashtagsState();
}

class _HashtagsState extends ConsumerState<_Hashtags> {
  final _input = TextEditingController();

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _add() {
    final added = parseHashtags(_input.text);
    if (added.isEmpty) return;
    ref
        .read(publicationProvider.notifier)
        .edit((p) => p.copyWith(hashtags: parseHashtags([...p.hashtags, ...added].join(' '))));
    _input.clear();
  }

  @override
  Widget build(BuildContext context) {
    final permanent = ref.watch(settingsProvider).value?.hashtags ?? const <String>[];
    const title = TextStyle(fontWeight: FontWeight.w600);
    const muted = TextStyle(color: AppColors.textMuted);
    Widget chip(String tag, {VoidCallback? onDeleted}) => InputChip(
      label: Text(tag),
      avatar: onDeleted == null
          ? const Icon(Icons.lock_outline, size: 16, color: AppColors.textMuted)
          : null,
      onDeleted: onDeleted,
      deleteButtonTooltipMessage: 'Видалити',
      backgroundColor: AppColors.background,
      side: const BorderSide(color: AppColors.border),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(kRadius)),
    );

    return Panel(
      child: ListView(
        children: [
          const Text('Хештеги', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
          const SizedBox(height: 14),
          const Text('Постійні', style: title),
          const SizedBox(height: 8),
          if (permanent.isEmpty)
            const Text('Список порожній. Додаються в налаштуваннях.', style: muted)
          else
            Wrap(spacing: 8, runSpacing: 8, children: [for (final tag in permanent) chip(tag)]),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => ref.read(sectionProvider.notifier).select(AppSection.settings),
              child: const Text('Змінити в налаштуваннях'),
            ),
          ),
          const SizedBox(height: 10),
          const Text('Під це відео', style: title),
          const SizedBox(height: 8),
          if (widget.publication.hashtags.isEmpty)
            const Text('Claude запропонує їх разом з описами.', style: muted)
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final tag in widget.publication.hashtags)
                  chip(
                    tag,
                    onDeleted: () => ref.read(publicationProvider.notifier).edit(
                      (p) => p.copyWith(
                        hashtags: [for (final t in p.hashtags) if (t != tag) t],
                      ),
                    ),
                  ),
              ],
            ),
          const SizedBox(height: 10),
          TextField(
            key: const ValueKey('hashtag-input'),
            controller: _input,
            onSubmitted: (_) => _add(),
            decoration: InputDecoration(
              hintText: 'Свій хештег і Enter',
              suffixIcon: IconButton(
                tooltip: 'Додати',
                onPressed: _add,
                icon: const Icon(Icons.add, size: 18),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
