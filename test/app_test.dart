import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zalet/app.dart';
import 'package:zalet/models/app_settings.dart';
import 'package:zalet/services/tool_check.dart';
import 'package:zalet/state/providers.dart';

class FakeSettings extends SettingsNotifier {
  @override
  Future<AppSettings> build() async =>
      const AppSettings().withTool(Tool.claude, r'C:\claude.exe').withProjectsDir(r'D:\P');
}

Widget app({bool allOk = false}) => ProviderScope(
      overrides: [
        settingsProvider.overrideWith(FakeSettings.new),
        toolStatusProvider.overrideWith((ref) async => {
              for (final tool in Tool.values)
                tool: allOk || tool == Tool.claude
                    ? const ToolStatus(true, 'працює')
                    : const ToolStatus(false, 'Файл не знайдено'),
            }),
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

  testWidgets('opens on montage and warns about missing tools', (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.text('ZALET'), findsOneWidget);
    expect(find.textContaining('Сирі кліпи'), findsOneWidget);
    expect(find.textContaining('Бракує інструментів: ffmpeg'), findsOneWidget);
    expect(find.text('Субтитри'), findsOneWidget);
    expect(find.text('Звук. ефекти'), findsOneWidget);
  });

  testWidgets('no warning when everything works', (tester) async {
    await tester.pumpWidget(app(allOk: true));
    await tester.pumpAndSettle();
    expect(find.textContaining('Бракує'), findsNothing);
    expect(find.text('Інструменти готові'), findsOneWidget);
  });

  testWidgets('menu opens stubs and settings', (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    await tester.tap(find.text('Аналітика'));
    await tester.pumpAndSettle();
    expect(find.textContaining('з’явиться пізніше'), findsOneWidget);

    await tester.tap(find.text('Перейти до монтажу'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Сирі кліпи'), findsOneWidget);

    await tester.tap(find.text('Відкрити налаштування'));
    await tester.pumpAndSettle();
    expect(find.text('Claude CLI'), findsOneWidget);
    expect(find.text(r'C:\claude.exe'), findsOneWidget);
    expect(find.text('Працює'), findsOneWidget);
    expect(find.text('Не працює'), findsNWidgets(Tool.values.length - 1));
  });
}
