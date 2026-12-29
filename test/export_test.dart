import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:belge_tarayici/document_fixer.dart';
import 'package:belge_tarayici/page_lines.dart';
import 'package:belge_tarayici/searchable_pdf.dart';
import 'package:belge_tarayici/word_file.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

void main() {
  late Directory folder;
  final font = ByteData.sublistView(
    File('assets/font/bos.ttf').readAsBytesSync(),
  );

  setUp(() async => folder = await Directory.systemTemp.createTemp('aktar'));
  tearDown(() => folder.delete(recursive: true));

  Future<String> picture(String name, int width, int height) async {
    final image = img.Image(width: width, height: height)
      ..clear(img.ColorRgb8(200, 220, 240));
    final path = p.join(folder.path, name);
    await File(path).writeAsBytes(img.encodeJpg(image));
    return path;
  }

  test('the words get their place in a line', () {
    const line = PageLine('ab iii abab', 100, 0, 300, 20);
    final places = placeWords(line);
    expect(places, hasLength(3));
    expect(places.first.left, 100);
    expect(places.last.right, closeTo(300, .01));
    expect(places[1].left, greaterThan(places[0].right));
    double width(int i) => places[i].right - places[i].left;
    expect(width(2), closeTo(width(0) * 2, .01));
    const known = PageLine('a b', 0, 0, 9, 9, [
      (left: 1, right: 2),
      (left: 5, right: 8),
    ]);
    expect(placeWords(known), known.words);
    expect(placeWords(const PageLine('', 0, 0, 9, 9)), isEmpty);
  });

  test('the text lies on the pages of a PDF', () async {
    final pages = [
      await picture('1.jpg', 800, 1000),
      await picture('2.jpg', 600, 400),
    ];
    final plain = p.join(folder.path, 'belge.pdf');
    await File(plain).writeAsBytes(await pdfFromPages(pages));
    final pdf = await buildPdf(
      [for (final page in pages) (image: page, layout: null)],
      lines: [
        [
          const PageLine('Ağaç şöyle ışıldıyor', 80, 100, 500, 140),
          // A character that the font does not have.
          const PageLine('中 €', 80, 200, 500, 240),
        ],
        [const PageLine('İkinci sayfa', 60, 60, 300, 90)],
      ],
      font: font,
    );
    final text = latin1.decode(pdf);
    expect(
      RegExp(r'/MediaBox\[0 0 (\d+) (\d+)\]')
          .allMatches(text)
          .map((m) => (m[1], m[2])),
      [('400', '500'), ('300', '200')],
    );
    expect(text, contains('/ToUnicode'));
    expect(RegExp('/DCTDecode').allMatches(text), hasLength(2));
    // The pictures go in as they are.
    expect(pdf.length, lessThan(await File(plain).length() + 20000));
    if (Platform.environment['OUT'] case final out?) {
      await File(p.join(out, 'sayfalar.pdf')).writeAsBytes(pdf);
    }
  });

  test('a card keeps its dense pictures and its size', () async {
    final card = await layOutCard([
      await picture('on.jpg', 1712, 1080),
      await picture('arka.jpg', 1712, 1080),
    ]);
    final path = p.join(folder.path, 'duzgun.pdf');
    final page = p.join(folder.path, 'sayfa.jpg');
    await File(path).writeAsBytes(card.pdf);
    await File(page).writeAsBytes(card.pages.single);

    final before = readPlacedPictures(card.pdf)!;
    expect(before.pictures, hasLength(2));
    final front = before.pictures.first;
    expect(front.width, closeTo(85.6 / 25.4 * 72, .1));
    expect(front.bottom, greaterThan(before.pictures.last.bottom));
    expect(img.decodeJpg(front.jpeg)!.width, 1712);

    final pdf = await buildPdf(
      [(image: page, layout: path)],
      lines: [
        [const PageLine('Örnek kart', 1100, 1300, 1800, 1360)],
      ],
      font: font,
    );
    if (Platform.environment['OUT'] case final out?) {
      await File(p.join(out, 'kart1.pdf')).writeAsBytes(card.pdf);
      await File(p.join(out, 'kart2.pdf')).writeAsBytes(pdf);
    }
    final after = readPlacedPictures(pdf)!;
    expect(after.pictures.length, 2);
    for (final (i, part) in after.pictures.indexed) {
      expect(part.jpeg, before.pictures[i].jpeg);
      expect(part.left, closeTo(before.pictures[i].left, .01));
      expect(part.bottom, closeTo(before.pictures[i].bottom, .01));
      expect(part.height, closeTo(before.pictures[i].height, .01));
    }
  });

  test('a password locks the PDF', () async {
    final page = await picture('1.jpg', 800, 1000);
    final pdf = await buildPdf(
      [(image: page, layout: null)],
      lines: [
        [const PageLine('Gizli sözleşme', 80, 100, 500, 140)],
      ],
      font: font,
      password: 'şifre 123',
    );
    final text = latin1.decode(pdf);
    expect(text, contains('/Encrypt'));
    expect(text, contains('/AESV3'));
    // The picture is not there for anyone to take.
    final start = latin1.decode(
      (await File(page).readAsBytes()).sublist(0, 40),
    );
    expect(text, isNot(contains(start)));
    if (Platform.environment['OUT'] case final out?) {
      await File(p.join(out, 'sifreli.pdf')).writeAsBytes(pdf);
    }
  });

  test('other PDFs are left alone', () {
    expect(readPlacedPictures(utf8.encode('%PDF-1.4 başka')), isNull);
  });

  test('a Word file holds the paragraphs of every page', () async {
    final file = wordFile(['Bir <iki> & "üç"\n\nŞöyle\u0002', '', 'Son\n']);
    final parts = ZipDecoder().decodeBytes(file);
    String read(String name) => utf8.decode(parts.findFile(name)!.content);
    final body = read('word/document.xml');
    expect(RegExp('<w:p>').allMatches(body), hasLength(3));
    expect(RegExp('pageBreakBefore').allMatches(body), hasLength(1));
    expect(body, contains('Bir &lt;iki&gt; &amp; "üç"'));
    expect(body, isNot(contains('\u0002')));
    expect(read('[Content_Types].xml'), contains('/word/document.xml'));
    if (Platform.environment['OUT'] case final out?) {
      await File(p.join(out, 'belge.docx')).writeAsBytes(file);
    }
  });
}
