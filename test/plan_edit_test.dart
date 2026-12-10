import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zalet/models/catalog.dart';
import 'package:zalet/models/edit_plan.dart';
import 'package:zalet/services/edit_prompt.dart';
import 'package:zalet/services/plan_edit.dart';
import 'package:zalet/services/render_graph.dart';

const decisions = EditDecisions(
  segments: [SourceRange('a', 0, 10000), SourceRange('b', 0, 3000)],
  effects: [SourceCue('punch_in', 'a', 1000), SourceCue('flash', 'a', 2000)],
  sfx: [SourceCue('sfx_pop', 'a', 500)],
  notes: 'нотатка',
);

void main() {
  test('removing a piece cuts it out of the ranges and records it', () {
    const piece = PlanSegment(clipId: 'a', sourceStartMs: 4000, sourceEndMs: 6000, outStartMs: 0);
    final d = removeSegment(decisions, piece);
    expect(d.segments.map((s) => s.toString()), ['a[0–4000]', 'a[6000–10000]', 'b[0–3000]']);
    expect(d.dropped.single.reason, 'Прибрано вручну');
    expect((d.notes, d.effects.length), ('нотатка', 2));
    // Дрібні залишки по краях не лишаються.
    const almostAll =
        PlanSegment(clipId: 'b', sourceStartMs: 100, sourceEndMs: 2900, outStartMs: 0);
    expect(removeSegment(decisions, almostAll).segments.map((s) => s.clipId), ['a']);
  });

  test('cues and music', () {
    expect(removeEffect(decisions, 0).effects.single.id, 'flash');
    expect(removeSfx(decisions, 0).sfx, isEmpty);
    expect(addSfx(decisions, const SourceCue('sfx_boom', 'b', 100)).sfx, hasLength(2));
    final withMusic = setMusic(decisions, 'music_calm');
    expect(withMusic.music, 'music_calm');
    expect(EditDecisions.fromJson(withMusic.toJson()).music, 'music_calm');
    expect(setMusic(withMusic, null).music, isNull);
    expect(EditDecisions.fromJson(decisions.toJson()).music, isNull);
  });

  test('moments map between the original and the final video', () {
    final plan = EditPlan(
      source: PlanSource(decisions: decisions, tempo: Tempo.medium, createdAt: DateTime(2026)),
      segments: const [
        PlanSegment(clipId: 'a', sourceStartMs: 1000, sourceEndMs: 2000, outStartMs: 0),
        PlanSegment(clipId: 'b', sourceStartMs: 0, sourceEndMs: 500, outStartMs: 1000),
      ],
      subtitles: const [],
    );
    expect(sourceMoment(plan, 400), (clipId: 'a', ms: 1400));
    expect(sourceMoment(plan, 1200), (clipId: 'b', ms: 200));
    expect(sourceMoment(plan, 9000), isNull);
    expect(outputMoment(plan, 'b', 200), 1200);
    expect(outputMoment(plan, 'a', 100), isNull);
  });

  test('mix: music is ducked under the voice, sounds are placed on time', () {
    const music = MixSound('sounds/calm.m4a');
    const sfx = [MixSound('sounds/pop.wav', 1500)];
    final graph = mixGraph(durationMs: 8000, music: music, sfx: sfx);
    expect(graph, contains('asplit=2[voice][key]'));
    expect(graph, contains('atrim=duration=8.000'));
    expect(graph, contains('afade=t=out:st=7.000:d=1.000'));
    expect(graph, contains('[bg][key]sidechaincompress'));
    expect(graph, contains('[2:a]'));
    expect(graph, contains('adelay=1500:all=1[s0]'));
    expect(graph, contains('[voice][ducked][s0]amix=inputs=3:duration=first:normalize=0'));

    final onlySfx = mixGraph(durationMs: 8000, sfx: sfx);
    expect(onlySfx, isNot(contains('sidechaincompress')));
    expect(onlySfx, contains('[1:a]'));

    final args = concatArgs(
        listFile: 'concat.txt', output: 'x.part', graphFile: 'mix.graph', music: music, sfx: sfx);
    expect(
        args,
        containsAllInOrder([
          '-i', 'concat.txt', '-stream_loop', '-1', '-i', 'sounds/calm.m4a', //
          '-i', 'sounds/pop.wav', '-/filter_complex', 'mix.graph', '-map', '0:v', '-map', '[a]',
          '-c:v', 'copy',
        ]));
  });

  test('bundled catalog: every sound file exists and Claude sees the lists', () {
    final catalog = Catalog.parse(File('assets/catalog.json').readAsStringSync());
    final files = [...catalog.of(AssetType.sfx), ...catalog.of(AssetType.music)];
    expect(catalog.of(AssetType.sfx), hasLength(6));
    expect(catalog.of(AssetType.music), hasLength(3));
    for (final item in files) {
      expect(File('assets/${item.path}').existsSync(), isTrue, reason: item.id);
    }
    final schema = editSchema(
        clipIds: ['a'], effectIds: ['flash'], sfxIds: ['sfx_pop'], musicIds: ['music_calm']);
    final music = (schema['properties'] as Map)['music'] as Map;
    expect(music['enum'], ['', 'music_calm']);
    expect(schema['required'], contains('music'));
  });
}
