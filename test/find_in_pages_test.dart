import 'dart:ui';

import 'package:belge_tarayici/find_in_pages.dart';
import 'package:belge_tarayici/page_lines.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const size = Size(1000, 2000);
  const pages = [
    [
      PageLine('Kira SÖZLEŞMESİ', 100, 200, 500, 240, [
        (left: 100, right: 200),
        (left: 220, right: 500),
      ]),
      PageLine('Ev sahibi ile kira-', 100, 300, 900, 340),
      PageLine('cı anlaştı. Bu söz-', 100, 350, 900, 390),
    ],
    [PageLine('Kira her ay ödenir', 100, 100, 700, 140)],
  ];
  List<PlaceHit> find(String query) =>
      findPlaces(query, pages, const [size, size]);

  test('finds every place, also without Turkish letters', () {
    final hits = find('kira');
    expect(hits.map((hit) => hit.page), [0, 0, 1]);
    final box = hits.first.boxes.single;
    expect(box.left, closeTo(.1, .001));
    expect(box.right, closeTo(.2, .001));
    expect(box.top, closeTo(.1, .001));
    expect(box.bottom, closeTo(.12, .001));
    expect(find('sozles').single.boxes.single.left, closeTo(.22, .001));
    // Only the found part of the word.
    expect(find('sozles').single.boxes.single.right, lessThan(.45));
  });

  test('finds words that go on in the next line', () {
    expect(find('kiracı').single.boxes, hasLength(2));
    expect(find('kiracı anlaştı').single.boxes, hasLength(2));
    // The hyphen at the end of the page stays.
    expect(find('söz-'), hasLength(1));
  });

  test('looks for single words when they are not together', () {
    expect(find('ödenir sahibi').map((hit) => hit.page), [0, 1]);
    expect(find('yok böyle'), isEmpty);
    expect(find('k'), isEmpty);
    expect(find('  '), isEmpty);
  });

  test('a page without a readable picture is left out', () {
    expect(findPlaces('kira', pages, const [null, size]), hasLength(1));
  });
}
