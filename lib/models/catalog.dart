import 'dart:convert';

/// Тип ресурсу в `assets/catalog.json`.
enum AssetType { font, effect, sfx, music, lut, sticker }

/// Ресурс каталогу. Claude посилається тільки на [id].
class CatalogItem {
  const CatalogItem({
    required this.id,
    required this.type,
    required this.name,
    this.tags = const [],
    this.path,
    this.durationMs,
  });

  factory CatalogItem.fromJson(Map<String, Object?> json) => CatalogItem(
        id: json['id'] as String,
        type: AssetType.values.byName(json['type'] as String),
        name: json['name'] as String? ?? json['id'] as String,
        tags: [for (final t in (json['tags'] as List? ?? const [])) '$t'],
        path: json['path'] as String?,
        durationMs: json['duration'] is num ? ((json['duration'] as num) * 1000).round() : null,
      );

  final String id;
  final AssetType type;
  final String name;
  final List<String> tags;

  /// Файл відносно папки `assets/`; у вбудованих ефектів його немає.
  final String? path;

  /// Типова тривалість (для ефектів і звуків).
  final int? durationMs;
}

class Catalog {
  const Catalog(this.items);

  /// Розбирає `catalog.json`. Записи з помилками пропускаються, а не ламають усе.
  factory Catalog.parse(String json) {
    final decoded = jsonDecode(json);
    final items = <CatalogItem>[];
    final seen = <String>{};
    for (final raw in (decoded is Map ? decoded['items'] as List? ?? const [] : const [])) {
      if (raw is! Map<String, Object?>) continue;
      try {
        final item = CatalogItem.fromJson(raw);
        if (seen.add(item.id)) items.add(item);
      } on Object {
        // невідомий тип чи немає id
      }
    }
    return Catalog(items);
  }

  final List<CatalogItem> items;

  List<CatalogItem> of(AssetType type) => [for (final i in items) if (i.type == type) i];

  CatalogItem? byId(String id) => items.where((i) => i.id == id).firstOrNull;
}
