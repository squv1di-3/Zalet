import 'package:flutter/material.dart';

import '../../models/script.dart';
import '../../theme/app_colors.dart';

/// Кнопка «Сценарій» у монтажі: нагадує, які сцени мають бути серед кліпів.
class ScriptHintButton extends StatelessWidget {
  const ScriptHintButton({super.key, required this.script});

  final Script script;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    icon: const Icon(Icons.description_outlined, size: 18),
    label: const Text('Сценарій'),
    onPressed: () => showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(script.title),
        content: SizedBox(
          width: 520,
          child: ListView(
            shrinkWrap: true,
            children: [
              const Text(
                'Claude розставить кліпи за цими сценами, коли ви натиснете «План з Claude».',
                style: TextStyle(color: AppColors.textMuted),
              ),
              if (script.chosenHook != null) _line('Хук', script.chosenHook!),
              for (final scene in script.scenes)
                _line('Сцена ${scene.number} · ${scene.timing}', scene.action),
              if (script.cta.isNotEmpty) _line('Заклик', script.cta),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Закрити')),
        ],
      ),
    ),
  );

  Widget _line(String head, String text) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(head, style: const TextStyle(fontWeight: FontWeight.w600, color: AppColors.lime)),
        const SizedBox(height: 4),
        SelectableText(text),
      ],
    ),
  );
}
