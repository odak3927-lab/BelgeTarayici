import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'document_fixer.dart';
import 'page_lines.dart';

/// A saved scan: one PDF plus a JPEG of every page.
///
/// A corrected version may exist next to the original scan. [pdfPath] and
/// [pagePaths] belong to the version the user has chosen.
class ScannedDocument {
  const ScannedDocument({
    required this.directory,
    required this.name,
    required this.createdAt,
    required this.pagePaths,
    this.hasFixed = false,
    this.showsOriginal = false,
    this.folder,
  });

  final Directory directory;
  final String name;
  final DateTime createdAt;
  final List<String> pagePaths;
  final bool hasFixed;
  final bool showsOriginal;

  /// The name of the folder the user has put it in.
  final String? folder;

  String get pdfPath => p.join(
    directory.path,
    hasFixed && !showsOriginal
        ? DocumentStore.fixedPdfFileName
        : DocumentStore.pdfFileName,
  );
}

/// Keeps scans in the app's private storage, one folder per document.
class DocumentStore {
  DocumentStore(this.root, {this.fix = fixPages, this.layOut = layOutCard});

  static const pdfFileName = 'belge.pdf';
  static const fixedPdfFileName = 'duzgun.pdf';
  // Raise the number when reading improves, so that old results are redone.
  static const _textVersion = 12;
  static const _metaFileName = 'bilgi.json';
  static const _pendingPrefix = '.yeni-';

  final Directory root;
  final Future<FixedPages?> Function(List<String> paths) fix;
  final Future<FixedPages> Function(List<String> paths) layOut;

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

  /// Copies the scanner's temporary files into permanent storage. A PDF is made
  /// when there is no [pdfPath].
  Future<ScannedDocument> add({
    required String? pdfPath,
    required List<String> pagePaths,
    String title = 'Tarama',
    String? folder,
    DateTime? now,
  }) async {
    final createdAt = now ?? DateTime.now();
    final id = createdAt.microsecondsSinceEpoch.toString();
    final pending = Directory(p.join(root.path, '$_pendingPrefix$id'));
    await pending.create(recursive: true);
    try {
      final pdf = p.join(pending.path, pdfFileName);
      if (pdfPath != null) {
        await File(pdfPath).copy(pdf);
      } else {
        await File(pdf).writeAsBytes(await pdfFromPages(pagePaths));
      }
      for (final (index, path) in pagePaths.indexed) {
        await File(path).copy(p.join(pending.path, _pageName('sayfa', index)));
      }
      await _writeMeta(
        pending,
        defaultName(createdAt, title),
        createdAt,
        false,
        folder,
      );
      // The document appears in the list only once it is complete.
      final saved = await pending.rename(p.join(root.path, id));
      return (await _read(saved))!;
    } catch (_) {
      if (await pending.exists()) await pending.delete(recursive: true);
      rethrow;
    }
  }

  /// Adds a straightened and cleaned version next to the original scan.
  Future<ScannedDocument> addFixed(ScannedDocument document) async =>
      _addVersion(document, await fix(document.pagePaths));

  /// Adds a version with all sides of a card on one A4 page.
  Future<ScannedDocument> addCardPage(ScannedDocument document) async =>
      _addVersion(document, await layOut(document.pagePaths));

  Future<ScannedDocument> _addVersion(
    ScannedDocument document,
    FixedPages? fixed,
  ) async {
    if (fixed == null) return document;
    final folder = document.directory.path;
    for (final (index, page) in fixed.pages.indexed) {
      await File(p.join(folder, _pageName('duzgun', index))).writeAsBytes(page);
    }
    // The corrected version counts only once its PDF is in place.
    final pdf = p.join(folder, fixedPdfFileName);
    await File('$pdf.tmp').writeAsBytes(fixed.pdf, flush: true);
    await File('$pdf.tmp').rename(pdf);
    return (await _read(document.directory))!;
  }

  Future<ScannedDocument> showOriginal(
    ScannedDocument document,
    bool original,
  ) async {
    await _writeMeta(
      document.directory,
      document.name,
      document.createdAt,
      original,
      document.folder,
    );
    return (await _read(document.directory))!;
  }

  /// The text of every page, read earlier from the version of [document] now
  /// shown. Null when it was never read, or by an older version of the app.
  Future<List<String>?> savedText(ScannedDocument document) async {
    final file = _textFile(document);
    return await file.exists() ? _split(await file.readAsString()) : null;
  }

  /// Any text there is of [document], also an older one. Good enough to search.
  Future<List<String>?> searchText(ScannedDocument document) async {
    final saved = await savedText(document);
    if (saved != null) return saved;
    File? newest;
    var version = 0;
    await for (final file in document.directory.list()) {
      final match = _textName.firstMatch(p.basename(file.path));
      if (file is! File || match == null) continue;
      if (int.parse(match[1]!) <= version) continue;
      newest = file;
      version = int.parse(match[1]!);
    }
    return newest == null ? null : _split(await newest.readAsString());
  }

  /// Keeps the text of every page, and where its [lines] stand.
  Future<void> saveText(
    ScannedDocument document,
    List<String> pages, [
    List<List<PageLine>>? lines,
  ]) async {
    if (lines != null) {
      await _replace(
        _linesFile(document),
        jsonEncode([
          for (final page in lines) [for (final line in page) line.toJson()],
        ]),
      );
    }
    await _replace(_textFile(document), pages.join(_pageBreak));
  }

  Future<void> _replace(File file, String text) async {
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(text, flush: true);
    await temp.rename(file.path);
  }

  /// The lines of every page of the version of [document] now shown. Null when
  /// they were not kept, as before version 1.11.0.
  Future<List<List<PageLine>>?> savedLines(ScannedDocument document) async {
    final file = _linesFile(document);
    if (!await file.exists()) return null;
    try {
      final pages = (jsonDecode(await file.readAsString()) as List<Object?>)
          .cast<List<Object?>>();
      if (pages.length != document.pagePaths.length) return null;
      return [
        for (final page in pages)
          [
            for (final line in page.cast<List<Object?>>())
              PageLine.fromJson(line),
          ],
      ];
    } catch (error) {
      // They can be read from the pictures again.
      debugPrint('Unreadable lines in ${file.path}: $error');
      return null;
    }
  }

  File _linesFile(ScannedDocument document) =>
      File('${p.withoutExtension(document.pdfPath)}.satir$_textVersion.json');

  static const _pageBreak = '\f';
  static final _textName = RegExp(r'^(?:belge|duzgun)\.metin(\d+)\.txt$');

  /// Up to version 1.9.0 the pages were not kept apart.
  static List<String> _split(String text) => text.split(_pageBreak);

  File _textFile(ScannedDocument document) =>
      File('${p.withoutExtension(document.pdfPath)}.metin$_textVersion.txt');

  Future<void> rename(ScannedDocument document, String name) => _writeMeta(
    document.directory,
    name.trim(),
    document.createdAt,
    document.showsOriginal,
    document.folder,
  );

  /// Puts [document] into the folder of that name, or into none.
  Future<void> moveTo(ScannedDocument document, String? folder) => _writeMeta(
    document.directory,
    document.name,
    document.createdAt,
    document.showsOriginal,
    folder,
  );

  Future<void> delete(ScannedDocument document) =>
      document.directory.delete(recursive: true);

  /// An empty folder to unpack a backup into.
  Future<Directory> prepareRestore() async {
    final folder = Directory(p.join(root.path, '${_pendingPrefix}yedek'));
    await dropRestore(folder);
    return folder.create(recursive: true);
  }

  /// Takes over the documents that were unpacked into [folder] and removes it.
  /// Documents that are still on the phone stay as they are.
  Future<({int added, int kept})> finishRestore(Directory folder) async {
    var added = 0, kept = 0;
    await for (final entry in folder.list()) {
      if (entry is! Directory || await _read(entry) == null) continue;
      final target = Directory(p.join(root.path, p.basename(entry.path)));
      if (await target.exists()) {
        kept++;
      } else {
        await entry.rename(target.path);
        added++;
      }
    }
    await dropRestore(folder);
    return (added: added, kept: kept);
  }

  Future<void> dropRestore(Directory folder) async {
    if (await folder.exists()) await folder.delete(recursive: true);
  }

  File get _backupNote => File(p.join(root.path, 'son-yedek.txt'));

  /// When the last backup was made on this phone.
  Future<DateTime?> lastBackup() async {
    try {
      return DateTime.parse(await _backupNote.readAsString());
    } catch (_) {
      return null;
    }
  }

  Future<void> noteBackup(DateTime time) =>
      _backupNote.writeAsString(time.toIso8601String(), flush: true);

  static String _pageName(String prefix, int index) =>
      '${prefix}_${(index + 1).toString().padLeft(4, '0')}.jpg';

  Future<void> _writeMeta(
    Directory dir,
    String name,
    DateTime createdAt,
    bool showsOriginal,
    String? folder,
  ) async {
    final target = p.join(dir.path, _metaFileName);
    final temp = File('$target.tmp');
    await temp.writeAsString(
      jsonEncode({
        'name': name,
        'createdAt': createdAt.toIso8601String(),
        'showsOriginal': showsOriginal,
        'folder': ?folder,
      }),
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
    var showsOriginal = false;
    String? folder;
    try {
      final meta = jsonDecode(
        await File(p.join(dir.path, _metaFileName)).readAsString(),
      );
      createdAt = DateTime.parse(meta['createdAt'] as String);
      name = meta['name'] as String;
      // Missing in documents saved by version 1.0.
      showsOriginal = meta['showsOriginal'] == true;
      folder = meta['folder'] as String?;
    } catch (_) {
      // Keep the values derived from the folder.
    }

    final hasFixed = await File(p.join(dir.path, fixedPdfFileName)).exists();
    final prefix = hasFixed && !showsOriginal ? 'duzgun_' : 'sayfa_';
    final pages = [
      await for (final file in dir.list())
        if (file is File && p.basename(file.path).startsWith(prefix)) file.path,
    ]..sort();
    return ScannedDocument(
      directory: dir,
      name: name,
      createdAt: createdAt,
      pagePaths: pages,
      hasFixed: hasFixed,
      showsOriginal: showsOriginal,
      folder: folder,
    );
  }
}

String defaultName(DateTime time, [String title = 'Tarama']) =>
    '$title ${formatDate(time)}';

String formatDate(DateTime time) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(time.day)}.${two(time.month)}.${time.year} '
      '${two(time.hour)}.${two(time.minute)}';
}

/// Makes letters match that look alike or that are often typed without their
/// marks, as in "İ", "I" and "ı" or "ş" and "s". Every place stays the same.
String searchKey(String text) =>
    text.replaceAllMapped(_marked, (match) => _plain[match[0]]!).toLowerCase();

const _plain = {
  'İ': 'i', 'I': 'i', 'ı': 'i', 'Î': 'i', 'î': 'i', //
  'Â': 'a', 'â': 'a', 'Û': 'u', 'û': 'u', 'Ü': 'u', 'ü': 'u', //
  'Ö': 'o', 'ö': 'o', 'Ç': 'c', 'ç': 'c', 'Ş': 's', 'ş': 's', //
  'Ğ': 'g', 'ğ': 'g', '’': "'",
};
final _marked = RegExp('[${_plain.keys.join()}]');

/// Turns a document name into a file name that other apps accept.
String shareName(String name, String extension) {
  final safe = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '-').trim();
  return '${safe.isEmpty ? 'Belge' : safe}$extension';
}
