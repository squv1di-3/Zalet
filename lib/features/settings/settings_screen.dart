import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/app_settings.dart';
import '../../models/publication.dart';
import '../../services/tool_check.dart';
import '../../state/providers.dart';
import '../../theme/app_colors.dart';
import '../../widgets/panel.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final statuses = ref.watch(toolStatusProvider);

    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: 'Налаштування',
            subtitle: 'Програми, з якими працює ZALET. Перевіряються при кожному запуску.',
            trailing: OutlinedButton.icon(
              onPressed: statuses.isLoading ? null : () => ref.invalidate(toolStatusProvider),
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('Перевірити ще раз'),
            ),
          ),
          const SizedBox(height: 20),
          Expanded(
            child: settings.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) =>
                  Center(child: Text('Не вдалося прочитати налаштування: $error')),
              data: (settings) => ListView(
                children: [
                  for (final tool in Tool.values)
                    _ToolRow(
                      tool: tool,
                      path: settings.path(tool),
                      status: statuses.isLoading ? null : statuses.value?[tool],
                    ),
                  _ProjectsDirRow(dir: settings.projectsDir),
                  const SizedBox(height: 12),
                  _HashtagsRow(tags: settings.hashtags),
                  const SizedBox(height: 12),
                  _PythonRow(path: settings.python),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Показує помилку збереження замість того, щоб мовчки її проковтнути.
Future<void> _guard(BuildContext context, Future<void> Function() action) async {
  try {
    await action();
  } on Exception catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Не вдалося зберегти: $e')));
    }
  }
}

class _ToolRow extends ConsumerWidget {
  const _ToolRow({required this.tool, required this.path, required this.status});

  final Tool tool;
  final String path;

  /// null, поки триває перевірка.
  final ToolStatus? status;

  Future<void> _browse(BuildContext context, WidgetRef ref) async {
    final file = await FilePicker.pickFile(
      dialogTitle: tool.label,
      type: FileType.custom,
      allowedExtensions: [tool.isExecutable ? 'exe' : 'bin'],
    );
    final picked = file?.path;
    if (picked == null || !context.mounted) return;
    await _guard(context, () => ref.read(settingsProvider.notifier).setTool(tool, picked));
  }

  Future<void> _detect(BuildContext context, WidgetRef ref) async {
    String? found;
    await _guard(context, () async {
      found = await ref.read(settingsProvider.notifier).detect(tool);
    });
    if (found == null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Не знайшов ${tool.label}. Вкажіть шлях вручну або кнопкою «Огляд».'),
      ));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = this.status;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(tool.label, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(width: 10),
                _StatusChip(status),
              ],
            ),
            const SizedBox(height: 4),
            Text(tool.description, style: const TextStyle(color: AppColors.textMuted)),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _PathField(
                    value: path,
                    hint: tool.isExecutable
                        ? 'Шлях до ${tool.exeName}'
                        : r'Наприклад D:\zalet\tools\models\ggml-large-v3-turbo-q5_0.bin',
                    onCommit: (value) => _guard(
                        context, () => ref.read(settingsProvider.notifier).setTool(tool, value)),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(onPressed: () => _browse(context, ref), child: const Text('Огляд…')),
                const SizedBox(width: 4),
                TextButton(onPressed: () => _detect(context, ref), child: const Text('Знайти')),
              ],
            ),
            if (status != null) ...[
              const SizedBox(height: 8),
              Text(
                status.message,
                style: TextStyle(
                  fontSize: 12,
                  color: status.ok ? AppColors.textMuted : AppColors.orange,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip(this.status);

  final ToolStatus? status;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (status) {
      null => ('Перевіряю…', AppColors.textMuted),
      ToolStatus(ok: true) => ('Працює', AppColors.teal),
      _ => ('Не працює', AppColors.orange),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Dot(color, size: 6),
          const SizedBox(width: 6),
          Text(label, style: TextStyle(fontSize: 12, color: color)),
        ],
      ),
    );
  }
}

class _ProjectsDirRow extends ConsumerWidget {
  const _ProjectsDirRow({required this.dir});

  final String dir;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final exists = dir.isNotEmpty && Directory(dir).existsSync();
    Future<void> save(String value) =>
        _guard(context, () => ref.read(settingsProvider.notifier).setProjectsDir(value));

    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Папка проєктів', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          const Text(
            'Тут лежать proxy-копії, транскрипції, план монтажу й готові відео. '
            'Краще на диску з великим запасом місця.',
            style: TextStyle(color: AppColors.textMuted),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: _PathField(value: dir, hint: 'Папка', onCommit: save)),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: () async {
                  final picked = await FilePicker.pickDirectory(dialogTitle: 'Папка проєктів');
                  if (picked != null) await save(picked.toFilePath(windows: true));
                },
                child: const Text('Огляд…'),
              ),
            ],
          ),
          if (!exists && dir.isNotEmpty) ...[
            const SizedBox(height: 8),
            const Text('Папки ще немає, її буде створено з першим проєктом.',
                style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
          ],
        ],
      ),
    );
  }
}

/// Поле шляху: зберігає, коли натиснули Enter або перейшли в інше поле.
class _HashtagsRow extends ConsumerWidget {
  const _HashtagsRow({required this.tags});

  final List<String> tags;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Постійні хештеги', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        const Text(
          'Додаються до кожного відео. Через пробіл.',
          style: TextStyle(color: AppColors.textMuted),
        ),
        const SizedBox(height: 10),
        _PathField(
          value: tags.join(' '),
          hint: '#мійканал #гумор',
          onCommit: (value) => _guard(
            context,
            () => ref.read(settingsProvider.notifier).setHashtags(parseHashtags(value)),
          ),
        ),
      ],
    ),
  );
}

class _PythonRow extends ConsumerWidget {
  const _PythonRow({required this.path});

  final String path;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Python', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        const Text(
          'Потрібен лише для розмиття облич і номерів (з бібліотекою OpenCV). '
          'Порожньо — той, що знайдеться сам.',
          style: TextStyle(color: AppColors.textMuted),
        ),
        const SizedBox(height: 10),
        _PathField(
          value: path,
          hint: r'C:\Python\python.exe',
          onCommit: (value) =>
              _guard(context, () => ref.read(settingsProvider.notifier).setPython(value)),
        ),
      ],
    ),
  );
}

class _PathField extends StatefulWidget {
  const _PathField({required this.value, required this.hint, required this.onCommit});

  final String value;
  final String hint;
  final Future<void> Function(String value) onCommit;

  @override
  State<_PathField> createState() => _PathFieldState();
}

class _PathFieldState extends State<_PathField> {
  late final _controller = TextEditingController(text: widget.value);
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  @override
  void didUpdateWidget(_PathField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_focus.hasFocus && _controller.text != widget.value) {
      _controller.text = widget.value;
    }
  }

  void _commit() {
    final text = _controller.text.trim();
    if (text != widget.value) widget.onCommit(text);
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
        controller: _controller,
        focusNode: _focus,
        decoration: InputDecoration(hintText: widget.hint),
        onSubmitted: (_) => _commit(),
      );
}
