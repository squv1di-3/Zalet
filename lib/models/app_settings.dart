import 'zone.dart';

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

/// Кут кадру для водяного знака.
enum LogoCorner {
  topLeft('Зверху ліворуч', top: true, left: true),
  topRight('Зверху праворуч', top: true, left: false),
  bottomLeft('Знизу ліворуч', top: false, left: true),
  bottomRight('Знизу праворуч', top: false, left: false);

  const LogoCorner(this.label, {required this.top, required this.left});

  final String label;
  final bool top;
  final bool left;
}

class AppSettings {
  const AppSettings({
    this.tools = const {},
    this.projectsDir = '',
    this.lastProjectDir = '',
    this.microphone = '',
    this.hashtags = const [],
    this.logo = '',
    this.logoCorner = LogoCorner.topLeft,
    this.logoOpacity = 0.8,
    this.python = '',
    this.zones = kDefaultZones,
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
      logo: text('logo'),
      python: text('python'),
      zones: switch (json['zones']) {
        final List<Object?> list when list.isNotEmpty => [
          for (final z in list)
            if (z is Map<String, Object?>) Zone.fromJson(z),
        ],
        _ => kDefaultZones,
      },
      logoCorner: LogoCorner.values.asNameMap()[json['logoCorner']] ?? LogoCorner.topLeft,
      logoOpacity: ((json['logoOpacity'] as num?)?.toDouble() ?? 0.8).clamp(0.1, 1.0),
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

  /// PNG водяного знака, його кут і непрозорість.
  final String logo;
  final LogoCorner logoCorner;
  final double logoOpacity;

  /// python.exe для розмиття облич; порожньо — той, що в PATH.
  final String python;

  /// Небезпечні зони TikTok і Reels.
  final List<Zone> zones;

  String path(Tool tool) => tools[tool] ?? '';

  AppSettings _copy({
    Map<Tool, String>? tools,
    String? projectsDir,
    String? lastProjectDir,
    String? microphone,
    List<String>? hashtags,
    String? logo,
    LogoCorner? logoCorner,
    double? logoOpacity,
    String? python,
    List<Zone>? zones,
  }) => AppSettings(
    tools: tools ?? this.tools,
    projectsDir: projectsDir ?? this.projectsDir,
    lastProjectDir: lastProjectDir ?? this.lastProjectDir,
    microphone: microphone ?? this.microphone,
    hashtags: hashtags ?? this.hashtags,
    logo: logo ?? this.logo,
    logoCorner: logoCorner ?? this.logoCorner,
    logoOpacity: logoOpacity ?? this.logoOpacity,
    python: python ?? this.python,
    zones: zones ?? this.zones,
  );

  AppSettings withZones(List<Zone> zones) => _copy(zones: zones);

  AppSettings withPython(String path) => _copy(python: path.trim());

  AppSettings withLogo({String? path, LogoCorner? corner, double? opacity}) =>
      _copy(logo: path?.trim(), logoCorner: corner, logoOpacity: opacity);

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
        'logo': logo,
        'python': python,
        'zones': [for (final z in zones) z.toJson()],
        'logoCorner': logoCorner.name,
        'logoOpacity': logoOpacity,
      };
}
