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
  const AppSettings({
    this.tools = const {},
    this.projectsDir = '',
    this.lastProjectDir = '',
    this.microphone = '',
    this.hashtags = const [],
  });

  factory AppSettings.fromJson(Map<String, Object?> json) {
    final raw = json['tools'];
    final tools = <Tool, String>{};
    if (raw is Map) {
      for (final tool in Tool.values) {
        final value = raw[tool.name];
        if (value is String) tools[tool] = value;
      }
    }
    String text(String key) => json[key] is String ? json[key] as String : '';
    return AppSettings(
      tools: tools,
      projectsDir: text('projectsDir'),
      lastProjectDir: text('lastProjectDir'),
      microphone: text('microphone'),
      hashtags: [for (final t in json['hashtags'] as List? ?? const []) '$t'],
    );
  }

  final Map<Tool, String> tools;

  /// Куди складаються проєкти відео (proxy, транскрипції, рендер).
  final String projectsDir;

  /// Проєкт, відкритий останнім: його відкриваємо при запуску.
  final String lastProjectDir;

  /// Мікрофон для голосового вводу; порожньо — перший знайдений.
  final String microphone;

  /// Постійні хештеги: додаються до кожного відео.
  final List<String> hashtags;

  String path(Tool tool) => tools[tool] ?? '';

  AppSettings _copy({
    Map<Tool, String>? tools,
    String? projectsDir,
    String? lastProjectDir,
    String? microphone,
    List<String>? hashtags,
  }) => AppSettings(
    tools: tools ?? this.tools,
    projectsDir: projectsDir ?? this.projectsDir,
    lastProjectDir: lastProjectDir ?? this.lastProjectDir,
    microphone: microphone ?? this.microphone,
    hashtags: hashtags ?? this.hashtags,
  );

  AppSettings withHashtags(List<String> tags) => _copy(hashtags: tags);

  AppSettings withMicrophone(String name) => _copy(microphone: name);

  AppSettings withTool(Tool tool, String path) => _copy(tools: {...tools, tool: path.trim()});

  AppSettings withProjectsDir(String dir) => _copy(projectsDir: dir.trim());

  AppSettings withLastProject(String dir) => _copy(lastProjectDir: dir);

  Map<String, Object?> toJson() => {
        'version': 1,
        'tools': {for (final tool in Tool.values) tool.name: path(tool)},
        'projectsDir': projectsDir,
        'lastProjectDir': lastProjectDir,
        'microphone': microphone,
        'hashtags': hashtags,
      };
}
