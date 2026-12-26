import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'document_store.dart';

typedef ShareFunction = Future<void> Function(ScannedDocument document);

/// Opens Android's share sheet with the PDF under the document's own name.
Future<void> sharePdf(ScannedDocument document) async {
  final cache = await getTemporaryDirectory();
  final folder = Directory(p.join(cache.path, 'paylas'));
  if (await folder.exists()) await folder.delete(recursive: true);
  await folder.create(recursive: true);
  final copy = await File(document.pdfPath)
      .copy(p.join(folder.path, pdfShareName(document.name)));
  await SharePlus.instance.share(
    ShareParams(files: [XFile(copy.path, mimeType: 'application/pdf')]),
  );
}
