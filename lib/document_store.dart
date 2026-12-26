import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// A saved scan: one PDF plus a JPEG of every page.
class ScannedDocument {
  const ScannedDocument({
    required this.directory,
    required this.name,
    required this.createdAt,
    required this.pagePaths,
  });

  final Directory directory;
  final String name;
  final DateTime createdAt;
  final List<String> pagePaths;

  String get pdfPath => p.join(directory.path, DocumentStore.pdfFileName);
}

/// Keeps scans in the app's private storage, one folder per document.
class DocumentStore {
  DocumentStore(this.root);

  static const pdfFileName = 'belge.pdf';
  static const _metaFileName = 'bilgi.json';
  static const _pendingPrefix = '.yeni-';

  final Directory root;

  Future<List<ScannedDocument>> list() async {
    if (!await root.exists()) return [];
    final documents = <ScannedDocument>[];
    await for (final entry in root.list()) {
      if (entry is! Directory) continue;
      // Left over from a save that was interrupted.
      if (p.basename(entry.path).startsWith(_pendingPrefix)) continue;
      final document = await _read(entry);
      if (document != null) documents.add(document);
    }
    documents.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return documents;
  }

  /// Copies the scanner's temporary files into permanent storage.
  Future<ScannedDocument> add({
    required String pdfPath,
    required List<String> pagePaths,
    DateTime? now,
  }) async {
    final createdAt = now ?? DateTime.now();
    final id = createdAt.microsecondsSinceEpoch.toString();
    final pending = Directory(p.join(root.path, '$_pendingPrefix$id'));
    await pending.create(recursive: true);
    try {
      await File(pdfPath).copy(p.join(pending.path, pdfFileName));
      for (final (index, path) in pagePaths.indexed) {
        final number = (index + 1).toString().padLeft(4, '0');
        await File(path).copy(p.join(pending.path, 'sayfa_$number.jpg'));
      }
      await _writeMeta(pending, defaultName(createdAt), createdAt);
      // The document appears in the list only once it is complete.
      final saved = await pending.rename(p.join(root.path, id));
      return (await _read(saved))!;
    } catch (_) {
      if (await pending.exists()) await pending.delete(recursive: true);
      rethrow;
    }
  }

  Future<void> rename(ScannedDocument document, String name) =>
      _writeMeta(document.directory, name.trim(), document.createdAt);

  Future<void> delete(ScannedDocument document) =>
      document.directory.delete(recursive: true);

  Future<void> _writeMeta(
    Directory dir,
    String name,
    DateTime createdAt,
  ) async {
    final target = p.join(dir.path, _metaFileName);
    final temp = File('$target.tmp');
    await temp.writeAsString(
      jsonEncode({'name': name, 'createdAt': createdAt.toIso8601String()}),
      flush: true,
    );
    await temp.rename(target);
  }

  Future<ScannedDocument?> _read(Directory dir) async {
    if (!await File(p.join(dir.path, pdfFileName)).exists()) return null;

    // A scan with unreadable details is still shown, so it is never lost.
    final id = int.tryParse(p.basename(dir.path));
    var createdAt = id == null
        ? (await dir.stat()).modified
        : DateTime.fromMicrosecondsSinceEpoch(id);
    var name = defaultName(createdAt);
    try {
      final meta = jsonDecode(
        await File(p.join(dir.path, _metaFileName)).readAsString(),
      );
      createdAt = DateTime.parse(meta['createdAt'] as String);
      name = meta['name'] as String;
    } catch (_) {
      // Keep the values derived from the folder.
    }

    final pages = [
      await for (final file in dir.list())
        if (file is File && p.extension(file.path) == '.jpg') file.path,
    ]..sort();
    return ScannedDocument(
      directory: dir,
      name: name,
      createdAt: createdAt,
      pagePaths: pages,
    );
  }
}

String defaultName(DateTime time) => 'Tarama ${formatDate(time)}';

String formatDate(DateTime time) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(time.day)}.${two(time.month)}.${time.year} '
      '${two(time.hour)}.${two(time.minute)}';
}

/// Makes "İ", "I", "ı" and "i" match each other when searching.
String searchKey(String text) => text
    .replaceAll('İ', 'i')
    .replaceAll('I', 'i')
    .replaceAll('ı', 'i')
    .toLowerCase();

/// Turns a document name into a file name that other apps accept.
String pdfShareName(String name) {
  final safe = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '-').trim();
  return '${safe.isEmpty ? 'Belge' : safe}.pdf';
}
