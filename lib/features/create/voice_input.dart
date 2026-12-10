import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/media_tools.dart';
import '../../state/providers.dart';
import '../../state/voice_controller.dart';
import '../../theme/app_colors.dart';

/// Рядок «Ідея» з кнопкою голосового вводу.
class VoiceBar extends ConsumerWidget {
  const VoiceBar({super.key, required this.ideaId});

  final String ideaId;

  Future<void> _chooseMicrophone(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final List<String> devices;
    try {
      devices = await ref.read(voiceControllerProvider.notifier).devices();
    } on MediaException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
      return;
    }
    if (!context.mounted) return;
    if (devices.isEmpty) {
      messenger.showSnackBar(const SnackBar(content: Text('Мікрофон не знайдено.')));
      return;
    }
    final current = ref.read(settingsProvider).value?.microphone ?? '';
    final selected = devices.contains(current) ? current : devices.first;
    final chosen = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Мікрофон'),
        children: [
          for (final device in devices)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, device),
              child: Row(
                children: [
                  Icon(
                    device == selected ? Icons.radio_button_checked : Icons.radio_button_off,
                    size: 18,
                    color: device == selected ? AppColors.lime : AppColors.textMuted,
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: Text(device)),
                ],
              ),
            ),
        ],
      ),
    );
    if (chosen != null) await ref.read(settingsProvider.notifier).setMicrophone(chosen);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final voice = ref.watch(voiceControllerProvider);
    final controller = ref.read(voiceControllerProvider.notifier);
    final mine = voice.ideaId == ideaId;
    final phase = mine ? voice.phase : VoicePhase.idle;
    final elsewhere = !mine && voice.phase != VoicePhase.idle;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Text('Ідея', style: TextStyle(fontWeight: FontWeight.w600)),
            const Spacer(),
            switch (phase) {
              VoicePhase.idle => OutlinedButton.icon(
                onPressed: elsewhere ? null : () => controller.start(ideaId),
                icon: const Icon(Icons.mic_none, size: 18),
                label: const Text('Надиктувати'),
              ),
              VoicePhase.starting => const _Busy('Вмикаю мікрофон…'),
              VoicePhase.recording => FilledButton.icon(
                onPressed: controller.stop,
                icon: const Icon(Icons.stop, size: 18),
                label: _Elapsed(since: voice.startedAt!),
              ),
              VoicePhase.recognizing => const _Busy('Розпізнаю…'),
            },
            if (phase == VoicePhase.idle)
              IconButton(
                tooltip: 'Вибрати мікрофон',
                onPressed: () => _chooseMicrophone(context, ref),
                icon: const Icon(Icons.settings_voice_outlined, size: 18, color: AppColors.textMuted),
              )
            else
              IconButton(
                tooltip: 'Скасувати запис',
                onPressed: controller.cancel,
                icon: const Icon(Icons.close, size: 18, color: AppColors.textMuted),
              ),
          ],
        ),
        if (mine && voice.error != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(voice.error!, style: const TextStyle(color: AppColors.orange)),
          ),
      ],
    );
  }
}

class _Busy extends StatelessWidget {
  const _Busy(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
      const SizedBox(width: 8),
      Text(text, style: const TextStyle(color: AppColors.textMuted)),
    ],
  );
}

/// «Стоп · 0:07», оновлюється щосекунди.
class _Elapsed extends StatefulWidget {
  const _Elapsed({required this.since});

  final DateTime since;

  @override
  State<_Elapsed> createState() => _ElapsedState();
}

class _ElapsedState extends State<_Elapsed> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = DateTime.now().difference(widget.since).inSeconds;
    return Text('Стоп · ${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}');
  }
}
