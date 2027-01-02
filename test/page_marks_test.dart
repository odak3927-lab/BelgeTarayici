import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:belge_tarayici/document_store.dart';
import 'package:belge_tarayici/export.dart';
import 'package:belge_tarayici/page_marks.dart';
import 'package:belge_tarayici/pdf_rewriter.dart';
import 'package:belge_tarayici/searchable_pdf.dart';
import 'package:belge_tarayici/share.dart';
import 'package:flutter/widgets.dart' show BuildContext, SizedBox;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

const marks = PageMarks(
  strokes: [
    MarkStroke(
      [Offset(.1, .2), Offset(.6, .2)],
      Color(0xFFFFEE58),
      marker: true,
    ),
    MarkStroke([
      Offset(.1, .5),
      Offset(.2, .6),
      Offset(.3, .5),
    ], Color(0xFFD32F2F)),
  ],
  notes: [PageNote('Önemli', Offset(.5, .7))],
);

class _Kept implements Sharing {
  final files = <Uint8List?>[];

  @override
  Future<void> pdfs(
    List<ScannedDocument> documents, [
    Future<Uint8List?> Function(ScannedDocument document)? make,
  ]) async {
    for (final document in documents) {
      files.add(await make!(document));
    }
  }

  @override
  Future<void> images(
    ScannedDocument document, [
    Future<Uint8List?> Function(int page)? make,
  ]) async {
    for (var i = 0; i < document.pagePaths.length; i++) {
      files.add(await make!(i));
    }
  }

  @override
  Object? noSuchMethod(Invocation invocation) => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late DocumentStore store;
  var minute = 0;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('notlar');
    store = DocumentStore(Directory(p.join(temp.path, 'taramalar')));
  });
  tearDown(() => temp.delete(recursive: true));

  Future<List<String>> pictures(int count) async => [
    for (var i = 0; i < count; i++)
      (await File(p.join(temp.path, '$i.jpg')).writeAsBytes(
        img.encodeJpg(
          img.Image(width: 200, height: 280)
            ..clear(img.ColorRgb8(255, 255, 255)),
        ),
      )).path,
  ];

  Future<Uint8List> letters(int count) {
    final pdf = pw.Document(compress: false);
    for (var i = 0; i < count; i++) {
      pdf.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a5,
          build: (_) => pw.Text('Sayfa-${i + 1}'),
        ),
      );
    }
    return pdf.save();
  }

  Future<ScannedDocument> imported(int count) async {
    final file = File(p.join(temp.path, 'dis.pdf'));
    await file.writeAsBytes(await letters(count));
    return store.importPdf(
      pdfPath: file.path,
      pagePaths: await pictures(count),
      name: 'Ders',
      now: DateTime(2027, 1, 1, 0, minute++),
    );
  }

  String text(Uint8List pdf) => latin1.decode(pdf);
  int pagesOf(Uint8List pdf) =>
      RegExp(r'/Type\s*/Page\b').allMatches(text(pdf)).length;

  test('marks come back as they were and can all go', () async {
    final document = await imported(2);
    expect(await store.savedMarks(document), isEmpty);
    await store.saveMarks(document, {1: marks, 0: PageMarks.none});
    final back = await store.savedMarks(document);
    expect(back.keys, [1]);
    expect(back[1]!.toJson(), marks.toJson());
    await store.saveMarks(document, {});
    expect(await store.savedMarks(document), isEmpty);
    await store.saveLastPage(document, 1);
    expect(await store.lastPage(document), 1);
  });

  test('remembers the night view', () async {
    expect(await store.night(), isFalse);
    await store.saveNight(true);
    expect(await store.night(), isTrue);
    expect(await store.list(), isEmpty);
    await store.saveNight(false);
    expect(await store.night(), isFalse);
  });

  test('the eraser takes what it touches', () {
    const size = Size(1000, 1400);
    expect(marks.without(const Offset(900, 100), size, 5), same(marks));
    expect(
      marks.without(const Offset(300, 280), size, 5).strokes.single.marker,
      isFalse,
    );
    expect(marks.without(const Offset(520, 990), size, 5).notes, isEmpty);
  });

  test('a note at the edge stays on the page', () {
    const page = Size(500, 700);
    final box = PageNote('uzun ' * 20, const Offset(1, 1)).on(page);
    expect(box.right, closeTo(500, .01));
    expect(box.bottom, closeTo(700, .01));
  });

  test('marks on a PDF leave its letters alone', () async {
    final pdf = await letters(3);
    final drawing = await drawMarks(marks, const Size(148, 210));
    final made = markPdf(pdf, 3, {1: drawing});
    expect(pagesOf(made), 3);
    expect('/BM /Multiply'.allMatches(text(made)), hasLength(1));
    expect('/Isaret Do'.allMatches(text(made)), hasLength(1));
    // What came out can be read again, and marked a second time.
    expect(pagesOf(markPdf(made, 3, {0: drawing, 1: drawing})), 3);
    expect(() => markPdf(pdf, 2, {}), throwsFormatException);
    expect(
      () => markPdf(Uint8List.sublistView(pdf, 0, pdf.length ~/ 2), 3, {}),
      throwsFormatException,
    );
  });

  test('new PDFs have only the chosen pages, with their marks', () async {
    final document = await imported(4);
    await store.saveMarks(document, {2: marks});
    await store.saveText(document, ['bir', 'iki', 'üç', 'dört']);
    final made = await store.copyPages(document, [0, 2]);
    expect(made.name, 'Ders (sayfa 1, 3)');
    expect(made.imported, isTrue);
    expect(made.pagePaths, hasLength(2));
    expect(await store.savedText(made), ['bir', 'üç']);
    expect((await store.savedMarks(made)).keys, [1]);
    expect(pagesOf(await File(made.pdfPath).readAsBytes()), 2);
    expect((await store.list()).length, 2);

    final broken = await imported(2);
    await File(broken.pdfPath).writeAsString('%PDF- bozuk');
    final pictured = await store.copyPages(broken, [1]);
    expect(pictured.imported, isFalse);
    expect(pagesOf(await File(pictured.pdfPath).readAsBytes()), 1);
  });

  test('marks move with their pages', () async {
    final document = await store.add(
      pdfPath: null,
      pagePaths: await pictures(3),
    );
    await store.saveMarks(document, {0: marks});
    final changed = await store.arrange(document, [2, 0]);
    expect((await store.savedMarks(changed)).keys, [1]);
    final both = await store.combine([
      (document: changed, page: 1),
      (document: changed, page: 0),
    ], name: 'Birleşik');
    expect((await store.savedMarks(both)).keys, [0]);
  });

  testWidgets('shares marks in PDFs and pictures', (tester) async {
    await tester.pumpWidget(const SizedBox());
    final BuildContext context = tester.element(find.byType(SizedBox));
    await tester.runAsync(() async {
      final sharing = _Kept();
      Future<void> share(ScannedDocument document, [String? password]) =>
          sharePdfs(
            context,
            [document],
            store,
            sharing,
            (_) => throw StateError('read'),
            password: password,
          );
      final document = await imported(2);
      await share(document);
      expect(sharing.files.single, isNull);
      await store.saveMarks(document, {0: marks});
      await share(document);
      expect(text(sharing.files.last!), contains('/Isaret Do'));

      final scan = await store.add(
        pdfPath: null,
        pagePaths: await pictures(1),
        now: DateTime(2027, 1, 2),
      );
      await store.saveText(scan, [''], [[]]);
      await store.saveMarks(scan, {0: marks});
      await share(scan);
      expect(text(sharing.files.last!), contains('Multiply'));
      await share(scan, 'gizli');
      expect(text(sharing.files.last!), contains('/Encrypt'));

      await shareImages(scan, store, sharing);
      final picture = img.decodeJpg(sharing.files.last!)!;
      final yellow = picture.getPixel(70, 56);
      expect(yellow.r, greaterThan(230));
      expect(yellow.b, lessThan(130));
      expect(picture.getPixel(190, 20).b, greaterThan(240));
    });
  });

  test('names the pages in few words', () {
    expect(pageList([1, 4, 5, 6]), 'sayfa 2, 5-7');
    expect(pageList([0, 2, 4, 6, 8]), '5 sayfa');
  });

  test('draws marks when the PDF is made of pictures', () async {
    final pages = await pictures(1);
    final pdf = await buildPdf(
      [(image: pages.single, layout: null)],
      marks: {0: await drawMarks(marks, const Size(200, 280))},
    );
    expect(pagesOf(pdf), 1);
    expect(text(pdf), contains('Multiply'));
  });
}
