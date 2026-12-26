import 'package:belge_tarayici/text_merge.dart';
import 'package:flutter_test/flutter_test.dart';

/// "word:confidence" separated by spaces.
List<ReadWord> read(String words) => [
  for (final word in words.split(' '))
    (
      text: word.substring(0, word.lastIndexOf(':')),
      confidence: double.parse(word.substring(word.lastIndexOf(':') + 1)),
    ),
];

void main() {
  test('corrects misread letters and keeps the punctuation', () {
    // Real mistakes from a faded page.
    expect(
      mergeReadings(
        'sekilde itade cdilmesini cesaretlendirir.',
        read('şekilde:94 ifade:96 edilmesini:96 cesaretlendirir...:41'),
      ),
      'şekilde ifade edilmesini cesaretlendirir.',
    );
    expect(
      mergeReadings(
        'vurulması ve farkndalık üzerinde çalışılr.',
        read('vurulması:96 ve:96 farkındalık:96 üzerinde:97 çalışılır,:49'),
      ),
      'vurulması ve farkındalık üzerinde çalışılır.',
    );
  });

  test('ignores extra marks in the second reading', () {
    expect(
      mergeReadings(
        'olarak tanımlarıZ.',
        read('::39 olarak:96 tanımlarız.:95 iğ:0 K:0'),
      ),
      'olarak tanımlarız.',
    );
  });

  test('keeps words that the second reading missed or garbled', () {
    expect(
      mergeReadings('Deneysel Bilişsel notlar', read('o:20 yu:30 notlar:95')),
      'Deneysel Bilişsel notlar',
    );
    expect(mergeReadings('uzaktan', read('pedi:90')), 'uzaktan');
    expect(mergeReadings('Aynen kalsın', const []), 'Aynen kalsın');
  });

  test('does not repeat a word when two were read as one', () {
    expect(
      mergeReadings('Her ailenin dengesi', read('Herailenin:92 dengesi:96')),
      'Her ailenin dengesi',
    );
    expect(
      mergeReadings('istek var mı ?', read('istek:97 varmı:90 ?:72')),
      'istek var mı ?',
    );
  });

  test('never changes numbers or web addresses', () {
    expect(
      mergeReadings(
        '24.08.2010 www.unicef.org.tr sayfa 13',
        read('24.06.2010:96 www.unlcef.org.tr:96 sayfa:96 18:96'),
      ),
      '24.08.2010 www.unicef.org.tr sayfa 13',
    );
  });
}
