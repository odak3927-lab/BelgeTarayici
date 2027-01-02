import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'document_store.dart';

/// The file name for the PDF of each document. Documents may have the same name,
/// but two files may not.
Map<String, String> pdfNames(List<ScannedDocument> documents) {
  final names = <String, String>{};
  final taken = <String>{};
  for (final document in documents) {
    var name = shareName(document.name, '.pdf');
    for (var n = 2; !taken.add(name.toLowerCase()); n++) {
      name = shareName('${document.name} ($n)', '.pdf');
    }
    names[document.pdfPath] = name;
  }
  return names;
}

const _types = {
  '.pdf': 'application/pdf',
  '.jpg': 'image/jpeg',
  '.docx':
      'application/vnd.openxmlformats-officedocument'
      '.wordprocessingml.document',
  '.xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
};

/// Opens Android's share sheet.
class Sharing {
  const Sharing();

  /// Every document as a PDF of its own, all in one go.
  ///
  /// [make] may give a PDF to send in place of the saved one.
  Future<void> pdfs(
    List<ScannedDocument> documents, [
    Future<Uint8List?> Function(ScannedDocument document)? make,
  ]) {
    final names = pdfNames(documents);
    return _files(names, (path) async {
      if (make == null) return null;
      final document = documents.firstWhere((other) => other.pdfPath == path);
      return make(document);
    });
  }

  Future<void> word(ScannedDocument document, Uint8List file) =>
      _files({'': shareName(document.name, '.docx')}, (_) async => file);

  /// Every page as a separate picture, for example a scanned photo.
  ///
  /// [make] may give a picture to send in place of the saved one.
  Future<void> images(
    ScannedDocument document, [
    Future<Uint8List?> Function(int page)? make,
  ]) {
    final pages = document.pagePaths;
    return _files({
      for (final (index, path) in pages.indexed)
        path: shareName(
          pages.length == 1 ? document.name : '${document.name} ${index + 1}',
          '.jpg',
        ),
    }, make == null ? null : (path) => make(pages.indexOf(path)));
  }

  Future<void> text(String text) =>
      SharePlus.instance.share(ShareParams(text: text));

  /// An Excel file.
  Future<void> table(Uint8List file, String name) =>
      _files({'': shareName(name, '.xlsx')}, (_) async => file);

  /// Shares copies, so that the receiver sees the document's own name.
  /// What [make] gives is sent instead of the file itself.
  Future<void> _files(
    Map<String, String> names, [
    Future<Uint8List?> Function(String path)? make,
  ]) async {
    final cache = await getTemporaryDirectory();
    final folder = Directory(p.join(cache.path, 'paylas'));
    if (await folder.exists()) await folder.delete(recursive: true);
    await folder.create(recursive: true);
    final files = <XFile>[];
    for (final MapEntry(key: path, value: name) in names.entries) {
      final copy = p.join(folder.path, name);
      final made = await make?.call(path);
      if (made == null) {
        await File(path).copy(copy);
      } else {
        await File(copy).writeAsBytes(made, flush: true);
      }
      files.add(XFile(copy, mimeType: _types[p.extension(name)]));
    }
    await SharePlus.instance.share(ShareParams(files: files));
  }
}
