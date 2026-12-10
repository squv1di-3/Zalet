/// Зовнішні програми й файли, без яких монтаж не працює.
enum Tool {
  ffmpeg('ffmpeg', 'Нарізка, склейка, субтитри й рендер відео', 'ffmpeg.exe'),
  ffprobe('ffprobe', 'Читає тривалість і параметри кліпів', 'ffprobe.exe'),
  whisper('whisper.cpp', 'Програма whisper-cli.exe: розпізнає мовлення з таймкодами слів',
      'whisper-cli.exe'),
  whisperModel('Модель Whisper', 'Файл моделі ggml-….bin для whisper.cpp', null),
  claude('Claude CLI', 'claude.exe: план монтажу через вашу підписку Claude Pro', 'claude.exe');

  const Tool(this.label, this.description, this.exeName);

  final String label;
  final String description;

  /// Ім'я програми; null для файлів, які не запускаються (модель).
  final String? exeName;

  bool get isExecutable => exeName != null;
}

class AppSettings {
  const AppSettings({this.tools = const {}, this.projectsDir = ''});

  factory AppSettings.fromJson(Map<String, Object?> json) {
    final raw = json['tools'];
    final tools = <Tool, String>{};
    if (raw is Map) {
      for (final tool in Tool.values) {
        final value = raw[tool.name];
        if (value is String) tools[tool] = value;
      }
    }
    final dir = json['projectsDir'];
    return AppSettings(tools: tools, projectsDir: dir is String ? dir : '');
  }

  final Map<Tool, String> tools;

  /// Куди складаються проєкти відео (proxy, транскрипції, рендер).
  final String projectsDir;

  String path(Tool tool) => tools[tool] ?? '';

  AppSettings withTool(Tool tool, String path) =>
      AppSettings(tools: {...tools, tool: path.trim()}, projectsDir: projectsDir);

  AppSettings withProjectsDir(String dir) => AppSettings(tools: tools, projectsDir: dir.trim());

  Map<String, Object?> toJson() => {
        'version': 1,
        'tools': {for (final tool in Tool.values) tool.name: path(tool)},
        'projectsDir': projectsDir,
      };
}
