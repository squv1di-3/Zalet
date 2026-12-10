import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zalet/models/catalog.dart';
import 'package:zalet/models/edit_plan.dart';
import 'package:zalet/models/project.dart';
import 'package:zalet/models/transcript.dart';
import 'package:zalet/services/edit_prompt.dart';
import 'package:zalet/services/plan_builder.dart';

import 'fakes.dart';

final catalog = Catalog.parse(File('assets/catalog.json').readAsStringSync());

final clipA = Clip(
  id: 'a',
  sourcePath: 'a.mp4',
  name: 'Дубль 1',
  durationMs: 12480,
  hasAudio: true,
  analysisState: AnalysisState.ready,
  silences: parseSilences(silenceLog, 12480),
);
const clipB = Clip(id: 'b', sourcePath: 'b.mp4', name: 'Перебивка', durationMs: 8000);

const words = Transcript(language: 'uk', words: [
  Word('Привіт,', 900, 1300),
  Word('друзі.', 1400, 1900),
  Word('Сьогодні', 2500, 3100),
  Word('кава', 3200, 4200),
  Word('Дубль', 7100, 7600, 0.2),
  Word('кова', 7700, 8300),
  Word('вдома.', 8400, 9000),
]);

Project project({bool cut = true, Tempo tempo = Tempo.medium}) => Project.create('Тест')
    .copyWith(clips: [clipA, clipB], cutPauses: cut, tempo: tempo, minPauseMs: tempo.minPauseMs);

PlanSource source(EditDecisions d, {Tempo tempo = Tempo.medium, bool claude = true}) =>
    PlanSource(
        decisions: d,
        tempo: tempo,
        createdAt: DateTime(2026, 12, 10),
        byClaude: claude,
        clipIds: const ['a', 'b']);

const decisions = EditDecisions(
  segments: [
    SourceRange('a', 950, 4000), // початок і кінець посеред слів
    SourceRange('a', 7150, 9000),
    SourceRange('zzz', 0, 1000),
  ],
  dropped: [SourceRange('a', 4300, 6900, 'довга пауза')],
  fixes: [WordFix('a', 5, 'каву'), WordFix('a', 99, 'х')],
  effects: [
    SourceCue('punch_in', 'a', 3000),
    SourceCue('zoom_in', 'a', 5000), // у вирізаній паузі
    SourceCue('laser', 'a', 1000),
  ],
  notes: 'Лишив другий дубль.',
);

EditPlan build(EditDecisions d, {Project? p}) => buildPlan(
      project: p ?? project(),
      source: source(d),
      transcripts: {'a': words},
      catalog: catalog,
    );

void main() {
  test('segments snap to word edges, keep a margin and lose the pauses', () {
    final plan = build(decisions);
    expect(
      plan.segments.map((s) => (s.clipId, s.sourceStartMs, s.sourceEndMs, s.outStartMs)),
      [('a', 800, 4300, 0), ('a', 7000, 9100, 3500)],
    );
    expect(plan.durationMs, 5600);
  });

  test('subtitles move to the final timeline and break into short lines', () {
    final plan = build(decisions);
    expect(
      plan.subtitles.map((w) => (w.text, w.startMs, w.endMs, w.lineBreakAfter)),
      [
        ('Привіт,', 100, 500, false),
        ('друзі.', 600, 1100, true), // кінець речення
        ('Сьогодні', 1700, 2300, false),
        ('кава', 2400, 3400, true), // кінець шматка
        ('Дубль', 3600, 4100, false),
        ('каву', 4200, 4800, false), // виправлено Claude
        ('вдома.', 4900, 5500, true),
      ],
    );
  });

  test('effects land on the final timeline; bad answers become warnings', () {
    final plan = build(decisions);
    expect(plan.effects.map((e) => (e.id, e.atMs, e.durationMs)), [('punch_in', 2200, 500)]);
    expect(plan.dropped.single.reason, 'довга пауза');
    expect(plan.warnings, hasLength(4));
    expect(plan.warnings.join('\n'), allOf(contains('«zzz»'), contains('№99'),
        contains('вирізано'), contains('«laser»')));
  });

  test('without pause cutting the takes stay whole', () {
    final plan = build(decisions, p: project(cut: false));
    expect(plan.segments.map((s) => (s.sourceStartMs, s.sourceEndMs)), [(800, 4300), (7000, 9100)]);
  });

  test('nothing usable is an error, not an empty video', () {
    expect(() => build(const EditDecisions(segments: [SourceRange('zzz', 0, 5000)])),
        throwsA(isA<PlanException>()));
  });

  test('plan without Claude glues all clips and cuts pauses', () {
    final plan = build(autoDecisions(project()));
    expect(plan.segments.map((s) => (s.clipId, s.sourceStartMs, s.sourceEndMs)),
        [('a', 720, 4300), ('a', 6900, 12000), ('b', 0, 8000)]);
  });

  test('tempo changes pauses and subtitle lines', () {
    final p = project(tempo: Tempo.dynamic);
    final plan = buildPlan(
        project: p,
        source: source(decisions, tempo: Tempo.dynamic),
        transcripts: {'a': words},
        catalog: catalog);
    expect(plan.subtitles.where((w) => w.lineBreakAfter), hasLength(4));
    expect(plan.segments.first.sourceStartMs, 840); // запас 60 мс замість 100
  });

  test('notices: new clips and changed tempo', () {
    final p = project(tempo: Tempo.calm).copyWith(clips: [
      clipA,
      clipB,
      const Clip(id: 'c', sourcePath: 'c.mp4', name: 'c', durationMs: 1000),
    ]);
    final notices = planNotices(source(decisions), p);
    expect(notices, hasLength(2));
    expect(notices.last, contains('«Середній»'));
    expect(planNotices(source(decisions, claude: false), project(tempo: Tempo.calm)), isEmpty);
  });

  test('prompt carries only text: phrases with word numbers and doubtful marks', () {
    final prompt = buildEditPrompt(
        project: project(), transcripts: {'a': words}, catalog: catalog);
    expect(prompt, contains('### Кліп a «Дубль 1», 12.48 с'));
    expect(prompt, contains('w0–w1 [0.90–1.90] Привіт, друзі.'));
    expect(prompt, contains('w2–w3 [2.50–4.20] Сьогодні кава'));
    expect(prompt, contains('w4–w6 [7.10–9.00] Дубль(?) кова вдома.'));
    expect(prompt, contains('(без звуку'));
    expect(prompt, contains('- punch_in — Різкий зум-акцент'));
    expect(prompt, contains('Темп: Середній'));
    expect(prompt, isNot(contains('a.mp4'))); // шляхи до файлів Claude не потрібні
  });

  test('schema allows only real clips and catalog ids', () {
    final schema = editSchema(clipIds: ['a', 'b'], effectIds: ['zoom_in'], sfxIds: []);
    final props = schema['properties'] as Map;
    final seg = ((props['segments'] as Map)['items'] as Map)['properties'] as Map;
    expect((seg['clip_id'] as Map)['enum'], ['a', 'b']);
    final fx = ((props['effects'] as Map)['items'] as Map)['properties'] as Map;
    expect((fx['id'] as Map)['enum'], ['zoom_in']);
    expect(props['sfx'], {'type': 'array', 'maxItems': 0});
  });

  test('catalog parses and skips broken entries', () {
    expect(catalog.of(AssetType.effect).map((i) => i.id),
        containsAll(['zoom_in', 'punch_in', 'shake', 'flash']));
    expect(catalog.byId('punch_in')!.durationMs, 500);
    final c = Catalog.parse('{"items": [{"id": "x", "type": "laser"}, {"type": "sfx"}, '
        '{"id": "boom", "type": "sfx", "path": "sfx/boom.wav"}]}');
    expect(c.items.map((i) => i.id), ['boom']);
  });
}
