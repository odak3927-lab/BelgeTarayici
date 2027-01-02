import 'dart:async';
import 'dart:io';

import 'package:belge_tarayici/backup.dart';
import 'package:belge_tarayici/card_page.dart';
import 'package:belge_tarayici/document_order.dart';
import 'package:belge_tarayici/document_store.dart';
import 'package:belge_tarayici/main.dart';
import 'package:belge_tarayici/page_lines.dart';
import 'package:belge_tarayici/page_marks.dart';
import 'package:belge_tarayici/page_viewer.dart';
import 'package:belge_tarayici/pdf_import.dart';
import 'package:belge_tarayici/photo_album.dart';
import 'package:belge_tarayici/receipt.dart';
import 'package:belge_tarayici/received_files.dart';
import 'package:belge_tarayici/scanner.dart';
import 'package:belge_tarayici/share.dart';
import 'package:belge_tarayici/signature.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

/// Keeps documents in memory, because widget tests cannot wait for real files.
class FakeStore extends DocumentStore {
  FakeStore() : super(Directory('/yok'));

  final documents = <ScannedDocument>[];

  @override
  Future<List<ScannedDocument>> list() async => [...documents];

  @override
  Future<ScannedDocument> add({
    required String? pdfPath,
    required List<String> pagePaths,
    String title = 'Tarama',
    String? folder,
    DateTime? now,
  }) async {
    final document = ScannedDocument(
      directory: Directory('/yok/${documents.length}'),
      name: '$title ${documents.length + 1}',
      createdAt: DateTime(2026, 12, 26),
      pagePaths: pagePaths,
      folder: folder,
    );
    documents.add(document);
    return document;
  }

  @override
  Future<ScannedDocument> createAlbum({
    required String name,
    required PhotoAlbum album,
    String? folder,
    DateTime? now,
  }) async {
    final document = ScannedDocument(
      directory: Directory('/yok/${documents.length}'),
      name: name,
      createdAt: DateTime(2026, 12, 26),
      pagePaths: const ['/f1.jpg'],
      folder: folder,
      album: PhotoAlbum(
        size: album.size,
        year: album.year,
        photos: const [AlbumPhoto(id: 1)],
      ),
    );
    documents.add(document);
    return document;
  }

  @override
  Future<ScannedDocument> importPdf({
    required String pdfPath,
    required List<String> pagePaths,
    required String name,
    String? folder,
    DateTime? now,
  }) async {
    final document = ScannedDocument(
      directory: Directory('/yok/${documents.length}'),
      name: name,
      createdAt: DateTime(2026, 12, 31),
      pagePaths: pagePaths,
      folder: folder,
      imported: true,
    );
    documents.add(document);
    return document;
  }

  bool fixFails = false;
  final texts = <String, List<String>>{};

  @override
  Future<List<String>?> savedText(ScannedDocument document) async =>
      texts[document.pdfPath];

  @override
  Future<List<String>?> searchText(ScannedDocument document) =>
      savedText(document);

  @override
  Future<void> saveText(
    ScannedDocument document,
    List<String> pages, [
    List<List<PageLine>>? lines,
  ]) async {
    texts[document.pdfPath] = [...pages];
    if (lines != null) this.lines[document.pdfPath] = lines;
  }

  final lines = <String, List<List<PageLine>>>{};

  @override
  Future<List<List<PageLine>>?> savedLines(ScannedDocument document) async =>
      lines[document.pdfPath];

  ScannedDocument _change(
    ScannedDocument old, {
    String? name,
    bool? original,
    String? Function()? folder,
  }) {
    final changed = ScannedDocument(
      directory: old.directory,
      name: name ?? old.name,
      createdAt: old.createdAt,
      pagePaths: old.pagePaths,
      hasFixed: true,
      showsOriginal: original ?? old.showsOriginal,
      folder: folder == null ? old.folder : folder(),
    );
    final index = documents.indexWhere(
      (other) => other.directory.path == old.directory.path,
    );
    return documents[index] = changed;
  }

  @override
  Future<ScannedDocument> addFixed(ScannedDocument document) async {
    if (fixFails) throw Exception('fix');
    return _change(document);
  }

  final arranged = <List<int>>[];
  final signings = <(int, Rect)>[];
  Signature? drawn;

  @override
  Future<ScannedDocument> arrange(
    ScannedDocument document,
    List<int> order,
  ) async {
    arranged.add(order);
    final changed = ScannedDocument(
      directory: document.directory,
      name: document.name,
      createdAt: document.createdAt,
      pagePaths: [for (final page in order) document.pagePaths[page]],
    );
    documents[documents.indexWhere(
          (other) => other.directory.path == document.directory.path,
        )] =
        changed;
    return changed;
  }

  @override
  Future<ScannedDocument> combine(
    List<PageRef> pages, {
    required String name,
    String? folder,
    DateTime? now,
  }) => add(
    pdfPath: null,
    pagePaths: [
      for (final (:document, :page) in pages)
        '${document.directory.path}${document.pagePaths[page]}',
    ],
    title: 'Birleşik',
    folder: folder,
  );

  @override
  Future<ScannedDocument> addSigned(
    ScannedDocument document,
    int page,
    Signature signature,
    Rect place, {
    DateTime? now,
  }) {
    signings.add((page, place));
    return add(pdfPath: null, pagePaths: document.pagePaths, title: 'İmzalı');
  }

  final marks = <String, Map<int, PageMarks>>{};

  @override
  Future<Map<int, PageMarks>> savedMarks(ScannedDocument document) async =>
      marks[document.pdfPath] ?? {};

  @override
  Future<void> saveMarks(
    ScannedDocument document,
    Map<int, PageMarks> marks,
  ) async => this.marks[document.pdfPath] = {...marks};

  final places = <String, int>{};

  @override
  Future<int> lastPage(ScannedDocument document) async =>
      places[document.directory.path] ?? 0;

  @override
  Future<void> saveLastPage(ScannedDocument document, int page) async =>
      places[document.directory.path] = page;

  bool dark = false;

  @override
  Future<void> saveNight(bool night) async => dark = night;

  final copied = <List<int>>[];

  @override
  Future<ScannedDocument> copyPages(
    ScannedDocument document,
    List<int> pages, {
    DateTime? now,
  }) {
    copied.add(pages);
    return add(
      pdfPath: null,
      pagePaths: [for (final page in pages) document.pagePaths[page]],
      title: 'Seçilen',
    );
  }

  final receipts = <String, Map<int, Receipt>>{};

  @override
  Future<Map<int, Receipt>> savedReceipts(ScannedDocument document) async =>
      receipts[document.directory.path] ?? {};

  @override
  Future<void> saveReceipts(
    ScannedDocument document,
    Map<int, Receipt> receipts,
  ) async => (this.receipts[document.directory.path] ??= {}).addAll(receipts);

  @override
  Future<Size?> pageSize(String path) async => const Size(100, 140);

  @override
  Future<Signature?> signature() async => drawn;

  @override
  Future<void> saveSignature(Signature signature) async => drawn = signature;

  final cards = <List<String>>[];

  @override
  Future<ScannedDocument> addCardPage(ScannedDocument document) async {
    cards.add(document.pagePaths);
    return _change(document);
  }

  @override
  Future<ScannedDocument> showOriginal(
    ScannedDocument document,
    bool original,
  ) async => _change(document, original: original);

  @override
  Future<void> rename(ScannedDocument document, String name) async =>
      _change(document, name: name);

  @override
  Future<void> moveTo(ScannedDocument document, String? folder) async =>
      _change(document, folder: () => folder);

  ListLook look = defaultLook;

  @override
  Future<ListLook> listLook() async => look;

  @override
  Future<void> saveListLook(ListLook look) async => this.look = look;

  DateTime? backedUp;

  @override
  Future<DateTime?> lastBackup() async => backedUp;

  @override
  Future<void> noteBackup(DateTime time) async => backedUp = time;

  @override
  Future<Directory> prepareRestore() async => Directory('/yok/yedek');

  @override
  Future<void> dropRestore(Directory folder) async {}

  @override
  Future<({int added, int kept})> finishRestore(Directory folder) async {
    await add(pdfPath: null, pagePaths: ['/1.jpg'], title: 'Yedekten');
    return (added: 1, kept: 2);
  }

  @override
  Future<void> delete(ScannedDocument document) async =>
      documents.remove(document);
}

class FakeSharing implements Sharing {
  final shared = <String>[];

  @override
  Future<void> pdfs(
    List<ScannedDocument> documents, [
    Future<Uint8List?> Function(ScannedDocument document)? make,
  ]) async => shared.add('pdf ${documents.map((d) => d.name).join(', ')}');

  @override
  Future<void> word(ScannedDocument document, Uint8List file) async =>
      shared.add('word ${document.name}');

  @override
  Future<void> table(Uint8List file, String name) async =>
      shared.add('tablo $name');

  @override
  Future<void> images(
    ScannedDocument document, [
    Future<Uint8List?> Function(int page)? make,
  ]) async => shared.add('resim ${document.name}');

  @override
  Future<void> text(String text) async => shared.add('metin $text');
}

class FakeInbox implements Inbox {
  final images = <String>[];
  final pdfs = <({String path, String name})>[];
  int unreadable = 0;
  void Function()? onArrival;

  @override
  void listen(void Function() onArrival) => this.onArrival = onArrival;

  @override
  void stopListening() => onArrival = null;

  @override
  Future<int> waiting() async => images.length + pdfs.length + unreadable;

  @override
  Future<ReceivedFiles> take() async {
    final files = (
      folder: Directory('/yok/gelen'),
      images: [...images],
      pdfs: [...pdfs],
      unreadable: unreadable,
    );
    images.clear();
    pdfs.clear();
    unreadable = 0;
    return files;
  }

  @override
  Future<ImportedPdf> openPdf(
    ({String path, String name}) pdf,
    void Function(int done, int all) onPage,
  ) async => pdf.name == 'şifreli'
      ? throw const PdfImportProblem('Bu PDF şifreli.')
      : (
          folder: Directory('/yok/pdf'),
          pdfPath: pdf.path,
          pagePaths: ['/1.jpg'],
          name: pdf.name,
        );
}

class FakeBackup implements Backup {
  bool chooses = true;
  bool fails = false;

  Future<bool> _answer() async => fails ? throw Exception('yedek') : chooses;

  @override
  Future<bool> save(Directory root, String name) => _answer();

  @override
  Future<bool> load(Directory target) => _answer();
}

void main() {
  test('gives documents of the same name different files', () {
    ScannedDocument named(String name, int id) => ScannedDocument(
      directory: Directory('/$id'),
      name: name,
      createdAt: DateTime(2026),
      pagePaths: const [],
      hasFixed: false,
      showsOriginal: false,
    );
    expect(
      pdfNames([
        named('Fatura', 1),
        named('fatura', 2),
        named('Fatura', 3),
        named('Not', 4),
      ]).values,
      ['Fatura.pdf', 'fatura (2).pdf', 'Fatura (3).pdf', 'Not.pdf'],
    );
  });

  late FakeStore store;
  late FakeSharing sharing;
  late FakeBackup backup;
  late FakeInbox inbox;
  final readPages = <String>[];
  String? problem;
  Completer<void>? reading;

  setUp(() {
    reading = null;
    store = FakeStore();
    sharing = FakeSharing();
    backup = FakeBackup();
    inbox = FakeInbox();
    readPages.clear();
    problem = null;
  });

  Future<void> start(
    WidgetTester tester,
    ScanFunction scan, {
    CardShots? card = (paths: const [], otherScanner: true),
    ImportPdfFunction? importPdf,
  }) async {
    await tester.pumpWidget(
      BelgeTarayiciApp(
        store: store,
        scan: scan,
        captureCard: (_) async => card,
        sharing: sharing,
        backup: backup,
        inbox: inbox,
        takePhotos: (_, _, openAlbum, {album}) => openAlbum(),
        importPdf: importPdf ?? (_) async => null,
        readPage: (path) async {
          readPages.add(path);
          await reading?.future;
          return (
            text: 'yazı $path',
            lines: [PageLine('yazı $path', 0, 0, 90, 10)],
            problem: problem,
          );
        },
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<ScanResult?> twoPages(ScanKind kind) async =>
      (pdfPath: '/a.pdf', pagePaths: ['/1.jpg', '/2.jpg']);

  Future<void> choose(WidgetTester tester, String action) async {
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    await tester.tap(find.text(action));
    await tester.pumpAndSettle();
  }

  testWidgets('a scan is saved, opened and listed', (tester) async {
    await start(tester, twoPages);
    expect(find.textContaining('Henüz belge yok'), findsOneWidget);
    await tester.tap(find.text('Tara'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Paylaş'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('Tarama 1'), findsOneWidget);
    expect(find.textContaining('2 sayfa'), findsOneWidget);
  });

  Future<void> safety(WidgetTester tester, String action, String yes) async {
    await tester.tap(find.byTooltip('Yedek ve görünüm'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(action));
    await tester.pumpAndSettle();
    if (find.text(yes).evaluate().isEmpty) return;
    await tester.tap(find.text(yes));
    await tester.pumpAndSettle();
  }

  testWidgets('backs up all documents and says when', (tester) async {
    await start(tester, twoPages);
    await safety(tester, 'Yedekle', 'Yer seç');
    expect(find.text('Yedeklenecek belge yok.'), findsOneWidget);
    await store.add(pdfPath: null, pagePaths: ['/1.jpg']);
    await start(tester, twoPages);
    await tester.tap(find.text('Tara'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    backup.chooses = false;
    await safety(tester, 'Yedekle', 'Yer seç');
    expect(store.backedUp, isNull);
    backup
      ..chooses = true
      ..fails = true;
    await safety(tester, 'Yedekle', 'Yer seç');
    expect(find.textContaining('Yedek alınamadı'), findsOneWidget);
    expect(store.backedUp, isNull);
    backup.fails = false;
    await safety(tester, 'Yedekle', 'Yer seç');
    expect(find.text('2 belge yedeklendi.'), findsOneWidget);
    await tester.tap(find.byTooltip('Yedek ve görünüm'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Son yedek:'), findsOneWidget);
  });

  testWidgets('restores a backup into the list', (tester) async {
    await start(tester, twoPages);
    backup.fails = true;
    await safety(tester, 'Yedekten geri yükle', 'Dosya seç');
    expect(find.textContaining('Geri yüklenemedi'), findsOneWidget);
    backup.fails = false;
    await safety(tester, 'Yedekten geri yükle', 'Dosya seç');
    expect(
      find.text('1 belge geri yüklendi. 2 belge zaten telefondaydı.'),
      findsOneWidget,
    );
    expect(find.text('Yedekten 1'), findsOneWidget);
  });

  testWidgets('puts both sides of a card in one document', (tester) async {
    final kinds = <ScanKind>[];
    var side = 0;
    await start(tester, (kind) async {
      kinds.add(kind);
      // The user backs out of the back side once.
      if (++side == 2) return null;
      return (pdfPath: null, pagePaths: ['/$side.jpg']);
    });
    await tester.tap(find.text('Kimlik'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Arka yüzü çek'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Arka yüzü çek'));
    await tester.pumpAndSettle();
    expect(kinds, everyElement(ScanKind.cardSide));
    expect(store.cards, [
      ['/1.jpg', '/3.jpg'],
    ]);
    expect(find.text('Kimlik 1'), findsOneWidget);
  });

  testWidgets('saves a card taken with the framed camera', (tester) async {
    await start(
      tester,
      (kind) async => throw StateError('$kind'),
      card: (paths: ['/on.jpg', '/arka.jpg'], otherScanner: false),
    );
    await tester.tap(find.text('Kimlik'));
    await tester.pumpAndSettle();
    expect(store.cards, [
      ['/on.jpg', '/arka.jpg'],
    ]);
  });

  testWidgets('a card can have only a front', (tester) async {
    await start(tester, (_) async => (pdfPath: null, pagePaths: ['/on.jpg']));
    await tester.tap(find.text('Kimlik'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yalnızca ön yüz'));
    await tester.pumpAndSettle();
    expect(store.cards, [
      ['/on.jpg'],
    ]);
  });

  testWidgets('text and gallery buttons', (tester) async {
    final kinds = <ScanKind>[];
    await start(tester, (kind) async {
      kinds.add(kind);
      return (pdfPath: null, pagePaths: ['/1.jpg']);
    });
    await tester.tap(find.text('Metin'));
    await tester.pumpAndSettle();
    expect(find.text('yazı /1.jpg'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('İçe aktar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Galeriden resim'));
    await tester.pumpAndSettle();
    expect(kinds, [ScanKind.document, ScanKind.gallery]);
    expect(store.documents, hasLength(2));
    expect(store.cards, isEmpty);
  });

  testWidgets('takes in a PDF and shares it as it was', (tester) async {
    Future<void> bring() async {
      await tester.tap(find.text('İçe aktar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('PDF dosyası'));
      await tester.pumpAndSettle();
    }

    ImportedPdf? chosen;
    Object? problem;
    await start(
      tester,
      twoPages,
      importPdf: (onPage) async {
        onPage(0, 2);
        if (problem case final problem?) throw problem;
        return chosen;
      },
    );
    await bring();
    expect(store.documents, isEmpty);
    expect(find.byType(SnackBar), findsNothing);
    problem = const PdfImportProblem('Bu PDF şifreli.');
    await bring();
    expect(find.text('Bu PDF şifreli.'), findsOneWidget);
    problem = Exception('dolu');
    await bring();
    expect(find.textContaining('PDF alınamadı'), findsOneWidget);
    problem = null;
    chosen = (
      folder: Directory('/yok/gecici'),
      pdfPath: '/a.pdf',
      pagePaths: ['/1.jpg', '/2.jpg'],
      name: 'Kira sözleşmesi',
    );
    await bring();
    expect(store.documents.single.name, 'Kira sözleşmesi');
    readPages.clear();
    // Opened at once, and nothing has to be read before sharing.
    await tester.tap(find.byTooltip('Paylaş'));
    await tester.pumpAndSettle();
    expect(sharing.shared, ['pdf Kira sözleşmesi']);
    expect(readPages, isEmpty);
  });

  testWidgets('takes in what other apps send', (tester) async {
    // The app was started by sending it two pictures.
    inbox.images.addAll(['/a.jpg', '/b.jpg']);
    final scan = Completer<ScanResult?>();
    await start(tester, (_) => scan.future);
    expect(store.documents.single.pagePaths, ['/a.jpg', '/b.jpg']);
    expect(store.documents.single.hasFixed, isTrue);
    expect(find.byTooltip('Paylaş'), findsOneWidget);

    // While a document is open.
    inbox.pdfs.add((path: '/f.pdf', name: 'Fatura'));
    inbox.onArrival!();
    await tester.pumpAndSettle();
    expect(store.documents.last.imported, isTrue);
    expect(find.text('Fatura'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    // During a scan it waits, and nothing gets lost.
    await tester.tap(find.text('Tara'));
    await tester.pump();
    inbox.pdfs.addAll([
      (path: '/1.pdf', name: 'bir'),
      (path: '/2.pdf', name: 'şifreli'),
      (path: '/3.pdf', name: 'üç'),
    ]);
    inbox.onArrival!();
    await tester.pump();
    expect(store.documents, hasLength(2));
    scan.complete(null);
    await tester.pumpAndSettle();
    expect([for (final d in store.documents.skip(2)) d.name], ['bir', 'üç']);

    inbox.unreadable = 1;
    inbox.onArrival!();
    await tester.pumpAndSettle();
    expect(store.documents, hasLength(4));
  });

  testWidgets('switches to the original scan and back', (tester) async {
    await start(tester, twoPages);
    await tester.tap(find.text('Tara'));
    await tester.pumpAndSettle();
    await choose(tester, 'Orijinal taramaya dön');
    expect(store.documents.single.showsOriginal, isTrue);
    await choose(tester, 'Düzeltilmiş hâline dön');
    expect(store.documents.single.showsOriginal, isFalse);
  });

  testWidgets('reads, copies and shares the text once', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await start(tester, twoPages);
    await tester.tap(find.text('Tara'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Metne çevir'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tümünü kopyala'));
    await tester.pumpAndSettle();
    expect(copied, 'yazı /1.jpg\n\nyazı /2.jpg');
    await tester.tap(find.byTooltip('Metni paylaş'));
    expect(sharing.shared, ['metin $copied']);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Metne çevir'));
    await tester.pumpAndSettle();
    expect(find.text(copied!), findsOneWidget);
    expect(readPages, hasLength(2));
  });

  testWidgets('finds documents by the words inside them', (tester) async {
    await store.add(pdfPath: null, pagePaths: ['/1.jpg', '/2.jpg']);
    await store.add(pdfPath: null, pagePaths: ['/3.jpg'], title: 'Fatura');
    store.texts[store.documents.first.pdfPath] = [
      'Giriş',
      'Bu sözleşme on iki ay için İstanbul’da yapıldı.',
    ];
    await start(tester, twoPages);
    // Only the text that was missing is read.
    expect(readPages, ['/3.jpg']);
    expect(store.texts, hasLength(2));

    await tester.enterText(find.byType(TextField), 'istanbul sozlesme');
    await tester.pumpAndSettle();
    expect(find.text('Tarama 1'), findsOneWidget);
    expect(find.text('Fatura 2'), findsNothing);
    expect(
      find.textContaining('Sayfa 2: Bu sözleşme', findRichText: true),
      findsOneWidget,
    );
    await tester.tap(find.text('Tarama 1'));
    await tester.pumpAndSettle();
    expect(tester.widget<PageViewer>(find.byType(PageViewer)).startPage, 1);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'fatura yazı');
    await tester.pumpAndSettle();
    expect(find.text('Fatura 2'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'yok böyle');
    await tester.pumpAndSettle();
    expect(find.textContaining('bulunamadı'), findsOneWidget);

    // Back ends the search and then leaves the folder, not the app.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('yok böyle'), findsNothing);
    expect(find.text('Yeni klasör'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'fatura');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Aramayı temizle'));
    await tester.pumpAndSettle();
    expect(find.text('Yeni klasör'), findsOneWidget);
    await tester.tap(find.text('Yeni klasör'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Boş');
    await tester.tap(find.text('Kaydet'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Belgeler ('), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.textContaining('Belgeler ('), findsOneWidget);
  });

  testWidgets('sorts documents into folders', (tester) async {
    await store.add(pdfPath: null, pagePaths: ['/1.jpg']);
    await store.add(pdfPath: null, pagePaths: ['/2.jpg']);
    await start(tester, twoPages);

    await tester.tap(find.text('Yeni klasör'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, ' Kira ');
    await tester.tap(find.text('Kaydet'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Bu klasör boş'), findsOneWidget);
    // What is scanned here belongs here.
    await tester.tap(find.text('Tara'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(store.documents.last.folder, 'Kira');
    expect(find.text('Tarama 3'), findsOneWidget);
    expect(find.text('Tarama 1'), findsNothing);

    await tester.tap(find.text('Tümü'));
    await tester.pumpAndSettle();
    expect(find.textContaining('sayfa · Kira'), findsOneWidget);
    await tester.longPress(find.text('Tarama 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Seçilenler menüsü'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Klasöre taşı'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SimpleDialogOption, 'Kira'));
    await tester.pumpAndSettle();
    expect([for (final d in store.documents) d.folder], ['Kira', null, 'Kira']);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Kira'));
    await tester.pumpAndSettle();
    Future<void> change(String action) async {
      await tester.tap(find.byTooltip('Klasör menüsü'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
    }

    await change('Klasörü yeniden adlandır');
    await tester.enterText(find.byType(TextField).last, 'Ev');
    await tester.tap(find.text('Kaydet'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ChoiceChip, 'Kira'), findsNothing);
    expect([for (final d in store.documents) d.folder], ['Ev', null, 'Ev']);

    await change('Klasörü kaldır');
    await tester.tap(find.text('Kaldır'));
    await tester.pumpAndSettle();
    expect([for (final d in store.documents) d.folder], [null, null, null]);
    expect(find.byType(ListTile), findsNWidgets(3));
  });

  testWidgets('sorts the documents and remembers it', (tester) async {
    for (final (index, name) in ['Zeytin', 'Çay', 'Ders 10'].indexed) {
      store.documents.add(
        ScannedDocument(
          directory: Directory('/yok/$index'),
          name: name,
          createdAt: DateTime(2026, 12, 1 + index),
          pagePaths: const ['/1.jpg'],
        ),
      );
    }
    List<String> names() => [
      for (final tile in tester.widgetList<ListTile>(find.byType(ListTile)))
        (tile.title! as Text).data!,
    ];
    await start(tester, twoPages);
    expect(find.text('Belgeler (3)'), findsOneWidget);
    expect(names(), ['Ders 10', 'Çay', 'Zeytin']);
    for (final (label, expected) in [
      ('Ada göre (A-Z)', ['Çay', 'Ders 10', 'Zeytin']),
      ('Ada göre (Z-A)', ['Zeytin', 'Ders 10', 'Çay']),
      ('En yeni önce', ['Ders 10', 'Çay', 'Zeytin']),
      ('En eski önce', ['Zeytin', 'Çay', 'Ders 10']),
    ]) {
      await tester.tap(find.byTooltip('Sırala'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(names(), expected);
    }
    // As after closing the app.
    await tester.pumpWidget(const SizedBox());
    await start(tester, twoPages);
    expect(names(), ['Zeytin', 'Çay', 'Ders 10']);
  });

  testWidgets('shows the documents as a grid', (tester) async {
    // A narrow phone with large letters.
    tester.view
      ..physicalSize = const Size(320, 640)
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    for (var i = 0; i < 3; i++) {
      await store.add(
        pdfPath: null,
        pagePaths: ['/$i.jpg'],
        title: 'Uzun adı iki satıra sığmayan sözleşme',
        folder: 'Kira',
      );
    }
    await start(tester, twoPages);
    await tester.tap(find.byTooltip('Izgara görünümü'));
    await tester.pumpAndSettle();
    expect(store.look.grid, isTrue);
    expect(find.byType(GridView), findsOneWidget);
    expect(find.byType(ListTile), findsNothing);
    expect(find.text('1 sayfa · 26.12.2026 · Kira'), findsWidgets);

    // The search needs lines, for the words it has found.
    await tester.enterText(find.byType(TextField), 'sözleşme');
    await tester.pumpAndSettle();
    expect(find.byType(GridView), findsNothing);
    expect(find.text('Bulunan (3)'), findsOneWidget);
    expect(find.byTooltip('Liste görünümü'), findsNothing);
    await tester.tap(find.byTooltip('Aramayı temizle'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Seç'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    expect(find.text('1 seçildi'), findsOneWidget);
    await tester.tap(find.byTooltip('Vazgeç'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.more_vert).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Metne çevir'));
    await tester.pumpAndSettle();
    expect(find.text('yazı /0.jpg'), findsOneWidget);
  });

  testWidgets('says when the Turkish correction did not run', (tester) async {
    problem = 'motor yok';
    await start(tester, twoPages);
    await tester.tap(find.text('Metin'));
    await tester.pumpAndSettle();
    expect(find.textContaining('motor yok'), findsOneWidget);
    // Not kept, so that it is read again next time.
    expect(store.texts, isEmpty);
  });

  test('shows the version that is built', () {
    expect(
      File('pubspec.yaml').readAsStringSync(),
      contains('\nversion: $appVersion+'),
    );
  });

  testWidgets('opens the text from the document list', (tester) async {
    await store.add(pdfPath: '/a.pdf', pagePaths: ['/1.jpg']);
    await start(tester, twoPages);
    await choose(tester, 'Metne çevir');
    expect(find.text('yazı /1.jpg'), findsOneWidget);
  });

  testWidgets('shows a page, and a sharper one after zooming in', (
    tester,
  ) async {
    final folder = Directory.systemTemp.createTempSync('sayfa_test');
    addTearDown(() => folder.deleteSync(recursive: true));
    final file = File('${folder.path}/1.jpg')
      ..writeAsBytesSync(
        img.encodeJpg(img.Image(width: 372, height: 526)..clear()),
      );
    await store.add(pdfPath: '/a.pdf', pagePaths: [file.path]);
    await start(tester, twoPages);
    await tester.tap(find.text('Tarama 1'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final page = find.descendant(
      of: find.byType(InteractiveViewer),
      matching: find.byType(Image),
    );
    expect(page, findsOneWidget);
    expect(find.text('Sayfa açılıyor…'), findsOneWidget);
    // Reading the file takes real time, and each step needs a frame.
    for (var i = 0; i < 40 && tester.getSize(page).height < 300; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('Sayfa açılıyor…'), findsNothing);
    expect(tester.getSize(page).height, greaterThan(300));

    final center = tester.getCenter(find.byType(InteractiveViewer));
    final one = await tester.startGesture(center - const Offset(20, 0));
    final two = await tester.startGesture(center + const Offset(20, 0));
    await one.moveBy(const Offset(-80, 0));
    await two.moveBy(const Offset(80, 0));
    await one.moveBy(const Offset(-40, 0));
    await two.moveBy(const Offset(40, 0));
    await one.up();
    await two.up();
    await tester.pump(const Duration(seconds: 1));
    expect(page, findsNWidgets(2));
  });

  testWidgets('says when a page cannot be shown', (tester) async {
    await store.add(pdfPath: '/a.pdf', pagePaths: []);
    await start(tester, twoPages);
    await tester.tap(find.text('Tarama 1'));
    await tester.pumpAndSettle();
    expect(find.textContaining('sayfaları bulunamadı'), findsOneWidget);
  });

  testWidgets('shares the pages as pictures', (tester) async {
    await start(tester, twoPages);
    await tester.tap(find.text('Tara'));
    await tester.pumpAndSettle();
    await choose(tester, 'Resim olarak paylaş');
    expect(sharing.shared, ['resim Tarama 1']);
  });

  testWidgets('a failed correction still saves the scan', (tester) async {
    store.fixFails = true;
    await start(tester, twoPages);
    await tester.tap(find.text('Tara'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(store.documents, hasLength(1));
    expect(find.textContaining('olduğu gibi kaydedildi'), findsOneWidget);
  });

  testWidgets('backing out of the scanner saves nothing', (tester) async {
    await start(tester, (_) async => null);
    await tester.tap(find.text('Tara'));
    await tester.pumpAndSettle();
    expect(store.documents, isEmpty);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('a scanner failure is explained and can be retried', (
    tester,
  ) async {
    var calls = 0;
    await start(tester, (_) async {
      calls++;
      throw Exception('no Play services');
    });
    await tester.tap(find.text('Tara'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Tarayıcı açılamadı'), findsOneWidget);
    expect(find.textContaining('no Play services'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));
    await tester.tap(find.text('Tara'));
    await tester.pump();
    expect(calls, 2);
  });

  testWidgets('the search field stays in use when the keyboard opens', (
    tester,
  ) async {
    await store.add(pdfPath: '/a.pdf', pagePaths: ['/1.jpg']);
    await start(tester, twoPages);
    await tester.enterText(find.byType(TextField), 'tar');
    tester.view.viewInsets = const FakeViewPadding(bottom: 900);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(find.text('Kimlik'), findsNothing);
    expect(find.text('tar'), findsOneWidget);
    final field = tester.state<EditableTextState>(find.byType(EditableText));
    expect(field.widget.focusNode.hasFocus, isTrue);
  });

  testWidgets('rename, search, share and delete', (tester) async {
    await store.add(pdfPath: '/a.pdf', pagePaths: ['/1.jpg']);
    await start(tester, twoPages);

    await choose(tester, 'Yeniden adlandır');
    await tester.enterText(find.byType(TextField).last, 'İş sözleşmesi');
    await tester.tap(find.text('Kaydet'));
    await tester.pumpAndSettle();
    expect(find.text('İş sözleşmesi'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'fatura');
    await tester.pumpAndSettle();
    expect(
      find.text('Belgelerin adında ve içinde bulunamadı.'),
      findsOneWidget,
    );
    await tester.enterText(find.byType(TextField), 'iş');
    await tester.pumpAndSettle();

    await choose(tester, 'Paylaş');
    expect(sharing.shared, ['pdf İş sözleşmesi']);

    await choose(tester, 'Sil');
    await tester.tap(find.text('Vazgeç'));
    await tester.pumpAndSettle();
    expect(store.documents, hasLength(1));
    await choose(tester, 'Sil');
    await tester.tap(find.widgetWithText(FilledButton, 'Sil'));
    await tester.pumpAndSettle();
    expect(store.documents, isEmpty);
  });

  testWidgets('shares and deletes several chosen documents at once', (
    tester,
  ) async {
    for (final name in ['bir', 'iki', 'üç']) {
      final added = await store.add(pdfPath: '/a.pdf', pagePaths: ['/1.jpg']);
      await store.rename(added, name);
    }
    await start(tester, twoPages);
    await tester.tap(find.byTooltip('Seç'));
    await tester.pumpAndSettle();
    expect(find.byType(Checkbox), findsNWidgets(3));
    await tester.tap(find.byType(Checkbox).at(0));
    await tester.tap(find.text('üç'));
    await tester.pumpAndSettle();
    expect(find.text('2 seçildi'), findsOneWidget);
    await tester.tap(find.byTooltip('Seçilenleri paylaş'));
    await tester.pumpAndSettle();
    expect(sharing.shared, ['pdf bir, üç']);
    // Still chosen, for example to delete them after sending.
    expect(find.text('2 seçildi'), findsOneWidget);

    await tester.tap(find.byTooltip('Seçilenleri sil'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Vazgeç'));
    await tester.pumpAndSettle();
    expect(store.documents, hasLength(3));
    await tester.tap(find.byTooltip('Seçilenleri sil'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Sil'));
    await tester.pumpAndSettle();
    expect(store.documents.single.name, 'iki');
    expect(find.byType(Checkbox), findsNothing);

    // The back button only ends choosing.
    await tester.longPress(find.text('iki'));
    await tester.pumpAndSettle();
    expect(find.text('1 seçildi'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Belgelerim'), findsOneWidget);
    expect(store.documents, hasLength(1));
  });

  testWidgets('reads a document before sharing it as PDF or Word', (
    tester,
  ) async {
    await start(tester, twoPages);
    reading = Completer();
    await tester.tap(find.text('Tara'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Paylaş'));
    await tester.pumpAndSettle();
    expect(find.text('0 / 2 sayfa'), findsOneWidget);
    await tester.tap(find.text('Vazgeç'));
    await tester.pumpAndSettle();
    expect(sharing.shared, isEmpty);

    await tester.tap(find.byTooltip('Paylaş'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Beklemeden paylaş'));
    // The reading ends while the dialog still fades out.
    reading!.complete();
    await tester.pumpAndSettle();
    expect(sharing.shared, ['pdf Tarama 1']);
    expect(find.byTooltip('Paylaş'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Word olarak paylaş'));
    await tester.pumpAndSettle();
    expect(sharing.shared.last, 'word Tarama 1');
    expect(store.lines, hasLength(1));

    // Nothing to wait for any more.
    readPages.clear();
    await tester.tap(find.byTooltip('Paylaş'));
    await tester.pumpAndSettle();
    expect(sharing.shared.last, 'pdf Tarama 1');
    expect(readPages, isEmpty);

    await tester.tap(find.text('Metne çevir'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Word olarak paylaş'));
    await tester.pumpAndSettle();
    expect(sharing.shared.last, 'word Tarama 1');
  });

  testWidgets('merges documents in the order in which they were ticked', (
    tester,
  ) async {
    for (final _ in [1, 2, 3]) {
      await store.add(pdfPath: null, pagePaths: ['/a.jpg', '/b.jpg']);
    }
    await start(tester, twoPages);
    await tester.longPress(find.text('Tarama 3'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Seçilenler menüsü'));
    await tester.pumpAndSettle();
    // One document alone cannot be merged.
    await tester.tap(find.text('Tek belgede birleştir'));
    await tester.pumpAndSettle();
    expect(find.text('Birleştir'), findsNothing);
    await tester.tapAt(const Offset(5, 500));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Tarama 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Seçilenler menüsü'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tek belgede birleştir'));
    await tester.pumpAndSettle();
    expect(find.text('Birleştir'), findsOneWidget);
    expect(find.text('Tarama 3'), findsNWidgets(2));
    await tester.tap(find.byTooltip('2. sayfayı çıkar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kaydet'));
    await tester.pumpAndSettle();
    expect(store.documents, hasLength(4));
    expect(store.documents.last.pagePaths, [
      '/yok/2/a.jpg',
      '/yok/0/a.jpg',
      '/yok/0/b.jpg',
    ]);
    // The new document is open.
    expect(find.byType(PageViewer), findsOneWidget);
  });

  testWidgets('changes the order of the pages and leaves some out', (
    tester,
  ) async {
    await store.add(pdfPath: null, pagePaths: ['/a.jpg', '/b.jpg', '/c.jpg']);
    await start(tester, twoPages);
    await tester.tap(find.text('Tarama 1'));
    await tester.pumpAndSettle();
    await choose(tester, 'Sayfaları düzenle');
    final save = find.widgetWithText(FilledButton, 'Kaydet');
    expect(tester.widget<FilledButton>(save).onPressed, isNull);

    final handle = tester.getCenter(find.byIcon(Icons.drag_handle).first);
    final finger = await tester.startGesture(handle);
    await tester.pump(const Duration(milliseconds: 100));
    for (var i = 0; i < 12; i++) {
      await finger.moveBy(const Offset(0, 22));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await finger.up();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('1. sayfayı çıkar'));
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('1 sayfa silinsin mi?'), findsOneWidget);
    await tester.tap(find.text('Vazgeç'));
    await tester.pumpAndSettle();
    expect(store.arranged, isEmpty);
    await tester.tap(save);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sil ve kaydet'));
    await tester.pumpAndSettle();
    expect(store.arranged, [
      [2, 0],
    ]);
    expect(store.documents.single.pagePaths, ['/c.jpg', '/a.jpg']);
    expect(find.byType(PageViewer), findsOneWidget);
  });

  testWidgets('signs a copy of a document', (tester) async {
    final folder = Directory.systemTemp.createTempSync('imza');
    addTearDown(() => folder.deleteSync(recursive: true));
    final paths = [
      for (final name in ['1', '2'])
        (File('${folder.path}/$name.png')..writeAsBytesSync(
              img.encodePng(img.Image(width: 500, height: 700)),
            ))
            .path,
    ];
    // Real files are read outside of the test's own time.
    Future<void> showPage() async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
    }

    await store.add(pdfPath: null, pagePaths: paths);
    await start(tester, twoPages);
    await tester.tap(find.text('Tarama 1'));
    await tester.pumpAndSettle();
    await choose(tester, 'İmzala');
    expect(find.text('İmzanı çiz'), findsOneWidget);
    await tester.tap(find.text('Kullan'));
    await tester.pumpAndSettle();
    expect(find.text('Önce imzanı çiz.'), findsOneWidget);
    await tester.timedDrag(
      find.byKey(const ValueKey('pad')),
      const Offset(150, 40),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kullan'));
    await tester.pumpAndSettle();
    expect(store.drawn, isNotNull);
    expect(find.text('Sayfa 2 / 2'), findsOneWidget);

    await tester.tap(find.byTooltip('Önceki sayfa'));
    await tester.pumpAndSettle();
    await showPage();
    await tester.drag(find.bySemanticsLabel('İmza'), const Offset(-60, -80));
    await tester.pumpAndSettle();
    await tester.drag(
      find.bySemanticsLabel('İmzanın boyu'),
      const Offset(40, 0),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kaydet'));
    await tester.pumpAndSettle();
    final (page, place) = store.signings.single;
    expect(page, 0);
    expect(place.center.dx, lessThan(.65));
    expect(place.center.dy, lessThan(.75));
    expect(place.width, greaterThan(.35));
    expect(store.documents.map((d) => d.name), ['Tarama 1', 'İmzalı 2']);

    // The next time the signature is there already.
    await choose(tester, 'İmzala');
    await showPage();
    expect(find.text('İmzanı çiz'), findsNothing);
    expect(find.bySemanticsLabel('İmza'), findsOneWidget);
  });

  /// The page on the screen while marks are made.
  Finder sheet() => find.byKey(const ValueKey('sheet'));

  testWidgets('marks, draws, notes, erases and takes back', (tester) async {
    await store.add(pdfPath: null, pagePaths: ['/a.jpg', '/b.jpg']);
    await start(tester, twoPages);
    await tester.tap(find.text('Tarama 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Vurgula, çiz, not yaz'));
    await tester.pumpAndSettle();
    PageMarks now([int page = 0]) =>
        store.marks.values.single[page] ?? PageMarks.none;
    final corner = tester.getTopLeft(sheet());

    // A marker follows the line of print even when the finger does not.
    await tester.dragFrom(corner + const Offset(60, 80), const Offset(150, 12));
    await tester.pumpAndSettle();
    final marker = now().strokes.single;
    expect(marker.marker, isTrue);
    expect(marker.points, hasLength(2));
    expect(marker.points.first.dy, marker.points.last.dy);

    await tester.tap(find.text('Kalem'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Renk 2'));
    await tester.pumpAndSettle();
    await tester.timedDragFrom(
      corner + const Offset(60, 200),
      const Offset(120, 60),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    expect(now().strokes.last.colour, const Color(0xFFD32F2F));
    expect(now().strokes.last.points.length, greaterThan(5));

    await tester.tap(find.text('Not'));
    await tester.pumpAndSettle();
    await tester.tapAt(corner + const Offset(40, 300));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Sınavda çıkar');
    await tester.tap(find.text('Kaydet'));
    await tester.pumpAndSettle();
    expect(now().notes.single.text, 'Sınavda çıkar');
    final place = now().notes.single.place;
    await tester.dragFrom(corner + const Offset(50, 306), const Offset(80, 40));
    await tester.pumpAndSettle();
    expect(now().notes.single.place.dx, greaterThan(place.dx + .1));
    await tester.tap(find.byTooltip('Geri al'));
    await tester.pumpAndSettle();
    expect(now().notes.single.place, place);

    await tester.tap(find.text('Silgi'));
    await tester.pumpAndSettle();
    await tester.dragFrom(corner + const Offset(120, 60), const Offset(0, 50));
    await tester.pumpAndSettle();
    expect(now().strokes.single.marker, isFalse);

    await tester.tap(find.byTooltip('Sonraki sayfa'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Vurgu'));
    await tester.pumpAndSettle();
    await tester.dragFrom(corner + const Offset(60, 80), const Offset(150, 0));
    await tester.pumpAndSettle();
    expect(now(1).strokes, hasLength(1));
    await tester.tap(find.text('Bitti'));
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
    expect(find.byType(PageViewer), findsOneWidget);
  });

  testWidgets('two fingers enlarge the page and draw nothing', (tester) async {
    await store.add(pdfPath: null, pagePaths: ['/a.jpg']);
    await start(tester, twoPages);
    await tester.tap(find.text('Tarama 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Vurgula, çiz, not yaz'));
    await tester.pumpAndSettle();
    final wide = tester.getRect(sheet()).width;
    final center = tester.getCenter(sheet());
    final one = await tester.startGesture(center - const Offset(20, 0));
    await one.moveBy(const Offset(-10, 0));
    final two = await tester.startGesture(center + const Offset(20, 0));
    for (var i = 0; i < 6; i++) {
      await one.moveBy(const Offset(-10, 0));
      await two.moveBy(const Offset(10, 0));
      await tester.pump();
    }
    await one.up();
    await two.up();
    await tester.pumpAndSettle();
    expect(store.marks, isEmpty);
    expect(tester.getRect(sheet()).width, greaterThan(wide * 1.3));
  });

  testWidgets('opens a document where it was left', (tester) async {
    await store.add(
      pdfPath: null,
      pagePaths: [for (var i = 0; i < 20; i++) '/$i.jpg'],
    );
    await start(tester, twoPages);
    await tester.tap(find.text('Tarama 1'));
    await tester.pumpAndSettle();
    expect(find.text('1 / 20'), findsOneWidget);
    await tester.drag(find.byType(PageViewer), const Offset(0, -900));
    await tester.pumpAndSettle();
    final left = store.places.values.singleOrNull;
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    final page = store.places.values.single;
    expect(left ?? page, page);
    expect(page, greaterThan(3));
    await tester.tap(find.text('Tarama 1'));
    await tester.pumpAndSettle();
    expect(find.text('${page + 1} / 20'), findsOneWidget);
    expect(tester.getTopLeft(find.byKey(ValueKey('/$page.jpg'))).dy, 68);
  });

  testWidgets('the night view darkens the app and the pages', (tester) async {
    await store.add(pdfPath: null, pagePaths: ['/a.jpg']);
    await start(tester, twoPages);
    await tester.tap(find.text('Tarama 1'));
    await tester.pumpAndSettle();
    expect(find.byType(ColorFiltered), findsNothing);
    await choose(tester, 'Gece görünümü');
    expect(find.byType(ColorFiltered), findsOneWidget);
    expect(store.dark, isTrue);
    expect(
      Theme.of(tester.element(find.byType(PageViewer))).brightness,
      Brightness.dark,
    );
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Yedek ve görünüm'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Gece görünümü'));
    await tester.pumpAndSettle();
    expect(store.dark, isFalse);
  });

  testWidgets('makes a new PDF of chosen pages', (tester) async {
    await store.add(
      pdfPath: null,
      pagePaths: [for (var i = 0; i < 8; i++) '/$i.jpg'],
    );
    await start(tester, twoPages);
    await tester.tap(find.text('Tarama 1'));
    await tester.pumpAndSettle();
    await choose(tester, 'Seçilen sayfalardan yeni PDF');
    Finder tile(int page) => find.byKey(ValueKey(page));
    await tester.tap(tile(5));
    await tester.tap(tile(1));
    await tester.longPress(tile(3));
    await tester.tap(tile(5));
    await tester.tap(tile(0));
    await tester.pumpAndSettle();
    expect(find.text('4 sayfa seçili'), findsOneWidget);
    await tester.tap(find.text('PDF yap'));
    await tester.pumpAndSettle();
    expect(store.copied, [
      [0, 1, 2, 3],
    ]);
    expect(find.text('Seçilen 2'), findsOneWidget);
    expect(find.text('1 / 4'), findsOneWidget);
    expect(store.documents, hasLength(2));
  });

  testWidgets('shares a PDF with a password', (tester) async {
    await start(tester, twoPages);
    await tester.tap(find.text('Tara'));
    await tester.pumpAndSettle();
    await choose(tester, 'Şifreli PDF paylaş');
    await tester.enterText(find.byType(TextField), '12');
    await tester.tap(find.text('Paylaş'));
    await tester.pumpAndSettle();
    expect(find.text('En az 4 karakter yaz.'), findsOneWidget);
    expect(sharing.shared, isEmpty);
    await tester.enterText(find.byType(TextField), 'gizli');
    await tester.tap(find.text('Paylaş'));
    await tester.pumpAndSettle();
    expect(sharing.shared, ['pdf Tarama 1']);
  });

  testWidgets('searches inside an open document', (tester) async {
    await start(tester, twoPages);
    await tester.tap(find.text('Tara'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Belgede ara'));
    await tester.pumpAndSettle();
    expect(find.text('Aradığın kelimeyi yaz.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'yazi');
    await tester.pumpAndSettle();
    expect(find.text('1 / 2 · Sayfa 1'), findsOneWidget);
    PageViewer viewer() => tester.widget(find.byType(PageViewer));
    expect(viewer().marks.keys, [0, 1]);
    await tester.tap(find.byTooltip('Sonraki'));
    await tester.pumpAndSettle();
    expect(find.text('2 / 2 · Sayfa 2'), findsOneWidget);
    expect(viewer().target!.page, 1);
    // The place is on the screen.
    final page = tester.getRect(find.byKey(const ValueKey('/2.jpg')));
    expect(page.top, inInclusiveRange(0, 400));
    await tester.tap(find.byTooltip('Sonraki'));
    await tester.pumpAndSettle();
    expect(find.text('1 / 2 · Sayfa 1'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'fatura');
    await tester.pumpAndSettle();
    expect(find.text('Bu belgede bulunamadı.'), findsOneWidget);

    // Back ends the search, not the document.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Tarama 1'), findsOneWidget);
    expect(viewer().marks, isEmpty);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    // A search in all documents goes on in the one that is opened.
    await tester.enterText(find.byType(TextField), '2.jpg');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tarama 1'));
    await tester.pumpAndSettle();
    expect(find.text('1 / 1 · Sayfa 2'), findsOneWidget);
  });

  testWidgets('makes a table of receipts and keeps the corrections', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 3000);
    addTearDown(tester.view.reset);
    final receipts = await store.add(
      pdfPath: null,
      pagePaths: ['/1.jpg', '/2.jpg'],
      title: 'Fişler',
    );
    await store.saveText(
      receipts,
      ['', ''],
      [
        [
          const PageLine('ÖRNEK MARKET', 0, 0, 90, 10),
          const PageLine('TOPLAM 12,50', 0, 40, 90, 50),
        ],
        [const PageLine('KDV 1,00', 0, 0, 90, 10)],
      ],
    );
    await start(tester, twoPages);
    await tester.longPress(find.text('Fişler 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Seçilenler menüsü'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fişleri tabloya aktar'));
    await tester.pumpAndSettle();
    expect(find.text('ÖRNEK MARKET'), findsOneWidget);
    expect(find.text('2 fiş\n12,50 TL'), findsOneWidget);
    expect(find.text('Fişle karşılaştır'), findsOneWidget);

    Finder total(int index) =>
        find.widgetWithText(TextFormField, 'Toplam (TL)').at(index);
    await tester.enterText(total(1), '7,x');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Excel olarak paylaş'));
    await tester.pumpAndSettle();
    expect(find.text('Önce kırmızı alanları düzelt.'), findsOneWidget);
    await tester.enterText(total(1), '7,5');
    await tester.pumpAndSettle();
    expect(find.text('2 fiş\n20,00 TL'), findsOneWidget);
    await tester.tap(find.text('Excel olarak paylaş'));
    await tester.pumpAndSettle();
    expect(sharing.shared.single, startsWith('tablo Fişler '));

    // The correction is there the next time; the untouched page is read anew.
    expect(store.receipts.values.single.keys, [1]);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Seçilenler menüsü'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fişleri tabloya aktar'));
    await tester.pumpAndSettle();
    expect(find.text('7,50'), findsOneWidget);
    await tester.tap(find.byTooltip('Tablodan çıkar').first);
    await tester.pumpAndSettle();
    expect(find.text('1 fiş\n7,50 TL'), findsOneWidget);
  });

  testWidgets('makes an album of printed photos', (tester) async {
    await start(tester, (_) async => null);
    await tester.tap(find.text('Fotoğraf'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Düğün');
    await tester.enterText(find.byKey(const ValueKey('year')), '19');
    await tester.tap(find.text('Çekmeye başla'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Dört rakam'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('year')), '1985');
    await tester.tap(find.text('Çekmeye başla'));
    await tester.pumpAndSettle();
    expect(find.text('Galeriye kaydet (1)'), findsOneWidget);
    expect(store.documents.single.album!.year, 1985);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.textContaining('1 fotoğraf'), findsOneWidget);
    // There is no text to read in it.
    expect(readPages, isEmpty);
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    expect(find.text('Metne çevir'), findsNothing);
    await tester.tap(find.text('Paylaş'));
    await tester.pumpAndSettle();
    expect(sharing.shared, ['resim Düğün']);
  });
}
