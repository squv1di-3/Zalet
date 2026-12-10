import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/project.dart';
import '../../models/zone.dart';
import '../../services/rules_check.dart';
import '../../state/providers.dart';
import '../../state/review_controller.dart';
import '../../theme/app_colors.dart';
import '../../widgets/panel.dart';

const _muted = TextStyle(fontSize: 12, color: AppColors.textMuted);
const _title = TextStyle(fontWeight: FontWeight.w600, fontSize: 16);

String _time(int ms) => formatDuration(Duration(milliseconds: ms));

/// Вкладка «Перевірка»: попередження й прогноз. Нічого не блокує.
class ReviewTab extends ConsumerWidget {
  const ReviewTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final review = ref.watch(reviewProvider);
    final controller = ref.read(reviewProvider.notifier);
    final warnings = review.warnings;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Expanded(child: Text('Правила платформ', style: _title)),
                    TextButton.icon(
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (_) => const ZonesDialog(),
                      ),
                      icon: const Icon(Icons.crop_free, size: 18),
                      label: const Text('Зони'),
                    ),
                    const SizedBox(width: 8),
                    if (review.busy)
                      TextButton(onPressed: controller.cancel, child: const Text('Скасувати'))
                    else
                      FilledButton(
                        onPressed: controller.run,
                        child: Text(warnings == null ? 'Перевірити' : 'Перевірити ще раз'),
                      ),
                  ],
                ),
                if (review.busy) ...[
                  const SizedBox(height: 8),
                  const LinearProgressIndicator(),
                  Text(review.message, style: _muted),
                ],
                if (review.error != null)
                  Text(review.error!, style: const TextStyle(color: AppColors.orange)),
                for (final note in review.notes)
                  Text(note, style: const TextStyle(color: AppColors.orange)),
                Expanded(
                  child: ListView(
                    children: [
                      if (warnings != null && warnings.isEmpty && !review.busy)
                        const Padding(
                          padding: EdgeInsets.only(top: 12),
                          child: Text('Нічого підозрілого не знайдено.'),
                        ),
                      for (final warn in warnings ?? const <Warn>[])
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.warning_amber, color: AppColors.orange),
                          title: Text(
                            warn.atMs == null ? warn.title : '${_time(warn.atMs!)}  ${warn.title}',
                          ),
                          subtitle: Text(warn.detail),
                          trailing: warn.atMs == null
                              ? null
                              : OutlinedButton(
                                  onPressed: () => showDialog<void>(
                                    context: context,
                                    builder: (_) => _ShowDialog(warn),
                                  ),
                                  child: const Text('Показати'),
                                ),
                        ),
                    ],
                  ),
                ),
                const Text('Це лише попередження: можна виправити або все одно викласти'),
                const Text(
                  'Музика з ZALET безпечна. Чужу музику всередині кліпів програма не розпізнає.',
                  style: _muted,
                ),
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
                const Text('Прогноз', style: _title),
                const SizedBox(height: 8),
                if (review.forecast == null)
                  const Text(
                    'Claude порівняє хук, довжину й темп з вашими попередніми роликами.',
                    style: _muted,
                  )
                else ...[
                  Text(review.forecast!),
                  const SizedBox(height: 12),
                  const Text('Слабке місце', style: TextStyle(color: AppColors.orange)),
                  Text(review.weak ?? ''),
                  const SizedBox(height: 12),
                  const Text(
                    'Це порівняння монтажу, а не прогноз переглядів: статистики програма не має.',
                    style: _muted,
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Малює зони (і, якщо є, місце проблеми) поверх кадру 9:16.
class _ZonePainter extends CustomPainter {
  const _ZonePainter(this.zones, [this.box]);

  final List<Zone> zones;
  final ({double left, double top, double right, double bottom})? box;

  @override
  void paint(Canvas canvas, Size size) {
    Rect rect(double left, double top, double right, double bottom) => Rect.fromLTRB(
      left / 100 * size.width,
      top / 100 * size.height,
      right / 100 * size.width,
      bottom / 100 * size.height,
    );
    final fill = Paint()..color = AppColors.orange.withValues(alpha: 0.18);
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..color = AppColors.orange;
    for (final z in zones) {
      final r = rect(z.x, z.y, z.x + z.width, z.y + z.height);
      canvas
        ..drawRect(r, fill)
        ..drawRect(r, edge);
    }
    final b = box;
    if (b != null) {
      canvas.drawRect(
        rect(b.left, b.top, b.right, b.bottom),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = AppColors.lime,
      );
    }
  }

  @override
  bool shouldRepaint(_ZonePainter old) => old.zones != zones || old.box != box;
}

class _ShowDialog extends ConsumerWidget {
  const _ShowDialog(this.warn);

  final Warn warn;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final frame = ref.watch(reviewFrameProvider(warn.atMs ?? 0));
    final zones = ref.watch(zonesProvider);
    return AlertDialog(
      title: Text('${_time(warn.atMs ?? 0)}  ${warn.title}'),
      content: SizedBox(
        width: 270,
        height: 480,
        child: frame.when(
          data: (bytes) => CustomPaint(
            foregroundPainter: _ZonePainter(warn.box == null ? const [] : zones, warn.box),
            child: Image.memory(Uint8List.fromList(bytes), fit: BoxFit.fill, gaplessPlayback: true),
          ),
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text('$e')),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Закрити')),
      ],
    );
  }
}

/// Прямокутники небезпечних зон: у відсотках кадру.
class ZonesDialog extends ConsumerWidget {
  const ZonesDialog({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final zones = ref.watch(zonesProvider);
    void save(List<Zone> next) => ref.read(settingsProvider.notifier).setZones(next);

    Widget field(int index, String label, double value, Zone Function(double v) change) =>
        SizedBox(
          width: 76,
          child: TextFormField(
            key: ValueKey('zone-$index-$label-$value'),
            initialValue: value.round().toString(),
            decoration: InputDecoration(labelText: label, isDense: true),
            keyboardType: TextInputType.number,
            onFieldSubmitted: (text) {
              final v = double.tryParse(text.trim().replaceAll(',', '.'));
              if (v == null) return;
              save([
                for (var i = 0; i < zones.length; i++)
                  i == index ? change(v.clamp(0, 100)) : zones[i],
              ]);
            },
          ),
        );

    return AlertDialog(
      title: const Text('Небезпечні зони, % кадру'),
      content: SizedBox(
        width: 640,
        height: 420,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 202,
              height: 360,
              child: CustomPaint(
                painter: _ZonePainter(zones),
                child: Container(
                  decoration: BoxDecoration(border: Border.all(color: AppColors.border)),
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: ListView(
                children: [
                  const Text('Змініть число й натисніть Enter.', style: _muted),
                  for (var i = 0; i < zones.length; i++) ...[
                    const SizedBox(height: 10),
                    Text(zones[i].name),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      children: [
                        field(i, 'зліва', zones[i].x, (v) => zones[i].copyWith(x: v)),
                        field(i, 'зверху', zones[i].y, (v) => zones[i].copyWith(y: v)),
                        field(i, 'ширина', zones[i].width, (v) => zones[i].copyWith(width: v)),
                        field(i, 'висота', zones[i].height, (v) => zones[i].copyWith(height: v)),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => save(kDefaultZones), child: const Text('Типові')),
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Готово')),
      ],
    );
  }
}
