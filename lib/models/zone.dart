/// Ділянка кадру, яку застосунок закриває своїми кнопками й підписами.
/// Координати у відсотках кадру 9:16.
class Zone {
  const Zone(this.name, this.x, this.y, this.width, this.height);

  factory Zone.fromJson(Map<String, Object?> json) {
    double n(String key) => ((json[key] as num?)?.toDouble() ?? 0).clamp(0, 100);
    return Zone('${json['name'] ?? ''}', n('x'), n('y'), n('w'), n('h'));
  }

  final String name;
  final double x;
  final double y;
  final double width;
  final double height;

  Zone copyWith({double? x, double? y, double? width, double? height}) =>
      Zone(name, x ?? this.x, y ?? this.y, width ?? this.width, height ?? this.height);

  /// Чи перетинається з прямокутником (теж у відсотках).
  bool overlaps(double left, double top, double right, double bottom) =>
      left < x + width && right > x && top < y + height && bottom > y;

  Map<String, Object?> toJson() => {'name': name, 'x': x, 'y': y, 'w': width, 'h': height};
}

/// Приблизні зони TikTok і Reels; їх можна підправити.
const kDefaultZones = [
  Zone('TikTok: верхня панель', 0, 0, 100, 8),
  Zone('TikTok: кнопки праворуч', 85, 40, 15, 40),
  Zone('TikTok: опис унизу', 0, 80, 100, 20),
  Zone('Reels: верхня панель', 0, 0, 100, 11),
  Zone('Reels: кнопки праворуч', 86, 52, 14, 32),
  Zone('Reels: опис унизу', 0, 78, 100, 22),
];
