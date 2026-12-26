import 'dart:io';

import 'package:belge_tarayici/document_fixer.dart';
import 'package:belge_tarayici/document_store.dart';
import 'package:belge_tarayici/scanner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;
  setUp(() async => temp = await Directory.systemTemp.createTemp('kart_test'));
  tearDown(() => temp.delete(recursive: true));

  Future<String> picture(String name, img.Image image) async {
    final file = File(p.join(temp.path, name));
    await file.writeAsBytes(img.encodeJpg(image));
    return file.path;
  }

  img.Image plain(int width, int height, int red, int blue) =>
      img.Image(width: width, height: height)
        ..clear(img.ColorRgb8(red, 0, blue));

  test('knows cards and passport pages by their proportions', () {
    expect(cardSize(1712, 1080).width, 85.6);
    expect(cardSize(1712, 1080).height, closeTo(54, .1));
    expect(cardSize(1080, 1712).height, 85.6);
    expect(cardSize(1250, 880).width, 125);
  });

  test('puts both sides on one A4 page and keeps the originals', () async {
    final store = DocumentStore(Directory(p.join(temp.path, 'taramalar')));
    final document = await store.add(
      pdfPath: null,
      pagePaths: [
        await picture('on.jpg', plain(1712, 1080, 200, 0)),
        await picture('arka.jpg', plain(1712, 1080, 0, 200)),
      ],
      title: 'Kimlik',
      now: DateTime(2026, 12, 26, 11, 5),
    );
    expect(document.name, 'Kimlik 26.12.2026 11.05');
    expect(document.pagePaths, hasLength(2));
    expect(await File(document.pdfPath).length(), greaterThan(1000));

    final card = await store.addCardPage(document);
    final page = img.decodeJpg(
      await File(card.pagePaths.single).readAsBytes(),
    )!;
    expect([page.width, page.height], [2894, 4093]);
    List<int> column(bool Function(img.Pixel) test) => [
      for (var y = 0; y < page.height; y++)
        if (test(page.getPixel(page.width ~/ 2, y))) y,
    ];
    final front = column((pixel) => pixel.r > 150 && pixel.g < 100);
    final back = column((pixel) => pixel.b > 150 && pixel.g < 100);
    const dotsPerMm = 350 / 25.4;
    expect(front.length / dotsPerMm, closeTo(54, .3));
    expect((back.first - front.last) / dotsPerMm, closeTo(10, .3));
    // Across the front: 85.6 mm.
    final across = [
      for (var x = 0; x < page.width; x++)
        if (page.getPixel(x, front[front.length ~/ 2]).g < 128) x,
    ];
    expect(across.length / dotsPerMm, closeTo(85.6, .3));

    final original = await store.showOriginal(card, true);
    expect(original.pagePaths, hasLength(2));
  });

  test('turns gallery pictures upright', () async {
    final sideways = plain(300, 200, 200, 0)..exif.imageIfd.orientation = 6;
    final path = await picture('foto.jpg', sideways);
    final upright = img.decodeJpg(
      await File((await uprightJpegs([path])).single).readAsBytes(),
    )!;
    expect([upright.width, upright.height], [200, 300]);
  });
}
