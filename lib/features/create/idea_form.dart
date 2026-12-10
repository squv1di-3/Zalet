import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/idea.dart';
import '../../state/create_controller.dart';
import '../../theme/app_colors.dart';
import '../../widgets/panel.dart';
import 'voice_input.dart';

/// Форма вибраної ідеї. Кожна зміна зберігається сама.
/// Створюється з ключем по id, тому поля не «перескакують» між ідеями.
class IdeaForm extends ConsumerStatefulWidget {
  const IdeaForm({super.key, required this.idea});

  final Idea idea;

  @override
  ConsumerState<IdeaForm> createState() => _IdeaFormState();
}

class _IdeaFormState extends ConsumerState<IdeaForm> {
  late final _text = TextEditingController(text: widget.idea.text);
  late final _location = TextEditingController(text: widget.idea.location);

  @override
  void didUpdateWidget(IdeaForm old) {
    super.didUpdateWidget(old);
    // Текст прийшов не з клавіатури (надиктований): показуємо його в полі.
    final text = widget.idea.text;
    if (text != _text.text) {
      _text.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    }
  }

  @override
  void dispose() {
    _text.dispose();
    _location.dispose();
    super.dispose();
  }

  void _update(Idea Function(Idea idea) change) =>
      ref.read(ideaControllerProvider.notifier).edit(widget.idea.id, change);

  @override
  Widget build(BuildContext context) {
    final idea = widget.idea;
    return Panel(
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            VoiceBar(ideaId: idea.id),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('idea-text'),
              controller: _text,
              autofocus: idea.isEmpty,
              minLines: 4,
              maxLines: 10,
              decoration: const InputDecoration(
                hintText: 'Про що ролик? Наприклад: кіт веде інтерв’ю з холодильником',
              ),
              onChanged: (v) => _update((i) => i.copyWith(text: v)),
            ),
            const _Label('Формат'),
            _Choice<IdeaFormat>(
              values: IdeaFormat.values,
              selected: idea.format,
              label: (v) => v.label,
              onSelected: (v) => _update((i) => i.copyWith(format: v)),
            ),
            const _Label('Тон'),
            _Choice<IdeaTone>(
              values: IdeaTone.values,
              selected: idea.tone,
              label: (v) => v.label,
              onSelected: (v) => _update((i) => i.copyWith(tone: v)),
            ),
            const _Label('Тривалість'),
            _Choice<int>(
              values: kIdeaDurations,
              selected: idea.durationSec,
              label: (v) => '$v с',
              onSelected: (v) => _update((i) => i.copyWith(durationSec: v)),
            ),
            const _Label('Людей у кадрі'),
            _Choice<int>(
              values: kIdeaPeople,
              selected: idea.people,
              label: (v) => v == kIdeaPeople.last ? '$v+' : '$v',
              onSelected: (v) => _update((i) => i.copyWith(people: v)),
            ),
            const _Label('Локація'),
            TextField(
              key: const ValueKey('idea-location'),
              controller: _location,
              decoration: const InputDecoration(hintText: 'Де знімаємо?'),
              onChanged: (v) => _update((i) => i.copyWith(location: v)),
            ),
            const SizedBox(height: 8),
            _Choice<String>(
              values: kIdeaLocations,
              selected: idea.location,
              label: (v) => v,
              onSelected: (v) {
                _location.text = v;
                _update((i) => i.copyWith(location: v));
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 8),
    child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600)),
  );
}

/// Вибір одного значення з кнопок-«пігулок».
class _Choice<T> extends StatelessWidget {
  const _Choice({
    required this.values,
    required this.selected,
    required this.label,
    required this.onSelected,
  });

  final List<T> values;
  final T selected;
  final String Function(T value) label;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final value in values)
        ChoiceChip(
          label: Text(label(value)),
          selected: value == selected,
          showCheckmark: false,
          backgroundColor: AppColors.background,
          selectedColor: AppColors.lime,
          side: BorderSide(color: value == selected ? AppColors.lime : AppColors.border),
          labelStyle: TextStyle(
            color: value == selected ? AppColors.onLime : AppColors.text,
            fontWeight: FontWeight.w600,
          ),
          onSelected: (_) => onSelected(value),
        ),
    ],
  );
}
