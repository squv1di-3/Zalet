import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import '../../models/script.dart';
import '../../theme/app_colors.dart';

/// Вмикає й вимикає повний екран вікна. У тестах підміняється.
final fullScreenProvider = Provider<Future<void> Function(bool on)>(
  (ref) => (on) async {
    try {
      await windowManager.setFullScreen(on);
    } on MissingPluginException {
      // без плагіна телесуфлер просто займає все вікно
    }
  },
);

/// Швидкість (пікселів за секунду) і розмір шрифту пам'ятаються до закриття програми.
class PrompterSettings {
  const PrompterSettings({this.speed = 60, this.fontSize = 48});

  final int speed;
  final double fontSize;

  static const minSpeed = 10, maxSpeed = 250, speedStep = 10;
  static const minFont = 28.0, maxFont = 96.0, fontStep = 4.0;
}

class PrompterNotifier extends Notifier<PrompterSettings> {
  @override
  PrompterSettings build() => const PrompterSettings();

  void faster(int steps) => state = PrompterSettings(
    speed: (state.speed + steps * PrompterSettings.speedStep).clamp(
      PrompterSettings.minSpeed,
      PrompterSettings.maxSpeed,
    ),
    fontSize: state.fontSize,
  );

  void bigger(int steps) => state = PrompterSettings(
    speed: state.speed,
    fontSize: (state.fontSize + steps * PrompterSettings.fontStep).clamp(
      PrompterSettings.minFont,
      PrompterSettings.maxFont,
    ),
  );
}

final prompterProvider = NotifierProvider<PrompterNotifier, PrompterSettings>(PrompterNotifier.new);

/// Репліка має вигляд «ХТО: слова»; усе інше в дії — ремарки.
final _replica = RegExp(r'^\s*[A-ZА-ЯІЇЄҐ][A-ZА-ЯІЇЄҐ0-9 ’\x27-]{0,30}(\([^)]*\))?\s*:');

/// Повноекранний текст сценарію, що прокручується сам.
class Teleprompter extends ConsumerStatefulWidget {
  const Teleprompter({super.key, required this.script});

  final Script script;

  static Future<void> open(BuildContext context, Script script) => Navigator.of(
    context,
    rootNavigator: true,
  ).push(MaterialPageRoute(fullscreenDialog: true, builder: (_) => Teleprompter(script: script)));

  @override
  ConsumerState<Teleprompter> createState() => _TeleprompterState();
}

class _TeleprompterState extends ConsumerState<Teleprompter> with SingleTickerProviderStateMixin {
  final _scroll = ScrollController();
  late final Ticker _ticker = createTicker(_tick);
  late final Future<void> Function(bool) _fullScreen = ref.read(fullScreenProvider);
  Duration _last = Duration.zero;

  @override
  void initState() {
    super.initState();
    _fullScreen(true);
  }

  @override
  void dispose() {
    _fullScreen(false);
    _ticker.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _tick(Duration elapsed) {
    final dt = (elapsed - _last).inMicroseconds / Duration.microsecondsPerSecond;
    _last = elapsed;
    if (!_scroll.hasClients) return;
    final end = _scroll.position.maxScrollExtent;
    final next = _scroll.offset + ref.read(prompterProvider).speed * dt;
    _scroll.jumpTo(next.clamp(0, end));
    if (next >= end) _pause();
  }

  void _pause() => setState(_ticker.stop);

  void _toggle() {
    if (_ticker.isActive) return _pause();
    setState(() {
      _last = Duration.zero;
      _ticker.start();
    });
  }

  void _restart() {
    _pause();
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _close() => Navigator.of(context).pop();

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final settings = ref.read(prompterProvider.notifier);
    switch (event.logicalKey) {
      case LogicalKeyboardKey.space:
        if (event is KeyDownEvent) _toggle();
      case LogicalKeyboardKey.arrowUp:
        settings.faster(1);
      case LogicalKeyboardKey.arrowDown:
        settings.faster(-1);
      case LogicalKeyboardKey.arrowRight:
        settings.bigger(1);
      case LogicalKeyboardKey.arrowLeft:
        settings.bigger(-1);
      case LogicalKeyboardKey.home:
        _restart();
      case LogicalKeyboardKey.escape:
        _close();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(prompterProvider);
    final control = ref.read(prompterProvider.notifier);
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        autofocus: true,
        onKeyEvent: _key,
        child: Column(
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) => GestureDetector(
                  onTap: _toggle,
                  child: SingleChildScrollView(
                    controller: _scroll,
                    // Перший рядок стартує на третині екрана, ближче до камери.
                    padding: EdgeInsets.fromLTRB(48, box.maxHeight * 0.3, 48, box.maxHeight * 0.7),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 900),
                        child: _Text(script: widget.script, size: settings.fontSize),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // Кнопки не забирають фокус, щоб пробіл завжди був паузою.
            ExcludeFocus(
              child: Container(
                color: AppColors.panel,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: _toggle,
                      icon: Icon(_ticker.isActive ? Icons.pause : Icons.play_arrow, size: 18),
                      label: Text(_ticker.isActive ? 'Пауза' : 'Старт'),
                    ),
                    TextButton(onPressed: _restart, child: const Text('Спочатку')),
                    IconButton(
                      tooltip: 'Повільніше (↓)',
                      onPressed: () => control.faster(-1),
                      icon: const Icon(Icons.remove),
                    ),
                    Text('Швидкість ${settings.speed}'),
                    IconButton(
                      tooltip: 'Швидше (↑)',
                      onPressed: () => control.faster(1),
                      icon: const Icon(Icons.add),
                    ),
                    IconButton(
                      tooltip: 'Менший шрифт (←)',
                      onPressed: () => control.bigger(-1),
                      icon: const Icon(Icons.text_decrease),
                    ),
                    IconButton(
                      tooltip: 'Більший шрифт (→)',
                      onPressed: () => control.bigger(1),
                      icon: const Icon(Icons.text_increase),
                    ),
                    TextButton(onPressed: _close, child: const Text('Закрити (Esc)')),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Text extends StatelessWidget {
  const _Text({required this.script, required this.size});

  final Script script;
  final double size;

  @override
  Widget build(BuildContext context) {
    final spoken = TextStyle(fontSize: size, height: 1.35, color: Colors.white);
    final direction = TextStyle(fontSize: size * 0.55, height: 1.4, color: AppColors.textMuted);
    Widget line(String text, TextStyle style) => Padding(
      padding: EdgeInsets.only(bottom: size * 0.3),
      child: Text(text, textAlign: TextAlign.center, style: style),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (script.chosenHook != null)
          line(script.chosenHook!, spoken.copyWith(color: AppColors.lime)),
        for (final scene in script.scenes) ...[
          SizedBox(height: size * 0.6),
          line('Сцена ${scene.number}', direction.copyWith(color: AppColors.violet)),
          for (final text in scene.action.split('\n'))
            if (text.trim().isNotEmpty)
              line(text.trim(), _replica.hasMatch(text) ? spoken : direction),
        ],
        if (script.cta.isNotEmpty) ...[
          SizedBox(height: size * 0.6),
          line(script.cta, spoken.copyWith(color: AppColors.lime)),
        ],
      ],
    );
  }
}
