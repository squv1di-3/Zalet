import 'package:flutter/material.dart';

enum AppSection {
  create('Створити', Icons.auto_awesome_outlined, ready: false),
  contentPlan('Контент-план', Icons.calendar_month_outlined, ready: false),
  montage('Монтаж', Icons.movie_creation_outlined, ready: true),
  publish('Публікація', Icons.send_outlined, ready: false),
  analytics('Аналітика', Icons.insights_outlined, ready: false),
  settings('Налаштування', Icons.tune, ready: true);

  const AppSection(this.label, this.icon, {required this.ready});

  final String label;
  final IconData icon;

  /// false: розділ поки заглушка.
  final bool ready;
}
