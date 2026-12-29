import 'package:belge_tarayici/document_store.dart';
import 'package:belge_tarayici/text_search.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('compares letters without their marks, place by place', () {
    const text = 'İğne ÇÖP şişe Hâlâ ILIK IŞIK';
    expect(searchKey(text), 'igne cop sise hala ilik isik');
    expect(searchKey(text), hasLength(text.length));
  });

  test('needs every word, in the name or in the text', () {
    final words = searchWords('  Kira  ocak ');
    expect(words, ['kira', 'ocak']);
    expect(hasWords(words, 'Kira 2026', ['Şubat', 'OCAK ayı']), isTrue);
    expect(hasWords(words, 'Kira 2026', ['Şubat']), isFalse);
  });

  test('shows the page with most of the words', () {
    final far = 'dolgu ' * 30;
    final hit = findInText(searchWords('kedi köpek'), [
      'kedi',
      '$far bir kedi ve\nbir Köpek $far',
      'köpek',
    ])!;
    expect(hit.page, 1);
    expect(hit.snippet, startsWith('…dolgu'));
    expect(hit.snippet, endsWith('…'));
    expect(
      [
        for (final mark in hit.marks)
          hit.snippet.substring(mark.start, mark.end),
      ],
      ['kedi', 'Köpek'],
    );
    expect(findInText(['yok'], ['kedi']), isNull);
  });

  test('marks words that overlap only once', () {
    final hit = findInText(['kitap', 'kitaplar'], ['kitaplar'])!;
    expect(hit.marks, [(start: 0, end: 5)]);
  });
}
