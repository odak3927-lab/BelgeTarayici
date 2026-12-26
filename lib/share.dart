import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'document_store.dart';

/// Opens Android's share sheet.
class Sharing {
  const Sharing();

  Future<void> pdf(ScannedDocument document) =>
      _files({document.pdfPath: shareName(document.name, '.pdf')});

  /// Every page as a separate picture, for example a scanned photo.
  Future<void> images(ScannedDocument document) {
    final pages = document.pagePaths;
    return _files({
      for (final (index, path) in pages.indexed)
        path: shareName(
          pages.length == 1 ? document.name : '${document.name} ${index + 1}',
          '.jpg',
        ),
    });
  }

  Future<void> text(String text) =>
      SharePlus.instance.share(ShareParams(text: text));

  /// Shares copies, so that the receiver sees the document's own name.
  Future<void> _files(Map<String, String> names) async {
    final cache = await getTemporaryDirectory();
    final folder = Directory(p.join(cache.path, 'paylas'));
    if (await folder.exists()) await folder.delete(recursive: true);
    await folder.create(recursive: true);
    final files = <XFile>[];
    for (final MapEntry(key: path, value: name) in names.entries) {
      final copy = await File(path).copy(p.join(folder.path, name));
      files.add(
        XFile(
          copy.path,
          mimeType: name.endsWith('.pdf') ? 'application/pdf' : 'image/jpeg',
        ),
      );
    }
    await SharePlus.instance.share(ShareParams(files: files));
  }
}
