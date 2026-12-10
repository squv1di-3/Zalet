import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:zalet/features/create/teleprompter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zalet/app.dart';
import 'package:zalet/features/montage/video_view.dart';
import 'package:zalet/models/app_settings.dart';
import 'package:zalet/models/catalog.dart';
import 'package:zalet/models/edit_plan.dart';
import 'package:zalet/models/project.dart';
import 'package:zalet/models/publication.dart';
import 'package:zalet/state/publish_controller.dart';
import 'package:zalet/models/script.dart';
import 'package:zalet/models/transcript.dart';
import 'package:zalet/features/montage/player_state.dart';
import 'package:zalet/services/tool_check.dart';
import 'package:zalet/services/renderer.dart';
import 'package:zalet/state/cover_controller.dart';
import 'package:zalet/models/reminder.dart';
import 'package:zalet/state/create_controller.dart';
import 'package:zalet/state/reminder_controller.dart';
import 'package:zalet/state/long_cut_controller.dart';
import 'package:zalet/state/plan_controller.dart';
import 'package:zalet/state/render_controller.dart';
import 'package:zalet/state/project_controller.dart';
import 'package:zalet/state/providers.dart';
import 'package:zalet/theme/app_colors.dart';

class FakeSettings extends SettingsNotifier {
  @override
  Future<AppSettings> build() async =>
      const AppSettings().withTool(Tool.claude, r'C:\claude.exe').withProjectsDir(r'D:\P');
}

/// Відкритий проєкт без файлової системи.
class FakeProject extends ProjectController {
  FakeProject(this.session);

  final ProjectSession? session;

  @override
  ProjectSession? build() => session;

  @override
  Future<void> restoreLast() async {}

  @override
  void select(String clipId) => state = state?.copyWith(selectedClipId: clipId);

  @override
  void setCutPauses(bool value) =>
      state = state?.copyWith(project: state!.project.copyWith(cutPauses: value));
}

const demoTranscript = Transcript(language: 'uk', words: [
  Word('Привіт,', 900, 1300, 0.9),
  Word('друзі.', 1400, 1900, 0.2),
  Word('Кава', 2500, 3100, 0.95),
]);

final demoSession = ProjectSession(
  dir: r'D:\P\demo',
  project: Project(
    id: 'p1',
    name: 'Кава вдома',
    createdAt: DateTime(2026, 12, 10),
    updatedAt: DateTime(2026, 12, 10, 14, 32),
    clips: const [
      Clip(id: 'a', sourcePath: r'D:\raw\a.mp4', name: 'Дубль 1', durationMs: 12000,
          width: 1080, height: 1920, fps: 30, hasAudio: true, proxyState: ProxyState.ready,
          proxyPath: 'proxy/a.mp4', analysisState: AnalysisState.ready,
          transcriptPath: 'transcripts/a.json', wordCount: 3,
          silences: [TimeRange(0, 900), TimeRange(5000, 7000)]),
      Clip(id: 'b', sourcePath: r'D:\raw\b.mp4', name: 'Дубль 2', durationMs: 8000,
          width: 1080, height: 1920, proxyState: ProxyState.working),
      Clip(id: 'c', sourcePath: r'D:\raw\c.mp4', name: 'Зламаний', proxyState: ProxyState.failed,
          error: 'У файлі немає відео'),
    ],
  ),
  selectedClipId: 'a',
  progress: const {'b': 0.45},
  recovered: true,
  savedAt: DateTime(2026, 12, 10, 14, 32, 5),
);

/// Виклики повного екрана з телесуфлера.
final fullScreen = <bool>[];

/// Публікація без диска.
class FakePublication extends PublicationController {
  @override
  Future<Publication> build() async => const Publication(
    captions: {
      CaptionStyle.funny: {PublishPlatform.tiktok: 'смішний опис'},
      CaptionStyle.short: {PublishPlatform.tiktok: 'коротко'},
    },
    hashtags: ['#кава'],
  );

  @override
  Future<void> flush() async {}
}

/// Нагадування без диска.
class FakeReminders extends ReminderController {
  @override
  Future<List<Reminder>> build() async => const [];
}

/// Обкладинка без ffmpeg.
class FakeCover extends CoverController {
  @override
  Future<void> loadFrame(int ms) async {}
}

/// Банк ідей без диска.
class FakeIdeas extends IdeaController {
  @override
  Future<IdeaBank> build() async => const IdeaBank();
}

Widget app({
  bool allOk = false,
  ProjectSession? session,
  List<ProjectSummary> projects = const [],
  Transcript transcript = demoTranscript,
  PlanSource? plan,
  RenderJournal? resumable,
}) =>
    ProviderScope(
      overrides: [
        settingsProvider.overrideWith(FakeSettings.new),
        toolStatusProvider.overrideWith((ref) async => {
              for (final tool in Tool.values)
                tool: allOk || tool == Tool.claude
                    ? const ToolStatus(true, 'працює')
                    : const ToolStatus(false, 'Файл не знайдено'),
            }),
        projectListProvider.overrideWith((ref) async => projects),
        projectControllerProvider.overrideWith(() => FakeProject(session)),
        ideaControllerProvider.overrideWith(FakeIdeas.new),
        publicationProvider.overrideWith(FakePublication.new),
        coverProvider.overrideWith(FakeCover.new),
        reminderProvider.overrideWith(FakeReminders.new),
        longCutListProvider.overrideWith((ref) async => const []),
        fullScreenProvider.overrideWithValue((on) async => fullScreen.add(on)),
        transcriptProvider.overrideWith((ref, path) async => transcript),
        planSourceProvider.overrideWith((ref, dir) async => plan),
        resumableRenderProvider.overrideWith((ref) async => resumable),
        catalogProvider.overrideWith(
            (ref) async => Catalog.parse(File('assets/catalog.json').readAsStringSync())),
        videoViewBuilderProvider.overrideWithValue(
            (path) => ColoredBox(color: Colors.black, child: Center(child: Text('video:$path')))),
      ],
      child: const ZaletApp(),
    );

void main() {
  setUp(() {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    binding.platformDispatcher.views.first
      ..physicalSize = const Size(1440, 900)
      ..devicePixelRatio = 1;
  });

  testWidgets('without a project shows the picker and missing tools', (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.text('ZALET'), findsOneWidget);
    expect(find.text('Новий проєкт'), findsOneWidget);
    expect(find.text('Ще жодного проєкту'), findsOneWidget);
    expect(find.textContaining('Бракує інструментів: ffmpeg'), findsOneWidget);
  });

  testWidgets('project list', (tester) async {
    await tester.pumpWidget(app(allOk: true, projects: [
      ProjectSummary(dir: r'D:\P\x', name: 'Ранкова кава', updatedAt: DateTime(2026, 12, 9, 8, 5),
          clipCount: 4),
    ]));
    await tester.pumpAndSettle();
    expect(find.textContaining('Бракує'), findsNothing);
    expect(find.text('Інструменти готові'), findsOneWidget);
    expect(find.text('Ранкова кава'), findsOneWidget);
    expect(find.textContaining('Кліпів: 4 · змінено 09.12.2026, 08:05'), findsOneWidget);
  });

  testWidgets('open project shows clips, statuses, player and timeline', (tester) async {
    await tester.pumpWidget(app(allOk: true, session: demoSession));
    await tester.pumpAndSettle();
    expect(find.text('Кава вдома'), findsOneWidget);
    expect(find.text('Кліпів: 3 · 0:20 · без пауз 0:17 · збережено о 14:32:05'), findsOneWidget);
    expect(find.textContaining('відновлено після аварійного'), findsOneWidget);
    expect(find.text('Готовий · слів: 3'), findsOneWidget);
    expect(find.text('Proxy 45%'), findsOneWidget);
    expect(find.text('Ще раз'), findsOneWidget);
    expect(find.text(r'video:D:\P\demo\proxy/a.mp4'), findsOneWidget);
    expect(find.text('Дубль 1 · proxy 540p'), findsOneWidget);
    // Назви кліпів є і в списку, і на доріжці «Відео».
    expect(find.text('Дубль 2'), findsNWidgets(2));

    // Текст вибраного кліпу.
    expect(find.text('Привіт,'), findsOneWidget);
    expect(find.textContaining('сумнівних: 1'), findsOneWidget);

    final container = ProviderScope.containerOf(tester.element(find.text('Привіт,')));
    await tester.tap(find.text('друзі.'));
    await tester.pump();
    final seek = container.read(seekRequestProvider)!;
    expect((seek.path, seek.ms), (r'D:\P\demo\proxy/a.mp4', 1400));

    container.read(playerPositionProvider.notifier).set(r'D:\P\demo\proxy/a.mp4', 2600);
    await tester.pump();
    final kava = tester.widget<Text>(find.text('Кава'));
    expect(kava.style!.color, AppColors.onLime); // слово, що звучить, підсвічене лаймом

    // Вкладка «План»: паузи й підказка, як зробити план. Паузи: 0–0,8 с і 5,1–6,9 с.
    await tester.tap(find.text('План'));
    await tester.pumpAndSettle();
    expect(find.text('Пауз: 2 · −2,6 с у цьому кліпі'), findsOneWidget);
    expect(find.textContaining('Плану ще немає'), findsOneWidget);
    expect(find.text('План з Claude'), findsOneWidget);
    expect(find.text('Зробити відео'), findsNothing); // без плану рендерити нічого

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.text('Паузи лишаються як є'), findsOneWidget);
    expect(find.textContaining('· без пауз'), findsNothing);

    await tester.tap(find.text('Дубль 2').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Дубль 2 · оригінал'), findsOneWidget);
  });

  testWidgets('plan from Claude: summary, dropped takes, effects, tempo', (tester) async {
    final plan = PlanSource(
      decisions: const EditDecisions(
        segments: [SourceRange('a', 900, 3100)],
        dropped: [SourceRange('a', 7000, 9000, 'повтор фрази')],
        effects: [SourceCue('punch_in', 'a', 1000)],
        notes: 'Лишив найкращий дубль.',
      ),
      tempo: Tempo.medium,
      createdAt: DateTime(2026, 12, 10, 15, 4),
      byClaude: true,
      model: 'claude-sonnet-5-5',
      clipIds: const ['a', 'b'],
    );
    await tester.pumpWidget(app(allOk: true, session: demoSession, plan: plan));
    await tester.pumpAndSettle();
    // Вкладка «План» праворуч і назва вигляду на таймлайні.
    expect(find.text('План'), findsNWidgets(2));
    await tester.tap(find.text('План').first);
    await tester.pumpAndSettle();

    expect(find.text('План від Claude'), findsOneWidget);
    expect(find.text('10.12 15:04 · темп «Середній» · claude-sonnet-5-5'), findsOneWidget);
    expect(find.text('Відео 0:02 із 0:20 · склейок 1 · ефектів 1'), findsOneWidget);
    expect(find.text('Лишив найкращий дубль.'), findsOneWidget);
    expect(find.text('повтор фрази'), findsOneWidget);
    expect(find.text('Різкий зум-акцент'), findsNWidgets(2)); // у списку й на таймлайні

    // Таймлайн: клік по шматку вибирає його й ставить курсор; з'являються правки.
    final remove = find.widgetWithText(TextButton, 'Прибрати');
    expect(tester.widget<TextButton>(remove).onPressed, isNull);
    expect(find.byKey(const ValueKey('playhead')), findsNothing);
    await tester.tapAt(tester.getTopLeft(find.byKey(const ValueKey('ruler'))) + const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('playhead')), findsOneWidget);
    expect(find.text('Музика: немає'), findsOneWidget);
    await tester.tap(find.text('Звук'));
    await tester.pumpAndSettle();
    expect(find.text('Дзвіночок'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Крупніше'));
    await tester.pumpAndSettle();
    expect(find.text('Новий план'), findsOneWidget);
    expect(find.text('Зробити відео'), findsOneWidget);
    await tester.tap(find.text('Новий план'));
    await tester.pumpAndSettle();
    expect(find.text('Новий план з Claude'), findsOneWidget);
    expect(find.text('Новий план без Claude'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5)); // закрити меню
    await tester.pumpAndSettle();    // Перемикач таймлайна повертає оригінали.
    await tester.tap(find.byIcon(Icons.swap_horiz));
    await tester.pumpAndSettle();
    expect(find.text('Кліпи'), findsWidgets);

    // Інший темп: паузи перебудовуються, а Claude радять спитати ще раз.
    final container = ProviderScope.containerOf(tester.element(find.text('План від Claude')));
    await tester.tap(find.text('Динамічний'));
    await tester.pumpAndSettle();
    expect(container.read(projectControllerProvider)!.project.minPauseMs, 300);
    expect(find.textContaining('Темп змінено після плану'), findsOneWidget);

    // Клік по викинутому дублю перемотує відео до нього.
    await tester.ensureVisible(find.text('повтор фрази'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('повтор фрази'));
    await tester.pump();
    expect(container.read(seekRequestProvider)!.ms, 7000);
  });

  testWidgets('unfinished render is offered to continue', (tester) async {
    await tester.pumpWidget(app(
      allOk: true,
      session: demoSession,
      plan: PlanSource(
        decisions: const EditDecisions(segments: [SourceRange('a', 900, 3100)]),
        tempo: Tempo.medium,
        createdAt: DateTime(2026, 12, 10),
        clipIds: const ['a'],
      ),
      resumable: RenderJournal(
        id: '1',
        planHash: 'h',
        output: r'D:\P\demo\export\Кава.mp4',
        parts: 5,
        createdAt: DateTime(2026, 12, 10),
        done: {0, 1},
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('готово частин 2 з 5'), findsOneWidget);
    expect(find.text('Продовжити'), findsOneWidget);
  });

  testWidgets('create screen: bank of ideas and the form', (tester) async {
    await tester.pumpWidget(app(allOk: true));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Створити'));
    await tester.pumpAndSettle();
    expect(find.text('Запишіть першу ідею'), findsOneWidget);

    await tester.tap(find.text('Записати ідею'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('idea-text')), 'Кіт-репортер');
    await tester.pumpAndSettle();
    await tester.tap(find.text('POV'));
    await tester.ensureVisible(find.text('Кухня')); // форма прокручується
    await tester.pumpAndSettle();
    await tester.tap(find.text('Кухня'));
    await tester.pumpAndSettle();
    expect(find.text('Кіт-репортер'), findsNWidgets(2)); // у банку й у полі
    expect(find.textContaining('POV · Абсурд'), findsOneWidget);
    final location = tester.widget<TextField>(find.byKey(const ValueKey('idea-location')));
    expect(location.controller!.text, 'Кухня');

    await tester.tap(find.byTooltip('Видалити ідею'));
    await tester.pumpAndSettle();
    expect(find.text('Видалити ідею?'), findsOneWidget);
    await tester.tap(find.text('Скасувати'));
    await tester.pumpAndSettle();
    expect(find.text('Ідей: 1'), findsOneWidget);
    // Панель сценарію поки порожня.
    expect(find.text('Згенерувати сценарій'), findsOneWidget);
    expect(find.text('Шаблон «POV»'), findsOneWidget);

    // Готовий сценарій: хуки, сцени, заклик.
    final container = ProviderScope.containerOf(tester.element(find.text('Згенерувати сценарій')));
    final id = container.read(ideaControllerProvider).value!.selectedId!;
    container.read(ideaControllerProvider.notifier).edit(
          id,
          (i) => i.copyWith(
            script: Script(
              title: 'Ексклюзив з кухні',
              hooks: const ['перший хук', 'другий хук', 'третій хук'],
              scenes: const [Scene(number: 1, startSec: 0, endSec: 2, action: 'КІТ: Пояснюй.')],
              cta: 'Підпишись',
              createdAt: DateTime(2026, 12, 11),
            ),
          ),
        );
    await tester.pumpAndSettle();
    expect(find.text('Ексклюзив з кухні'), findsOneWidget);
    expect(find.text('Сцена 1 · 0–2 с'), findsOneWidget);
    expect(find.text('CTA: Підпишись'), findsOneWidget);
    await tester.tap(find.text('другий хук'));
    await tester.pumpAndSettle();
    expect(container.read(ideaControllerProvider).value!.selected!.script!.hook, 1);
    // Шот-лист: галочка зберігається.
    await tester.tap(find.text('Шот-лист 0/1'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect(container.read(ideaControllerProvider).value!.selected!.script!.done, {1});
    expect(find.text('Шот-лист 1/1'), findsOneWidget);

    // Телесуфлер: пробіл — старт і пауза, стрілки — швидкість, Esc — вихід.
    await tester.tap(find.text('Телесуфлер'));
    await tester.pumpAndSettle();
    expect(find.text('другий хук'), findsOneWidget);
    expect(find.text('КІТ: Пояснюй.'), findsOneWidget);
    final scroll = tester.widget<SingleChildScrollView>(find.byType(SingleChildScrollView).last).controller!;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(find.text('Швидкість 70'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(scroll.offset, closeTo(70, 8));
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    final stopped = scroll.offset;
    await tester.pump(const Duration(seconds: 1));
    expect(scroll.offset, stopped);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.textContaining('Швидкість'), findsNothing);
    expect(fullScreen, [true, false]);

    expect(find.text('Змонтувати'), findsOneWidget);

    await tester.tap(find.text('Згенерувати заново'));
    await tester.pumpAndSettle();
    expect(find.text('Написати новий сценарій?'), findsOneWidget);
    await tester.tap(find.text('Лишити'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1)); // таймер збереження
  });

  testWidgets('create screen opens the long video cutter and returns', (tester) async {
    await tester.pumpWidget(app(allOk: true));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Створити'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Нарізати довге відео'));
    await tester.pumpAndSettle();
    expect(find.text('Вибрати відео'), findsOneWidget);
    await tester.tap(find.text('До ідей'));
    await tester.pumpAndSettle();
    expect(find.text('Банк ідей'), findsOneWidget);
  });

  testWidgets('publish screen: button in montage, captions and hashtags', (tester) async {
    await tester.pumpWidget(app(allOk: true, session: demoSession));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Опублікувати'));
    await tester.pumpAndSettle();
    expect(find.text('Згенерувати ще'), findsOneWidget);
    expect(find.text('смішний опис'), findsOneWidget);
    expect(find.text('#кава'), findsOneWidget);

    await tester.tap(find.text('Короткий'));
    await tester.pumpAndSettle();
    expect(find.text('коротко'), findsOneWidget);
    expect(find.text('смішний опис'), findsNothing);

    await tester.enterText(find.byKey(const ValueKey('hashtag-input')), 'ранок #Кава');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('#ранок'), findsOneWidget);
    expect(find.text('#кава'), findsOneWidget);
    await tester.tap(find.byTooltip('Видалити').first);
    await tester.pumpAndSettle();
    expect(find.text('#кава'), findsNothing);

    // Вкладка обкладинки: текст редагується, розташування перемикається.
    await tester.tap(find.text('Обкладинка'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Придумати тексти'), findsOneWidget);
    expect(find.text('Кадр з відео'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('cover-text')), 'ДЕ КАВА?');
    await tester.pump();
    await tester.tap(find.text('Знизу'));
    await tester.pump();
    expect(find.text('Згенерувати ще'), findsOneWidget);

    // Вкладка обробки: усе вимкнене, крім тизера.
    await tester.tap(find.text('Обробка'));
    await tester.pump();
    final switches = tester.widgetList<SwitchListTile>(find.byType(SwitchListTile)).toList();
    // Мат, розмиття, водяний знак — вимкнені; тизер увімкнений.
    expect([for (final s in switches) s.value], [false, false, false, true]);

    // Вкладка перевірки: попередження нічого не блокують; зони відкриваються.
    await tester.tap(find.text('Перевірка'));
    await tester.pump();
    expect(
      find.text('Це лише попередження: можна виправити або все одно викласти'),
      findsOneWidget,
    );
    await tester.tap(find.text('Зони'));
    await tester.pumpAndSettle();
    expect(find.text('TikTok: опис унизу'), findsOneWidget);
    await tester.tap(find.text('Готово'));
    await tester.pumpAndSettle();

    // Вкладка експорту: платформи й «Запланувати».
    await tester.tap(find.text('Експорт'));
    await tester.pump();
    expect(find.text('Експортувати'), findsOneWidget);
    expect(find.text('YouTube Shorts'), findsOneWidget);
    await tester.tap(find.text('Запланувати'));
    await tester.pump();
    expect(find.textContaining('поки програма відкрита'), findsOneWidget);

    await tester.tap(find.text('До монтажу'));
    await tester.pumpAndSettle();
    expect(find.text('Опублікувати'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1)); // таймер збереження
  });

  testWidgets('menu opens stubs and settings', (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    await tester.tap(find.text('Аналітика'));
    await tester.pumpAndSettle();
    expect(find.textContaining('з’явиться пізніше'), findsOneWidget);

    await tester.tap(find.text('Перейти до монтажу'));
    await tester.pumpAndSettle();
    expect(find.text('Новий проєкт'), findsOneWidget);

    await tester.tap(find.text('Відкрити налаштування'));
    await tester.pumpAndSettle();
    expect(find.text('Claude CLI'), findsOneWidget);
    expect(find.text(r'C:\claude.exe'), findsOneWidget);
    expect(find.text('Працює'), findsOneWidget);
    expect(find.text('Не працює'), findsNWidgets(Tool.values.length - 1));
  });
}
