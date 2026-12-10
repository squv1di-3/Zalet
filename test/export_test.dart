import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zalet/models/publication.dart';
import 'package:zalet/models/reminder.dart';
import 'package:zalet/state/export_controller.dart';
import 'package:zalet/state/publish_controller.dart';
import 'package:zalet/state/reminder_controller.dart';

import 'publish_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late PublishFixture f;
  setUp(() async {
    f = await PublishFixture.create();
    f.container.listen(exportProvider, (_, _) {});
    f.container.listen(reminderProvider, (_, _) {});
  });
  tearDown(() => f.dispose());

  /// Скільки разів ffmpeg склеював відео.
  int renders() => f.runner.calls.where((c) => c.contains('concat')).length;

  test('files and texts for the chosen platforms, video is rendered once', () async {
    f.container.read(publicationProvider.notifier).edit(
      (x) => x
          .withCaption(PublishPlatform.tiktok, 'Допит почався')
          .copyWith(platforms: {PublishPlatform.tiktok, PublishPlatform.shorts}),
    );
    final export = f.container.read(exportProvider.notifier);
    await export.export();
    final job = f.container.read(exportProvider);
    expect(job.error, isNull);
    expect(p.basename(job.folder!), endsWith('_Кіт допит'));
    List<String> files() => Directory(job.folder!).listSync().map((e) => p.basename(e.path)).toList()
      ..sort();
    expect(files(), ['shorts.mp4', 'shorts.txt', 'tiktok.mp4', 'tiktok.txt']);
    expect(File(p.join(job.folder!, 'tiktok.txt')).readAsStringSync(), 'Допит почався\n\n#zalet');
    expect(renders(), 1);

    await export.export();
    expect(renders(), 1);
  });

  test('a scheduled export keeps a reminder on disk', () async {
    final at = DateTime(2030, 1, 2, 18, 5);
    await f.container.read(exportProvider.notifier).export(at: at);
    await f.container.read(exportProvider.notifier).export(at: at);
    f.container.invalidate(reminderProvider);
    final saved = (await f.container.read(reminderProvider.future)).single;
    expect(saved.at, at);
    expect(saved.texts.keys, PublishPlatform.values);
    expect(saved.due(DateTime(2030, 1, 2, 18, 4)), isFalse);
    expect(saved.due(at), isTrue);
    expect(formatMoment(at), '02.01 о 18:05');
    await f.container.read(reminderProvider.notifier).remove(saved.id);
    expect(await f.container.read(reminderProvider.future), isEmpty);
  });

  test('nothing is exported without a platform', () async {
    f.container.read(publicationProvider.notifier).edit((x) => x.copyWith(platforms: {}));
    await f.container.read(exportProvider.notifier).export();
    expect(f.container.read(exportProvider).error, contains('платформу'));
  });
}
