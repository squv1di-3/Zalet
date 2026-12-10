import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

enum TimelineTrack {
  video('Відео', AppColors.lime),
  subtitles('Субтитри', AppColors.violet),
  voice('Голос', AppColors.teal),
  music('Музика', AppColors.orange),
  sfx('Звук. ефекти', AppColors.teal),
  effects('Ефекти', AppColors.violet);

  const TimelineTrack(this.label, this.color);

  final String label;
  final Color color;
}
