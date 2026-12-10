/// Настрій опису.
enum CaptionStyle {
  funny('Смішний'),
  intrigue('Інтригуючий'),
  short('Короткий');

  const CaptionStyle(this.label);

  final String label;
}

/// Куди викладаємо. [limit] — найбільша довжина тексту на платформі.
enum PublishPlatform {
  tiktok('TikTok', 2200),
  reels('Instagram Reels', 2200),
  shorts('YouTube Shorts', 100);

  const PublishPlatform(this.label, this.limit);

  final String label;
  final int limit;
}

/// Хештеги з довільного тексту: «#Кіт, кухня» → `#Кіт`, `#кухня`; без повторів.
List<String> parseHashtags(String text) {
  final seen = <String>{};
  return [
    for (final part in text.split(RegExp(r'[\s,;#]+')))
      if (part.replaceAll(RegExp(r'[^\p{L}\p{N}_]', unicode: true), '') case final tag
          when tag.isNotEmpty && seen.add(tag.toLowerCase()))
        '#$tag',
  ];
}

/// Усе, що вибрано для публікації ролика; лежить у `publish.json` проєкту.
class Publication {
  const Publication({
    this.captions = const {},
    this.style = CaptionStyle.funny,
    this.hashtags = const [],
  });

  factory Publication.fromJson(Map<String, Object?> json) {
    final captions = <CaptionStyle, Map<PublishPlatform, String>>{};
    final raw = json['captions'];
    if (raw is Map) {
      for (final style in CaptionStyle.values) {
        final texts = raw[style.name];
        if (texts is! Map) continue;
        captions[style] = {
          for (final platform in PublishPlatform.values)
            platform: '${texts[platform.name] ?? ''}',
        };
      }
    }
    return Publication(
      captions: captions,
      style: CaptionStyle.values.asNameMap()[json['style']] ?? CaptionStyle.funny,
      hashtags: parseHashtags((json['hashtags'] as List? ?? const []).join(' ')),
    );
  }

  final Map<CaptionStyle, Map<PublishPlatform, String>> captions;

  /// Вибраний настрій.
  final CaptionStyle style;

  /// Хештеги «під це відео» (постійні живуть у налаштуваннях).
  final List<String> hashtags;

  String caption(PublishPlatform platform) => captions[style]?[platform] ?? '';

  /// Постійні й власні хештеги разом, без повторів.
  List<String> allTags(List<String> permanent) => parseHashtags([...permanent, ...hashtags].join(' '));

  /// Те, що вставляють на платформу: опис і хештеги.
  String fullText(PublishPlatform platform, List<String> permanent) => [
    caption(platform).trim(),
    allTags(permanent).join(' '),
  ].where((t) => t.isNotEmpty).join('\n\n');

  Publication withCaption(PublishPlatform platform, String text) => copyWith(
    captions: {
      ...captions,
      style: {...?captions[style], platform: text},
    },
  );

  Publication copyWith({
    Map<CaptionStyle, Map<PublishPlatform, String>>? captions,
    CaptionStyle? style,
    List<String>? hashtags,
  }) => Publication(
    captions: captions ?? this.captions,
    style: style ?? this.style,
    hashtags: hashtags ?? this.hashtags,
  );

  Map<String, Object?> toJson() => {
    'version': 1,
    'captions': {
      for (final e in captions.entries)
        e.key.name: {for (final t in e.value.entries) t.key.name: t.value},
    },
    'style': style.name,
    'hashtags': hashtags,
  };
}
