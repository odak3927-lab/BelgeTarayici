import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' show ImageDescriptor, ImmutableBuffer, Rect, Size;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'document_fixer.dart';
import 'document_order.dart';
import 'page_lines.dart';
import 'page_marks.dart';
import 'pdf_rewriter.dart';
import 'photo_album.dart';
import 'print_fixer.dart';
import 'receipt.dart';
import 'searchable_pdf.dart';
import 'signature.dart';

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
    this.album,
    this.imported = false,
  });

  final Directory directory;
  final String name;
  final DateTime createdAt;
  final List<String> pagePaths;
  final bool hasFixed;
  final bool showsOriginal;

  /// The name of the folder the user has put it in.
  final String? folder;

  /// Set when the pages are printed photos. There is no PDF then.
  final PhotoAlbum? album;

  /// Whether the PDF came from outside the app and is still as it was then.
  final bool imported;

  bool get isAlbum => album != null;

  String originalOf(AlbumPhoto photo) =>
      p.join(directory.path, photo.originalName);

  String finishedOf(AlbumPhoto photo) =>
      p.join(directory.path, photo.finishedName);

  String get pdfPath => pdfPathIn(directory);

  String pdfPathIn(Directory directory) => p.join(
    directory.path,
    hasFixed && !showsOriginal
        ? DocumentStore.fixedPdfFileName
        : DocumentStore.pdfFileName,
  );

  /// The same version in another place. The pages are not looked for there.
  ScannedDocument movedTo(Directory directory) => ScannedDocument(
    directory: directory,
    name: name,
    createdAt: createdAt,
    pagePaths: pagePaths,
    hasFixed: hasFixed,
    showsOriginal: showsOriginal,
    folder: folder,
    album: album,
    imported: imported,
  );
}

/// One page of a document, counted from zero.
typedef PageRef = ({ScannedDocument document, int page});

/// Keeps scans in the app's private storage, one folder per document.
class DocumentStore {
  DocumentStore(
    this.root, {
    this.fix = fixPages,
    this.layOut = layOutCard,
    this.finish = finishPrint,
  });

  static const pdfFileName = 'belge.pdf';
  static const fixedPdfFileName = 'duzgun.pdf';
  // Raise the number when reading improves, so that old results are redone.
  static const _textVersion = 12;
  static const _metaFileName = 'bilgi.json';
  static const _pendingPrefix = '.yeni-';
  static const _replacedPrefix = '.eski-';

  final Directory root;
  final Future<FixedPages?> Function(List<String> paths) fix;
  final Future<FixedPages> Function(List<String> paths) layOut;
  final FinishPrintFunction finish;

  Future<List<ScannedDocument>> list() async {
    if (!await root.exists()) return [];
    final documents = <ScannedDocument>[];
    for (var entry in await root.list().toList()) {
      if (entry is! Directory) continue;
      final name = p.basename(entry.path);
      // Left over from a save that was interrupted.
      if (name.startsWith(_pendingPrefix)) continue;
      if (name.startsWith(_replacedPrefix)) {
        final whole = Directory(
          p.join(root.path, name.substring(_replacedPrefix.length)),
        );
        if (await whole.exists()) {
          await entry.delete(recursive: true);
          continue;
        }
        // The new pages did not get here in time, so the old ones still count.
        entry = await entry.rename(whole.path);
      }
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
  }) => _add(pdfPath, pagePaths, null, title, folder, now);

  /// Keeps a PDF from outside the app as it is, with a picture of every page.
  Future<ScannedDocument> importPdf({
    required String pdfPath,
    required List<String> pagePaths,
    required String name,
    String? folder,
    DateTime? now,
  }) => _add(pdfPath, pagePaths, name, '', folder, now);

  /// With a [name] the document counts as imported.
  Future<ScannedDocument> _add(
    String? pdfPath,
    List<String> pagePaths,
    String? name,
    String title,
    String? folder,
    DateTime? now,
  ) async {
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
        name ?? defaultName(createdAt, title),
        createdAt,
        false,
        folder,
        imported: name != null,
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

  /// Makes a new document from [pages] as they are shown now. The documents they
  /// come from stay as they are.
  Future<ScannedDocument> combine(
    List<PageRef> pages, {
    required String name,
    String? folder,
    DateTime? now,
  }) => _combine(pages, name: name, folder: folder, now: now);

  /// Makes a new document from the [pages] of [document]; that one stays as it
  /// is. Pages of an imported PDF stay as sharp as they are in it.
  Future<ScannedDocument> copyPages(
    ScannedDocument document,
    List<int> pages, {
    DateTime? now,
  }) async {
    Uint8List? pdf;
    if (document.imported) {
      final path = document.pdfPath, count = document.pagePaths.length;
      try {
        pdf = await _pickFrom(path, count, pages);
      } catch (error) {
        debugPrint('The new PDF is made of pictures: $error');
      }
    }
    return _combine(
      [for (final page in pages) (document: document, page: page)],
      name: '${document.name} (${pageList(pages)})',
      folder: document.folder,
      now: now,
      pdf: pdf,
    );
  }

  /// Makes a copy of [document] with [signature] on one [page]. [place] is
  /// measured in parts of the page's width and height.
  Future<ScannedDocument> addSigned(
    ScannedDocument document,
    int page,
    Signature signature,
    Rect place, {
    DateTime? now,
  }) async {
    const mark = ' (imzalı)';
    final signed = await signPage(document.pagePaths[page], signature, place);
    return _combine(
      [
        for (var i = 0; i < document.pagePaths.length; i++)
          (document: document, page: i),
      ],
      name: document.name.endsWith(mark)
          ? document.name
          : '${document.name}$mark',
      folder: document.folder,
      now: now,
      instead: (page: page, jpeg: signed),
    );
  }

  Future<ScannedDocument> _combine(
    List<PageRef> pages, {
    required String name,
    String? folder,
    DateTime? now,
    ({int page, Uint8List jpeg})? instead,
    Uint8List? pdf,
  }) async {
    final createdAt = now ?? DateTime.now();
    final id = createdAt.microsecondsSinceEpoch.toString();
    final pending = Directory(p.join(root.path, '$_pendingPrefix$id'));
    await pending.create(recursive: true);
    try {
      final texts = <String, (List<String>?, List<List<PageLine>>?)>{};
      for (final (:document, page: _) in pages) {
        texts[document.pdfPath] ??= (
          await savedText(document),
          await savedLines(document),
        );
      }
      final placed = <PdfPageSource>[];
      for (final (index, (:document, :page)) in pages.indexed) {
        final source = document.pagePaths[page];
        final image = p.join(pending.path, _pageName('sayfa', index));
        final layout = p.setExtension(image, '.pdf');
        final from = await _layoutOf(document, page);
        if (instead != null && instead.page == index) {
          await File(image).writeAsBytes(instead.jpeg);
          if (from != null) {
            await File(layout)
                .writeAsBytes(await onSamePaper(instead.jpeg, from));
          }
        } else {
          await File(source).copy(image);
          if (from != null) await File(from).copy(layout);
        }
        placed.add((image: image, layout: from == null ? null : layout));
      }
      await File(p.join(pending.path, pdfFileName))
          .writeAsBytes(pdf ?? await buildPdf(placed));
      await _writeMeta(
        pending,
        name,
        createdAt,
        false,
        folder,
        imported: pdf != null,
      );
      final made = (await _read(pending))!;
      // Where a page was not read yet, all are read later.
      final words = [
        for (final (:document, :page) in pages)
          texts[document.pdfPath]!.$1?.elementAtOrNull(page),
      ];
      final lines = [
        for (final (:document, :page) in pages)
          texts[document.pdfPath]!.$2?.elementAtOrNull(page),
      ];
      if (!words.contains(null)) {
        await saveText(
          made,
          words.nonNulls.toList(),
          lines.contains(null) ? null : lines.nonNulls.toList(),
        );
      }
      final marks = <String, Map<int, PageMarks>>{};
      for (final (:document, page: _) in pages) {
        marks[document.pdfPath] ??= await savedMarks(document);
      }
      await saveMarks(made, {
        for (final (index, (:document, :page)) in pages.indexed)
          index: ?marks[document.pdfPath]![page],
      });
      final saved = await pending.rename(p.join(root.path, id));
      return (await _read(saved))!;
    } catch (_) {
      if (await pending.exists()) await pending.delete(recursive: true);
      rethrow;
    }
  }

  /// The PDF that says more about a page than its picture does, or null.
  Future<String?> _layoutOf(ScannedDocument document, int page) async {
    final image = document.pagePaths[page];
    final own = p.setExtension(image, '.pdf');
    if (await File(own).exists()) return own;
    final single = document.pagePaths.length == 1;
    return single && await hasLayout(document.pdfPath, image)
        ? document.pdfPath
        : null;
  }

  /// The pages of [document] and what its PDF needs besides the pictures.
  Future<List<PdfPageSource>> pdfPages(ScannedDocument document) async => [
    for (final (index, image) in document.pagePaths.indexed)
      (image: image, layout: await _layoutOf(document, index)),
  ];

  /// Keeps only the pages of [document] named in [order], in that order. The
  /// corrected version and the original scan change together.
  Future<ScannedDocument> arrange(
    ScannedDocument document,
    List<int> order,
  ) async {
    final id = p.basename(document.directory.path);
    final pending = Directory(p.join(root.path, '$_pendingPrefix$id'));
    if (await pending.exists()) await pending.delete(recursive: true);
    await pending.create(recursive: true);
    try {
      final count = document.pagePaths.length;
      for (final original in [true, if (document.hasFixed) false]) {
        final version = (await _read(document.directory, original: original))!;
        // Of a card, the original has two pages and the other version one.
        final pages = version.pagePaths.length == count
            ? order
            : [for (var i = 0; i < version.pagePaths.length; i++) i];
        final target = version.pdfPathIn(pending);
        final placed = <PdfPageSource>[];
        for (final (index, page) in pages.indexed) {
          final image = p.join(
            pending.path,
            _pageName(original ? 'sayfa' : 'duzgun', index),
          );
          await File(version.pagePaths[page]).copy(image);
          final from = await _layoutOf(version, page);
          final layout = from == null ? null : p.setExtension(image, '.pdf');
          if (from != null) await File(from).copy(layout!);
          placed.add((image: image, layout: layout));
        }
        await File(target).writeAsBytes(await buildPdf(placed));
        final marks = await savedMarks(version);
        await saveMarks(version.movedTo(pending), {
          for (final (index, page) in pages.indexed) index: ?marks[page],
        });
        final words = await savedText(version);
        if (words == null || words.length != version.pagePaths.length) continue;
        final lines = await savedLines(version);
        await saveText(version.movedTo(pending), [
          for (final page in pages) words[page],
        ], lines == null ? null : [for (final page in pages) lines[page]]);
      }
      await _writeMeta(
        pending,
        document.name,
        document.createdAt,
        document.showsOriginal,
        document.folder,
      );
      final receipts = await savedReceipts(document);
      if (receipts.isNotEmpty) {
        await _writeReceipts(pending, {
          for (final (index, page) in order.indexed) index: ?receipts[page],
        });
      }
      final old = Directory(p.join(root.path, '$_replacedPrefix$id'));
      if (await old.exists()) await old.delete(recursive: true);
      await Directory(document.directory.path).rename(old.path);
      try {
        await pending.rename(document.directory.path);
      } catch (_) {
        await old.rename(document.directory.path);
        rethrow;
      }
      await old.delete(recursive: true);
      return (await _read(document.directory))!;
    } catch (_) {
      if (await pending.exists()) await pending.delete(recursive: true);
      rethrow;
    }
  }

  /// Makes an empty album for printed photos.
  Future<ScannedDocument> createAlbum({
    required String name,
    required PhotoAlbum album,
    String? folder,
    DateTime? now,
  }) async {
    final createdAt = now ?? DateTime.now();
    final directory = Directory(
      p.join(root.path, '${createdAt.microsecondsSinceEpoch}'),
    );
    await directory.create(recursive: true);
    await _writeMeta(directory, name, createdAt, false, folder, album: album);
    return (await _read(directory))!;
  }

  /// Adds the photo at [original], a temporary file. It is safe on the phone
  /// once this is done, so that a long series cannot get lost.
  /// The photo lies between [corners] in it, or fills it without them.
  Future<ScannedDocument> addPhoto(
    ScannedDocument document,
    String original, {
    List<double>? corners,
    bool sure = true,
  }) => _changeAlbum(document, (now) async {
    final album = now.album!;
    final photo = AlbumPhoto(id: album.last + 1, corners: corners, sure: sure);
    await File(original).copy(now.originalOf(photo));
    await finish(
      now.originalOf(photo),
      album.wishFor(photo),
      now.finishedOf(photo),
    );
    return album.copyWith(last: photo.id, photos: [...album.photos, photo]);
  });

  /// Turns [photo], switches the renewed colours on and off, or cuts it out
  /// between other [corners].
  Future<ScannedDocument> changePhoto(
    ScannedDocument document,
    AlbumPhoto photo, {
    int? turns,
    bool? plain,
    List<double>? corners,
  }) => _changeAlbum(document, (now) async {
    final album = now.album!;
    final changed = photo.changed(turns: turns, plain: plain, corners: corners);
    await finish(
      now.originalOf(photo),
      album.wishFor(changed),
      now.finishedOf(changed),
    );
    return album.withPhoto(changed);
  });

  /// Brings all photos of an album to another size.
  Future<ScannedDocument> resizeAlbum(
    ScannedDocument document,
    PrintSize size, {
    void Function(int done)? onDone,
  }) => _changeAlbum(document, (now) async {
    final album = now.album!.copyWith(size: size);
    final photos = <AlbumPhoto>[];
    for (final old in album.photos) {
      final photo = old.changed();
      await finish(
        now.originalOf(photo),
        album.wishFor(photo),
        now.finishedOf(photo),
      );
      photos.add(photo);
      onDone?.call(photos.length);
    }
    return album.copyWith(photos: photos);
  });

  Future<ScannedDocument> removePhoto(
    ScannedDocument document,
    AlbumPhoto photo,
  ) => _changeAlbum(document, (now) async {
    final album = now.album!;
    return album.copyWith(
      photos: [
        for (final other in album.photos)
          if (other.id != photo.id) other,
      ],
    );
  });

  /// Remembers where the gallery keeps [photo].
  Future<ScannedDocument> noteInGallery(
    ScannedDocument document,
    AlbumPhoto photo,
    String place,
  ) => _changeAlbum(
    document,
    (now) async => now.album!.withPhoto(photo.savedAt(place)),
  );

  Future<void> _albumWork = Future.value();

  /// One change after the other, each on what the last one has left. Files that
  /// no photo needs any more go last, when the new state is safe.
  Future<ScannedDocument> _changeAlbum(
    ScannedDocument document,
    Future<PhotoAlbum> Function(ScannedDocument now) change,
  ) {
    final work = _albumWork.then((_) async {
      final now = (await _read(document.directory))!;
      final album = await change(now);
      await _writeMeta(
        now.directory,
        now.name,
        now.createdAt,
        false,
        now.folder,
        album: album,
      );
      final changed = (await _read(now.directory))!;
      final needed = {
        for (final photo in album.photos) ...[
          photo.originalName,
          photo.finishedName,
        ],
      };
      await for (final file in now.directory.list()) {
        final name = p.basename(file.path);
        if (_photoName.hasMatch(name) && !needed.contains(name)) {
          await file.delete();
        }
      }
      return changed;
    });
    _albumWork = work.then((_) {}, onError: (_) {});
    return work;
  }

  static final _photoName = RegExp(r'^(foto|hazir)_\d+(_\d+)?\.jpg(\.tmp)?$');

  /// How many pixels the picture of a page has, or null when it is unreadable.
  Future<Size?> pageSize(String path) async {
    try {
      final buffer = await ImmutableBuffer.fromFilePath(path);
      final picture = await ImageDescriptor.encoded(buffer);
      final size = Size(picture.width.toDouble(), picture.height.toDouble());
      picture.dispose();
      buffer.dispose();
      return size;
    } catch (error) {
      debugPrint('Unreadable page $path: $error');
      return null;
    }
  }

  static const _receiptsName = 'fisler.json';

  /// The receipts on the pages of [document] that the user has corrected, by
  /// page.
  Future<Map<int, Receipt>> savedReceipts(ScannedDocument document) async {
    final file = File(p.join(document.directory.path, _receiptsName));
    if (!await file.exists()) return {};
    try {
      final json =
          jsonDecode(await file.readAsString()) as Map<String, Object?>;
      return {
        for (final MapEntry(:key, :value) in json.entries)
          int.parse(key): Receipt.fromJson(value! as Map<String, Object?>),
      };
    } catch (error) {
      debugPrint('Unreadable receipts in ${file.path}: $error');
      return {};
    }
  }

  /// Adds [receipts] to those that were kept before.
  Future<void> saveReceipts(
    ScannedDocument document,
    Map<int, Receipt> receipts,
  ) async => _writeReceipts(document.directory, {
    ...await savedReceipts(document),
    ...receipts,
  });

  Future<void> _writeReceipts(Directory folder, Map<int, Receipt> receipts) =>
      _replace(
        File(p.join(folder.path, _receiptsName)),
        jsonEncode({
          for (final MapEntry(:key, :value) in receipts.entries)
            '$key': value.toJson(),
        }),
      );

  File _marksFile(ScannedDocument document) =>
      File('${p.withoutExtension(document.pdfPath)}.notlar.json');

  /// What the user has drawn and noted on the version of [document] now shown,
  /// by page.
  Future<Map<int, PageMarks>> savedMarks(ScannedDocument document) async {
    final file = _marksFile(document);
    if (document.isAlbum || !await file.exists()) return {};
    try {
      final json =
          jsonDecode(await file.readAsString()) as Map<String, Object?>;
      return {
        for (final MapEntry(:key, :value) in json.entries)
          int.parse(key): PageMarks.fromJson(value! as Map<String, Object?>),
      };
    } catch (error) {
      debugPrint('Unreadable marks in ${file.path}: $error');
      return {};
    }
  }

  Future<void> saveMarks(
    ScannedDocument document,
    Map<int, PageMarks> marks,
  ) async {
    final file = _marksFile(document);
    final some = {
      for (final MapEntry(:key, :value) in marks.entries)
        if (!value.isEmpty) '$key': value.toJson(),
    };
    if (some.isNotEmpty) return _replace(file, jsonEncode(some));
    if (await file.exists()) await file.delete();
  }

  File _placeFile(ScannedDocument document) =>
      File(p.join(document.directory.path, 'kalinan.txt'));

  /// The page on which the user left [document], counted from zero.
  Future<int> lastPage(ScannedDocument document) async {
    try {
      return int.parse(await _placeFile(document).readAsString());
    } catch (_) {
      return 0;
    }
  }

  Future<void> saveLastPage(ScannedDocument document, int page) async {
    try {
      await _replace(_placeFile(document), '$page');
    } on FileSystemException catch (error) {
      // Only a comfort; the document itself is not touched.
      debugPrint('The page was not noted: $error');
    }
  }

  File get _nightFile => File(p.join(root.path, 'gece.txt'));

  /// Whether the user has switched on the night view.
  Future<bool> night() async {
    try {
      return await _nightFile.exists();
    } catch (_) {
      return false;
    }
  }

  Future<void> saveNight(bool night) async {
    if (night) {
      await root.create(recursive: true);
      await _nightFile.writeAsString('1');
    } else if (await _nightFile.exists()) {
      await _nightFile.delete();
    }
  }

  File get _signatureFile => File(p.join(root.path, 'imza.json'));

  /// The signature the user drew last. It stays on this phone and does not go
  /// into backups.
  Future<Signature?> signature() async {
    try {
      return Signature.fromJson(
        jsonDecode(await _signatureFile.readAsString()) as Map<String, Object?>,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> saveSignature(Signature signature) =>
      _replace(_signatureFile, jsonEncode(signature.toJson()));

  File get _lookFile => File(p.join(root.path, 'gorunum.json'));

  /// How the user had the list of documents last. Not part of backups.
  Future<ListLook> listLook() async {
    try {
      final json =
          jsonDecode(await _lookFile.readAsString()) as Map<String, Object?>;
      return (
        order: DocumentOrder.values.byName(json['order']! as String),
        grid: json['grid'] == true,
      );
    } catch (_) {
      return defaultLook;
    }
  }

  Future<void> saveListLook(ListLook look) async {
    await root.create(recursive: true);
    await _replace(
      _lookFile,
      jsonEncode({'order': look.order.name, 'grid': look.grid}),
    );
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
      imported: document.imported,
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
    album: document.album,
    imported: document.imported,
  );

  /// Puts [document] into the folder of that name, or into none.
  Future<void> moveTo(ScannedDocument document, String? folder) => _writeMeta(
    document.directory,
    document.name,
    document.createdAt,
    document.showsOriginal,
    folder,
    album: document.album,
    imported: document.imported,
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
    String? folder, {
    PhotoAlbum? album,
    bool imported = false,
  }) async {
    final target = p.join(dir.path, _metaFileName);
    final temp = File('$target.tmp');
    await temp.writeAsString(
      jsonEncode({
        'name': name,
        'createdAt': createdAt.toIso8601String(),
        'showsOriginal': showsOriginal,
        'folder': ?folder,
        'album': ?album?.toJson(),
        if (imported) 'imported': true,
      }),
      flush: true,
    );
    await temp.rename(target);
  }

  Future<ScannedDocument?> _readAlbum(Directory dir) async {
    try {
      final meta = jsonDecode(
        await File(p.join(dir.path, _metaFileName)).readAsString(),
      );
      final album = PhotoAlbum.fromJson(meta['album'] as Map<String, Object?>);
      return ScannedDocument(
        directory: dir,
        name: meta['name'] as String,
        createdAt: DateTime.parse(meta['createdAt'] as String),
        folder: meta['folder'] as String?,
        album: album,
        pagePaths: [
          for (final photo in album.photos)
            p.join(dir.path, photo.finishedName),
        ],
      );
    } catch (_) {
      return null;
    }
  }

  /// With [original], one version whatever the user has chosen.
  Future<ScannedDocument?> _read(Directory dir, {bool? original}) async {
    if (!await File(p.join(dir.path, pdfFileName)).exists()) {
      return _readAlbum(dir);
    }

    // A scan with unreadable details is still shown, so it is never lost.
    final id = int.tryParse(p.basename(dir.path));
    var createdAt = id == null
        ? (await dir.stat()).modified
        : DateTime.fromMicrosecondsSinceEpoch(id);
    var name = defaultName(createdAt);
    var showsOriginal = false;
    String? folder;
    var imported = false;
    try {
      final meta = jsonDecode(
        await File(p.join(dir.path, _metaFileName)).readAsString(),
      );
      createdAt = DateTime.parse(meta['createdAt'] as String);
      name = meta['name'] as String;
      // Missing in documents saved by version 1.0.
      showsOriginal = meta['showsOriginal'] == true;
      folder = meta['folder'] as String?;
      imported = meta['imported'] == true;
    } catch (_) {
      // Keep the values derived from the folder.
    }

    if (original != null) showsOriginal = original;
    final hasFixed = await File(p.join(dir.path, fixedPdfFileName)).exists();
    final prefix = hasFixed && !showsOriginal ? 'duzgun_' : 'sayfa_';
    final pages = [
      await for (final file in dir.list())
        if (file is File &&
            p.basename(file.path).startsWith(prefix) &&
            p.extension(file.path) == '.jpg')
          file.path,
    ]..sort();
    return ScannedDocument(
      directory: dir,
      name: name,
      createdAt: createdAt,
      pagePaths: pages,
      hasFixed: hasFixed,
      showsOriginal: showsOriginal,
      folder: folder,
      imported: imported,
    );
  }
}

Future<Uint8List> _pickFrom(String path, int count, List<int> pages) =>
    Isolate.run(
      () async => pickPages(await File(path).readAsBytes(), count, pages),
    );

/// The numbers of [pages], which count from zero, in few words: "sayfa 2, 5-7".
String pageList(List<int> pages) {
  final parts = <String>[];
  for (var i = 0; i < pages.length; i++) {
    final first = i;
    while (i + 1 < pages.length && pages[i + 1] == pages[i] + 1) {
      i++;
    }
    parts.add(
      first == i ? '${pages[i] + 1}' : '${pages[first] + 1}-${pages[i] + 1}',
    );
  }
  return parts.length > 4
      ? '${pages.length} sayfa'
      : 'sayfa ${parts.join(', ')}';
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
