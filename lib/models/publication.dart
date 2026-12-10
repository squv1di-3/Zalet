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

/// Де на обкладинці стоїть текст.
enum CoverPosition {
  top('Зверху'),
  center('По центру'),
  bottom('Знизу');

  const CoverPosition(this.label);

  final String label;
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
    this.coverTexts = const [],
    this.cover = 0,
    this.coverMs = 0,
    this.coverPosition = CoverPosition.center,
    this.coverAccent = false,
    this.platforms = const {...PublishPlatform.values},
    this.censor = false,
    this.censorSkip = const {},
    this.watermark = false,
    this.teaser = true,
    this.teaserMs,
    this.blur = false,
    this.blurSkip = const {},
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
      coverTexts: [for (final t in json['coverTexts'] as List? ?? const []) '$t'],
      cover: (json['cover'] as num?)?.toInt() ?? 0,
      coverMs: (json['coverMs'] as num?)?.toInt() ?? 0,
      coverPosition:
          CoverPosition.values.asNameMap()[json['coverPosition']] ?? CoverPosition.center,
      coverAccent: json['coverAccent'] == true,
      platforms: switch (json['platforms']) {
        final List<Object?> names => {
          for (final platform in PublishPlatform.values)
            if (names.contains(platform.name)) platform,
        },
        _ => {...PublishPlatform.values},
      },
      censor: json['censor'] == true,
      censorSkip: {for (final v in json['censorSkip'] as List? ?? const []) (v as num).toInt()},
      watermark: json['watermark'] == true,
      teaser: json['teaser'] != false,
      teaserMs: (json['teaserMs'] as num?)?.toInt(),
      blur: json['blur'] == true,
      blurSkip: {for (final v in json['blurSkip'] as List? ?? const []) (v as num).toInt()},
    );
  }

  final Map<CaptionStyle, Map<PublishPlatform, String>> captions;

  /// Вибраний настрій.
  final CaptionStyle style;

  /// Хештеги «під це відео» (постійні живуть у налаштуваннях).
  final List<String> hashtags;

  /// Варіанти тексту обкладинки, вибраний і момент кадру під ним.
  final List<String> coverTexts;
  final int cover;
  final int coverMs;
  final CoverPosition coverPosition;

  /// Лаймовий текст замість білого.
  final bool coverAccent;

  /// Для яких платформ робити файли.
  final Set<PublishPlatform> platforms;

  /// Обробка перед експортом: усе вимкнене, крім тизера.
  final bool censor;

  /// Знайдені слова (за часом початку), які людина вирішила не запікувати.
  final Set<int> censorSkip;
  final bool watermark;
  final bool teaser;

  final bool blur;

  /// Знайдені обличчя й номери, які не треба розмивати.
  final Set<int> blurSkip;

  /// З якої мілісекунди тизер; null — ще не вибрано.
  final int? teaserMs;

  String get coverText => cover >= 0 && cover < coverTexts.length ? coverTexts[cover] : '';

  Publication withCoverText(String text) => copyWith(
    coverTexts: coverTexts.isEmpty
        ? [text]
        : [for (var i = 0; i < coverTexts.length; i++) i == cover ? text : coverTexts[i]],
  );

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
    List<String>? coverTexts,
    int? cover,
    int? coverMs,
    CoverPosition? coverPosition,
    bool? coverAccent,
    Set<PublishPlatform>? platforms,
    bool? censor,
    Set<int>? censorSkip,
    bool? watermark,
    bool? teaser,
    int? Function()? teaserMs,
    bool? blur,
    Set<int>? blurSkip,
  }) => Publication(
    captions: captions ?? this.captions,
    style: style ?? this.style,
    hashtags: hashtags ?? this.hashtags,
    coverTexts: coverTexts ?? this.coverTexts,
    cover: cover ?? this.cover,
    coverMs: coverMs ?? this.coverMs,
    coverPosition: coverPosition ?? this.coverPosition,
    coverAccent: coverAccent ?? this.coverAccent,
    platforms: platforms ?? this.platforms,
    censor: censor ?? this.censor,
    censorSkip: censorSkip ?? this.censorSkip,
    watermark: watermark ?? this.watermark,
    teaser: teaser ?? this.teaser,
    teaserMs: teaserMs == null ? this.teaserMs : teaserMs(),
    blur: blur ?? this.blur,
    blurSkip: blurSkip ?? this.blurSkip,
  );

  Map<String, Object?> toJson() => {
    'version': 1,
    'captions': {
      for (final e in captions.entries)
        e.key.name: {for (final t in e.value.entries) t.key.name: t.value},
    },
    'style': style.name,
    'hashtags': hashtags,
    'coverTexts': coverTexts,
    'cover': cover,
    'coverMs': coverMs,
    'coverPosition': coverPosition.name,
    'coverAccent': coverAccent,
    'platforms': [for (final platform in platforms) platform.name],
    'censor': censor,
    'censorSkip': censorSkip.toList(),
    'watermark': watermark,
    'teaser': teaser,
    'teaserMs': teaserMs,
    'blur': blur,
    'blurSkip': blurSkip.toList(),
  };
}
