import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zalet/app.dart';
import 'package:zalet/features/montage/video_view.dart';
import 'package:zalet/models/app_settings.dart';
import 'package:zalet/models/project.dart';
import 'package:zalet/services/tool_check.dart';
import 'package:zalet/state/project_controller.dart';
import 'package:zalet/state/providers.dart';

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
}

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
          proxyPath: 'proxy/a.mp4'),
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

Widget app({bool allOk = false, ProjectSession? session, List<ProjectSummary> projects = const []}) =>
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
    expect(find.textContaining('Кліпів: 3 · 0:20 · збережено о 14:32:05'), findsOneWidget);
    expect(find.textContaining('відновлено після аварійного'), findsOneWidget);
    expect(find.text('Готовий до монтажу'), findsOneWidget);
    expect(find.text('Proxy 45%'), findsOneWidget);
    expect(find.text('Ще раз'), findsOneWidget);
    expect(find.text(r'video:D:\P\demo\proxy/a.mp4'), findsOneWidget);
    expect(find.text('Дубль 1 · proxy 540p'), findsOneWidget);
    // Назви кліпів є і в списку, і на доріжці «Відео».
    expect(find.text('Дубль 2'), findsNWidgets(2));

    await tester.tap(find.text('Дубль 2').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Дубль 2 · оригінал'), findsOneWidget);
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
