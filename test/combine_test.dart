import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:belge_tarayici/document_fixer.dart';
import 'package:belge_tarayici/document_store.dart';
import 'package:belge_tarayici/page_lines.dart';
import 'package:belge_tarayici/receipt.dart';
import 'package:belge_tarayici/searchable_pdf.dart';
import 'package:belge_tarayici/signature.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late DocumentStore store;
  var minute = 0;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('birlestir');
    store = DocumentStore(
      Directory(p.join(temp.path, 'taramalar')),
      fix: (paths) async {
        final pages = [
          for (final path in paths)
            img.encodeJpg(
              img.decodeJpg(await File(path).readAsBytes())!
                ..setPixelRgb(0, 0, 0, 0, 0),
            ),
        ];
        return (pages: pages, pdf: Uint8List.fromList([1]));
      },
    );
  });
  tearDown(() => temp.delete(recursive: true));

  /// A page whose red tells which one it is.
  Future<ScannedDocument> document(List<int> reds) async {
    final paths = <String>[];
    for (final red in reds) {
      final image = img.Image(width: 400, height: 560)
        ..clear(img.ColorRgb8(red, 250, 250));
      paths.add(p.join(temp.path, '$red.jpg'));
      await File(paths.last).writeAsBytes(img.encodeJpg(image));
    }
    return store.add(
      pdfPath: null,
      pagePaths: paths,
      folder: 'Ev',
      now: DateTime(2026, 12, 1, 0, minute++),
    );
  }

  Future<int> redOf(String path) async =>
      (img
              .decodeJpg(await File(path).readAsBytes())!
              .getPixel(200, 200)
              .r
              .toInt() +
          5) ~/
      10 *
      10;

  Future<List<int>> reds(ScannedDocument document) async => [
    for (final path in document.pagePaths) await redOf(path),
  ];

  int pagesOf(List<int> pdf) =>
      '/MediaBox'.allMatches(String.fromCharCodes(pdf)).length;

  test('puts pages of several documents into a new one', () async {
    final a = await document([50, 100]);
    final b = await document([150]);
    await store.saveText(
      a,
      ['elli', 'yüz'],
      [
        [const PageLine('elli', 1, 2, 3, 4)],
        [],
      ],
    );
    await store.saveText(b, ['yüz elli'], [[]]);
    final made = await store.combine(
      [(document: b, page: 0), (document: a, page: 0), (document: a, page: 1)],
      name: 'Birleşik',
      folder: 'Ev',
    );
    expect(await reds(made), [150, 50, 100]);
    expect(made.name, 'Birleşik');
    expect(made.folder, 'Ev');
    expect(pagesOf(await File(made.pdfPath).readAsBytes()), 3);
    expect(await store.savedText(made), ['yüz elli', 'elli', 'yüz']);
    expect((await store.savedLines(made))![1].single.text, 'elli');
    expect(await store.list(), hasLength(3));
    expect(await reds(a), [50, 100]);
  });

  test('reads a merged document again when a part was not read', () async {
    final a = await document([50]);
    final b = await document([150]);
    await store.saveText(a, ['elli'], [[]]);
    final made = await store.combine([
      (document: a, page: 0),
      (document: b, page: 0),
    ], name: 'Birleşik');
    expect(await store.savedText(made), isNull);
  });

  test('arranges both versions of the pages and their text', () async {
    var a = await store.addFixed(await document([50, 100, 150]));
    await store.saveText(a, ['bir', 'iki', 'üç']);
    final original = await store.showOriginal(a, true);
    await store.saveText(original, ['b', 'i', 'ü']);
    a = await store.showOriginal(original, false);

    await store.saveReceipts(a, {2: const Receipt(shop: 'Son', total: 5)});
    a = await store.arrange(a, [2, 0]);
    final receipts = await store.savedReceipts(a);
    expect(receipts.keys, [0]);
    expect(receipts[0]!.shop, 'Son');
    expect(await reds(a), [150, 50]);
    expect(a.hasFixed, isTrue);
    expect(a.folder, 'Ev');
    expect(await store.savedText(a), ['üç', 'bir']);
    expect(pagesOf(await File(a.pdfPath).readAsBytes()), 2);
    final old = await store.showOriginal(a, true);
    expect(await reds(old), [150, 50]);
    expect(await store.savedText(old), ['ü', 'b']);
    expect(pagesOf(await File(old.pdfPath).readAsBytes()), 2);
    expect((await store.root.list().toList()).length, 1);
  });

  test('an interrupted arranging loses nothing', () async {
    final a = await document([50, 100]);
    final id = p.basename(a.directory.path);
    final old = p.join(store.root.path, '.eski-$id');
    // Stopped before the new pages were there.
    await a.directory.rename(old);
    expect(await reds((await store.list()).single), [50, 100]);
    expect(await Directory(old).exists(), isFalse);
    // Stopped before the old pages were gone.
    await Directory(old).create();
    expect(await store.list(), hasLength(1));
    expect(await Directory(old).exists(), isFalse);
  });

  final signature = Signature.of([
    [for (var x = 0; x < 100; x += 5) Offset(x.toDouble(), 20 + x % 10)],
  ])!;

  test('signs a copy and leaves the document alone', () async {
    final a = await document([200, 250]);
    await store.saveText(a, ['bir', 'iki']);
    final signed = await store.addSigned(
      a,
      1,
      signature,
      const Rect.fromLTWH(.5, .5, .4, .1),
    );
    expect(signed.name, '${a.name} (imzalı)');
    expect(await store.savedText(signed), ['bir', 'iki']);
    int dark(String path) => img
        .decodeJpg(File(path).readAsBytesSync())!
        .where((pixel) => pixel.g < 120)
        .map((pixel) {
          expect(pixel.x, inInclusiveRange(195, 365));
          expect(pixel.y, inInclusiveRange(275, 340));
          return pixel;
        })
        .length;
    expect(dark(signed.pagePaths[1]), greaterThan(100));
    expect(dark(signed.pagePaths[0]), 0);
    expect(dark(a.pagePaths[1]), 0);
    final again = await store.addSigned(
      signed,
      0,
      signature,
      const Rect.fromLTWH(.5, .5, .4, .1),
    );
    expect(again.name, signed.name);
  });

  test('keeps the drawn signature for the next time', () async {
    await document([50]);
    expect(await store.signature(), isNull);
    await store.saveSignature(signature);
    final back = (await store.signature())!;
    expect(back.width, signature.width);
    expect(back.strokes.single, signature.strokes.single);
    expect(await store.list(), hasLength(1));
    expect(Signature.of([]), isNull);
  });

  test('a card keeps its size and density when merged or signed', () async {
    final side = p.join(temp.path, 'kart.jpg');
    await File(side).writeAsBytes(
      img.encodeJpg(
        img.Image(width: 1712, height: 1080)
          ..clear(img.ColorRgb8(90, 120, 200)),
      ),
    );
    final scan = await store.add(pdfPath: null, pagePaths: [side, side]);
    final card = await store.addCardPage(scan);
    final page = await document([50]);
    final made = await store.combine([
      (document: page, page: 0),
      (document: card, page: 0),
    ], name: 'Birleşik');
    expect(made.pagePaths, hasLength(2));
    final pdf = String.fromCharCodes(await File(made.pdfPath).readAsBytes());
    expect(pdf, contains('/MediaBox[0 0 200 280]'));
    expect(pdf, contains('/MediaBox[0 0 595.27559 841.88976]'));
    expect('/Width 1712'.allMatches(pdf).length, 2);
    // The card's page is taken out again.
    final alone = await store.arrange(made, [1]);
    final parts = readPlacedPictures(await File(alone.pdfPath).readAsBytes())!;
    expect(parts.pictures, hasLength(2));

    final signed = await store.addSigned(
      card,
      0,
      signature,
      const Rect.fromLTWH(.5, .8, .3, .05),
    );
    final paper = readPlacedPictures(await File(signed.pdfPath).readAsBytes())!;
    expect(paper.format.width, closeTo(595.28, .1));
    expect(paper.pictures.single.width, closeTo(595.28, .1));
    expect(await store.pdfPages(signed), [
      (
        image: signed.pagePaths.single,
        layout: p.setExtension(signed.pagePaths.single, '.pdf'),
      ),
    ]);
  });

  test('knows a plain page from one with a layout', () async {
    final a = await document([50]);
    expect(await hasLayout(a.pdfPath, a.pagePaths.single), isFalse);
    expect(await pdfFromPages(a.pagePaths), isNotEmpty);
  });
}
