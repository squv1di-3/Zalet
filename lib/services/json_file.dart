import 'dart:convert';
import 'dart:io';

const _encoder = JsonEncoder.withIndent('  ');

/// Записує JSON так, щоб відключення світла не лишило напівзаписаний файл:
/// спершу повний тимчасовий файл на диск, попередня версія в .bak, потім заміна.
Future<void> writeJsonAtomic(File file, Object? data) async {
  await file.parent.create(recursive: true);
  final tmp = File('${file.path}.tmp');
  await tmp.writeAsString(_encoder.convert(data), flush: true);
  if (await file.exists()) {
    await file.copy('${file.path}.bak');
  }
  await tmp.rename(file.path);
}

/// Читає файл, а якщо він пошкоджений або відсутній, то його .bak.
/// Повертає null, коли не вдалося прочитати жоден.
Future<Map<String, Object?>?> readJsonWithBackup(File file) async {
  for (final candidate in [file, File('${file.path}.bak')]) {
    try {
      final decoded = jsonDecode(await candidate.readAsString());
      if (decoded is Map<String, Object?>) return decoded;
    } on FileSystemException {
      continue;
    } on FormatException {
      continue;
    }
  }
  return null;
}
