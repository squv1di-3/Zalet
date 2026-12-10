import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zalet/models/catalog.dart';
import 'package:zalet/state/plan_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('catalog is bundled with the app and readable the way the app reads it', () async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final catalog = await c.read(catalogProvider.future);
    expect(catalog.of(AssetType.effect), isNotEmpty);
    expect(catalog.byId('font_unbounded')!.path, 'fonts/Unbounded-Bold.ttf');
  });
}
