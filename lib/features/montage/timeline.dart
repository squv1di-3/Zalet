import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/catalog.dart';
import '../../models/edit_plan.dart';
import '../../models/project.dart';
import '../../models/timeline_track.dart';
import '../../models/transcript.dart';
import '../../services/plan_edit.dart' as edit;
import '../../state/plan_controller.dart';
import '../../state/project_controller.dart';
import '../../theme/app_colors.dart';
import '../../widgets/panel.dart';
import 'player_state.dart';

/// Вибраний на таймлайні блок плану: шматок (номер у плані) або ефект чи звук
/// (номер у рішеннях).
typedef _Selection = ({TimelineTrack track, int index});

/// Таймлайн з доріжками. Два вигляди:
/// - «План» — фінальне відео: склейки, субтитри, музика, звуки, ефекти.
///   Тут є курсор і ручні правки;
/// - «Кліпи» — оригінали підряд, вирізані паузи затемнені.
class Timeline extends ConsumerStatefulWidget {
  const Timeline({super.key, required this.session, this.onSelect});

  static const _labelWidth = 130.0;
  static const _gap = 4.0;
  static const _rulerHeight = 24.0;
  static const _toolbarHeight = 40.0;

  /// У низькому вікні доріжки тонші, щоб програвачу лишалося місце.
  static double _rowHeightFor(BuildContext context) =>
      MediaQuery.sizeOf(context).height < 780 ? 22 : 24;

  /// 6 доріжок, панель кнопок, шкала, відступи й рамка.
  static double heightFor(BuildContext context) =>
      _toolbarHeight + _rulerHeight + (_rowHeightFor(context) + _gap) * 6 + 26;

  final ProjectSession session;
  final ValueChanged<String>? onSelect;

  @override
  ConsumerState<Timeline> createState() => _TimelineState();
}

class _TimelineState extends ConsumerState<Timeline> {
  bool _showClips = false;
  double _zoom = 1;
  _Selection? _selected;
  final _scroll = ScrollController();
  final _focus = FocusNode(debugLabel: 'timeline');

  ProjectSession get session => widget.session;

  @override
  void dispose() {
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  Map<String, Clip> get _clips => {for (final c in session.project.clips) c.id: c};

  /// Курсор: де на таймлайні зараз програвач.
  int? _playheadMs(EditPlan? plan, PlayerPosition? position) {
    if (position == null) return null;
    var offset = 0;
    for (final clip in session.project.clips) {
      if (previewPathFor(session, clip) == position.path) {
        return plan == null ? offset + position.ms : edit.outputMoment(plan, clip.id, position.ms);
      }
      offset += clip.durationMs;
    }
    return null;
  }

  void _seekClip(String clipId, int sourceMs) {
    widget.onSelect?.call(clipId);
    final path = previewPathFor(session, _clips[clipId]);
    if (path == null) return;
    ref.read(seekRequestProvider.notifier).seek(path, sourceMs);
    ref.read(playerPositionProvider.notifier).set(path, sourceMs);
  }

  void _seek(EditPlan? plan, int ms) {
    if (plan != null) {
      final moment = edit.sourceMoment(plan, ms.clamp(0, max(0, plan.durationMs - 1)).toInt());
      if (moment != null) _seekClip(moment.clipId, moment.ms);
      return;
    }
    var offset = 0;
    for (final clip in session.project.clips) {
      if (ms < offset + clip.durationMs) return _seekClip(clip.id, max(0, ms - offset));
      offset += clip.durationMs;
    }
  }

  void _select(TimelineTrack track, int index) {
    setState(() => _selected = (track: track, index: index));
    _focus.requestFocus();
  }

  void _removeSelected(EditPlan plan) {
    final selected = _selected;
    if (selected == null) return;
    final controller = ref.read(planControllerProvider.notifier);
    switch (selected.track) {
      case TimelineTrack.video:
        if (selected.index >= plan.segments.length) return;
        final piece = plan.segments[selected.index];
        controller.edit((d) => edit.removeSegment(d, piece));
      case TimelineTrack.effects:
        controller.edit((d) => edit.removeEffect(d, selected.index));
      case TimelineTrack.sfx:
        controller.edit((d) => edit.removeSfx(d, selected.index));
      case TimelineTrack.music:
        controller.edit((d) => edit.setMusic(d, null));
      case TimelineTrack.subtitles:
      case TimelineTrack.voice:
        return;
    }
    setState(() => _selected = null);
  }

  void _addCue(EditPlan plan, int playheadMs, CatalogItem item) {
    final moment = edit.sourceMoment(plan, playheadMs);
    if (moment == null) return;
    final cue = SourceCue(item.id, moment.clipId, moment.ms);
    ref.read(planControllerProvider.notifier).edit(
        (d) => item.type == AssetType.sfx ? edit.addSfx(d, cue) : edit.addEffect(d, cue));
  }

  @override
  Widget build(BuildContext context) {
    // Після будь-якої зміни плану номери блоків інші.
    ref.listen(editPlanProvider, (before, after) {
      if (!identical(before?.value, after.value) && _selected != null) {
        setState(() => _selected = null);
      }
    });
    final project = session.project;
    final plan = ref.watch(editPlanProvider).value;
    final catalog = ref.watch(catalogProvider).value ?? const Catalog([]);
    final planMode = plan != null && !_showClips;
    final shown = planMode ? plan : null;
    final rawMs = project.clips.fold<int>(0, (sum, c) => sum + c.durationMs);
    final totalMs = max(30000, planMode ? plan.durationMs : rawMs);
    final playhead = _playheadMs(shown, ref.watch(playerPositionProvider));
    final words = <String, List<Word>>{
      if (!planMode)
        for (final clip in project.clips)
          if (clip.transcriptPath != null)
            clip.id: ref
                    .watch(transcriptProvider(session.absolute(clip.transcriptPath!)))
                    .value
                    ?.words ??
                const [],
    };

    return CallbackShortcuts(
      bindings: {
        if (planMode)
          const SingleActivator(LogicalKeyboardKey.delete): () => _removeSelected(plan),
        if (planMode)
          const SingleActivator(LogicalKeyboardKey.keyZ, control: true): () =>
              ref.read(planControllerProvider.notifier).undo(),
      },
      child: Focus(
        focusNode: _focus,
        child: Panel(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              SizedBox(
                height: Timeline._toolbarHeight,
                child: _toolbar(plan, catalog, planMode, playhead),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _labels(Timeline._rowHeightFor(context)),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final width = constraints.maxWidth * _zoom;
                        final pxPerMs = width / totalMs;
                        return Scrollbar(
                          controller: _scroll,
                          thumbVisibility: _zoom > 1,
                          child: SingleChildScrollView(
                            controller: _scroll,
                            scrollDirection: Axis.horizontal,
                            child: SizedBox(
                              width: width,
                              child: _tracks(
                                  shown, catalog, words, totalMs, pxPerMs, playhead),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _toolbar(EditPlan? plan, Catalog catalog, bool planMode, int? playhead) {
    final controller = ref.read(planControllerProvider.notifier);
    return Row(
      children: [
        SizedBox(
          width: Timeline._labelWidth,
          child: Align(
            alignment: Alignment.centerLeft,
            child: plan == null
                ? const Text('Таймлайн',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13))
                : Tooltip(
                    message: planMode ? 'Показати оригінали' : 'Показати план',
                    child: InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: () => setState(() {
                        _showClips = !_showClips;
                        _selected = null;
                      }),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(planMode ? 'План' : 'Кліпи',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                          const SizedBox(width: 4),
                          const Icon(Icons.swap_horiz, size: 16, color: AppColors.textMuted),
                        ],
                      ),
                    ),
                  ),
          ),
        ),
        if (planMode && plan != null) ...[
          for (final (type, label) in const [
            (AssetType.effect, 'Ефект'),
            (AssetType.sfx, 'Звук'),
          ])
            _Menu(
              label: label,
              icon: Icons.add,
              tooltip: playhead == null
                  ? 'Спершу поставте курсор: клацніть по шкалі часу'
                  : '$label у місці курсора',
              items: playhead == null
                  ? const []
                  : [
                      for (final item in catalog.of(type))
                        (item.name, () => _addCue(plan, playhead, item)),
                    ],
            ),
          _Menu(
            label: 'Музика: ${catalog.byId(plan.music ?? '')?.name ?? 'немає'}',
            icon: Icons.music_note,
            tooltip: 'Фонова музика; під голосом вона тихша',
            items: [
              ('Без музики', () => controller.edit((d) => edit.setMusic(d, null))),
              for (final item in catalog.of(AssetType.music))
                (item.name, () => controller.edit((d) => edit.setMusic(d, item.id))),
            ],
          ),
          TextButton.icon(
            onPressed: _selected == null ? null : () => _removeSelected(plan),
            icon: const Icon(Icons.delete_outline, size: 16),
            label: const Text('Прибрати'),
          ),
          IconButton(
            tooltip: 'Скасувати правку (Ctrl+Z)',
            visualDensity: VisualDensity.compact,
            onPressed: controller.canUndo ? controller.undo : null,
            icon: const Icon(Icons.undo, size: 18),
          ),
        ],
        const Spacer(),
        IconButton(
          tooltip: 'Дрібніше',
          visualDensity: VisualDensity.compact,
          onPressed: _zoom > 1 ? () => setState(() => _zoom = max(1, _zoom / 2)) : null,
          icon: const Icon(Icons.zoom_out, size: 18),
        ),
        IconButton(
          tooltip: 'Крупніше',
          visualDensity: VisualDensity.compact,
          onPressed: _zoom < 16 ? () => setState(() => _zoom *= 2) : null,
          icon: const Icon(Icons.zoom_in, size: 18),
        ),
      ],
    );
  }

  Widget _labels(double rowHeight) => SizedBox(
        width: Timeline._labelWidth,
        child: Column(
          children: [
            const SizedBox(height: Timeline._rulerHeight),
            for (final track in TimelineTrack.values)
              Container(
                height: rowHeight,
                margin: const EdgeInsets.only(top: Timeline._gap),
                child: Row(
                  children: [
                    Dot(track.color),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        track.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      );

  Widget _tracks(EditPlan? plan, Catalog catalog, Map<String, List<Word>> words, int totalMs,
      double pxPerMs, int? playhead) {
    void seekAt(double x) => _seek(plan, (x / pxPerMs).round());
    return Stack(
      children: [
        Column(
          children: [
            GestureDetector(
              key: const ValueKey('ruler'),
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => seekAt(d.localPosition.dx),
              onHorizontalDragUpdate: (d) => seekAt(d.localPosition.dx),
              child: SizedBox(
                height: Timeline._rulerHeight,
                child: _Ruler(totalMs: totalMs, pxPerMs: pxPerMs),
              ),
            ),
            for (final track in TimelineTrack.values)
              Container(
                height: Timeline._rowHeightFor(context),
                margin: const EdgeInsets.only(top: Timeline._gap),
                clipBehavior: ui.Clip.hardEdge,
                decoration: BoxDecoration(
                  color: AppColors.background,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: AppColors.border),
                ),
                child: Stack(
                  children: plan == null
                      ? _clipBlocks(track, session.project, words, pxPerMs)
                      : _planBlocks(track, plan, catalog, pxPerMs),
                ),
              ),
          ],
        ),
        if (playhead != null)
          Positioned(
            key: const ValueKey('playhead'),
            left: playhead * pxPerMs,
            top: 0,
            bottom: 0,
            child: const IgnorePointer(
              child: ColoredBox(color: AppColors.lime, child: SizedBox(width: 2)),
            ),
          ),
      ],
    );
  }

  static Widget _at(int startMs, int endMs, double pxPerMs, Widget child) => Positioned(
        left: startMs * pxPerMs,
        width: max(3.0, (endMs - startMs) * pxPerMs),
        top: 2,
        bottom: 2,
        child: child,
      );

  static Widget _bar(Color color, bool selected) => Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: selected ? 0.8 : 0.45),
          borderRadius: BorderRadius.circular(2),
        ),
      );

  static Widget _label(String text, Color color, bool selected,
          {List<Widget> under = const []}) =>
      Container(
        margin: const EdgeInsets.only(right: 1),
        clipBehavior: ui.Clip.antiAlias,
        decoration: BoxDecoration(
          color: color.withValues(alpha: selected ? 0.35 : 0.18),
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: color.withValues(alpha: selected ? 1 : 0.5)),
        ),
        child: Stack(
          children: [
            ...under,
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(text,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.clip,
                      style: const TextStyle(fontSize: 11, color: AppColors.text)),
                ),
              ),
            ),
          ],
        ),
      );

  // ---------- вигляд «План» ----------

  List<Widget> _planBlocks(
      TimelineTrack track, EditPlan plan, Catalog catalog, double pxPerMs) {
    final clips = _clips;
    bool isSelected(int index) => _selected?.track == track && _selected?.index == index;
    List<Widget> cues(List<PlacedCue> list) => [
          for (final cue in list)
            _at(
              cue.atMs,
              cue.endMs,
              pxPerMs,
              Tooltip(
                message: catalog.byId(cue.id)?.name ?? cue.id,
                child: GestureDetector(
                  onTap: () {
                    _seek(plan, cue.atMs);
                    _select(track, cue.sourceIndex!);
                  },
                  child: _label(
                    catalog.byId(cue.id)?.name ?? '',
                    track.color,
                    isSelected(cue.sourceIndex!),
                  ),
                ),
              ),
            ),
        ];

    switch (track) {
      case TimelineTrack.video:
        return [
          for (final (i, seg) in plan.segments.indexed)
            _at(
              seg.outStartMs,
              seg.outEndMs,
              pxPerMs,
              GestureDetector(
                onTap: () {
                  _seekClip(seg.clipId, seg.sourceStartMs);
                  _select(track, i);
                },
                child: _label(clips[seg.clipId]?.name ?? '', track.color, isSelected(i)),
              ),
            ),
        ];
      case TimelineTrack.voice:
        return [
          for (final seg in plan.segments)
            if (clips[seg.clipId]?.hasAudio ?? false)
              _at(seg.outStartMs, seg.outEndMs, pxPerMs, _bar(track.color, false)),
        ];
      case TimelineTrack.subtitles:
        return [
          for (final w in plan.subtitles)
            _at(
              w.startMs,
              max(w.endMs, w.startMs + 60),
              pxPerMs,
              Tooltip(message: w.text, child: _bar(track.color, true)),
            ),
        ];
      case TimelineTrack.effects:
        return cues(plan.effects);
      case TimelineTrack.sfx:
        return cues(plan.sfx);
      case TimelineTrack.music:
        final music = catalog.byId(plan.music ?? '');
        if (music == null) return const [];
        return [
          _at(
            0,
            plan.durationMs,
            pxPerMs,
            GestureDetector(
              onTap: () => _select(track, 0),
              child: _label(music.name, track.color, isSelected(0)),
            ),
          ),
        ];
    }
  }

  // ---------- вигляд «Кліпи» ----------

  List<Widget> _clipBlocks(
      TimelineTrack track, Project project, Map<String, List<Word>> words, double pxPerMs) {
    final blocks = <Widget>[];
    var offset = 0;
    for (final clip in project.clips) {
      if (clip.durationMs <= 0) continue;
      final selected = clip.id == session.selectedClipId;
      Widget at(int startMs, int endMs, Widget child) =>
          _at(offset + startMs, offset + endMs, pxPerMs, child);

      switch (track) {
        case TimelineTrack.video:
          blocks.add(at(
            0,
            clip.durationMs,
            GestureDetector(
              onTap: widget.onSelect == null ? null : () => widget.onSelect!(clip.id),
              child: _label(clip.name, track.color, selected, under: [
                // Вирізані паузи затемнені; назва кліпу лишається поверх.
                for (final cut in project.cutsFor(clip))
                  Positioned(
                    left: cut.startMs * pxPerMs,
                    width: max(1.0, cut.durationMs * pxPerMs),
                    top: 0,
                    bottom: 0,
                    child: ColoredBox(color: AppColors.background.withValues(alpha: 0.78)),
                  ),
              ]),
            ),
          ));
        case TimelineTrack.voice:
          if (!clip.hasAudio) break;
          final ranges = clip.analysisState == AnalysisState.ready
              ? keepRanges(clip.durationMs, project.cutsFor(clip))
              : [TimeRange(0, clip.durationMs)];
          for (final range in ranges) {
            blocks.add(at(range.startMs, range.endMs, _bar(track.color, selected)));
          }
        case TimelineTrack.subtitles:
          for (final word in words[clip.id] ?? const <Word>[]) {
            blocks.add(at(word.startMs, max(word.endMs, word.startMs + 60),
                _bar(track.color, selected)));
          }
        case TimelineTrack.music:
        case TimelineTrack.sfx:
        case TimelineTrack.effects:
          break;
      }
      offset += clip.durationMs;
    }
    return blocks;
  }
}

/// Кнопка з випадним списком; без пунктів вона неактивна.
class _Menu extends StatelessWidget {
  const _Menu({
    required this.label,
    required this.icon,
    required this.tooltip,
    required this.items,
  });

  final String label;
  final IconData icon;
  final String tooltip;
  final List<(String, VoidCallback)> items;

  @override
  Widget build(BuildContext context) => MenuAnchor(
        menuChildren: [
          for (final (text, action) in items)
            MenuItemButton(onPressed: action, child: Text(text)),
        ],
        builder: (context, menu, _) => Tooltip(
          message: tooltip,
          child: TextButton.icon(
            onPressed: items.isEmpty ? null : () => menu.isOpen ? menu.close() : menu.open(),
            icon: Icon(icon, size: 16),
            label: Text(label),
          ),
        ),
      );
}

class _Ruler extends StatelessWidget {
  const _Ruler({required this.totalMs, required this.pxPerMs});

  final int totalMs;
  final double pxPerMs;

  @override
  Widget build(BuildContext context) {
    // Крок шкали такий, щоб між позначками було не менше ~70 px.
    const steps = [1, 2, 5, 10, 15, 30, 60, 120, 300];
    final stepS = steps.firstWhere((s) => s * 1000 * pxPerMs >= 70, orElse: () => 600);
    return Stack(
      children: [
        for (var s = 0; s * 1000 < totalMs; s += stepS)
          Positioned(
            left: s * 1000 * pxPerMs,
            top: 0,
            bottom: 0,
            child: Container(
              padding: const EdgeInsets.only(left: 4),
              alignment: Alignment.centerLeft,
              decoration: const BoxDecoration(
                border: Border(left: BorderSide(color: AppColors.border)),
              ),
              child: Text(
                formatDuration(Duration(seconds: s)),
                style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
              ),
            ),
          ),
      ],
    );
  }
}
