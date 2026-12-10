import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../services/censor.dart';
import 'plan_controller.dart';
import 'providers.dart';
import 'publish_controller.dart';

/// Типовий список слів з асетів програми. У тестах підміняється.
final wordDefaultsProvider = Provider<Future<String> Function()>(
  (ref) => () => rootBundle.loadString('assets/profanity.txt'),
);

/// Файл зі словами поруч із налаштуваннями: людина редагує його сама.
final profanityListProvider = FutureProvider<({String path, List<RegExp> words})>((ref) async {
  final defaults = ref.watch(wordDefaultsProvider);
  final file = File(
    p.join(ref.watch(settingsStoreProvider).file.parent.path, 'profanity.txt'),
  );
  if (!await file.exists()) {
    await file.parent.create(recursive: true);
    await file.writeAsString(await defaults());
  }
  return (path: file.path, words: parseWordList(await file.readAsString()));
});

/// Знайдені матюки у відео (усі, разом із вимкненими людиною).
final censorHitsProvider = FutureProvider<List<CensorHit>>((ref) async {
  final plan = await ref.watch(editPlanProvider.future);
  if (plan == null) return const [];
  return findProfanity(plan, (await ref.watch(profanityListProvider.future)).words);
});

/// Ті, які справді треба запікати.
Future<List<CensorHit>> activeHits(Ref ref) async {
  final publication = await ref.read(publicationProvider.future);
  if (!publication.censor) return const [];
  ref.invalidate(profanityListProvider); // файл могли щойно відредагувати
  final hits = await ref.read(censorHitsProvider.future);
  return [
    for (final h in hits)
      if (!publication.censorSkip.contains(h.startMs)) h,
  ];
}
