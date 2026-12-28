import 'package:belge_tarayici/text_merge.dart';
import 'package:belge_tarayici/turkish_words.dart';
import 'package:flutter_test/flutter_test.dart';

/// "word:confidence" separated by spaces.
List<ReadWord> read(String words) => [
  for (final word in words.split(' '))
    (
      text: word.substring(0, word.lastIndexOf(':')),
      confidence: double.parse(word.substring(word.lastIndexOf(':') + 1)),
    ),
];

final known = TurkishWords.of(
  'şekilde sekilde ifade edilmesini farkındalık çalışılır tanımlarız her ailenin var '
          'varmı mı istek an tamamlayamayan tekrarlayınız yazınız yazımız demek '
          'dernek derneklere kurma yaşla yaşta anahtarıyla çocuk kendi genç bir reşit '
          'yararına aykırı aykırılığı altındaki alandaki sahiptir aile devlet '
          'sayılma'
      .split(' '),
);

String merge(String line, List<ReadWord> second) =>
    mergeReadings(line, second, known);

void main() {
  test('finds words in the list, also in Turkish capitals', () {
    expect(known.contains('ŞEKİLDE'), isTrue);
    expect(known.contains('yazınız'), isTrue);
    expect(known.contains('an'), isTrue);
    expect(known.contains('demeklere'), isFalse);
    expect(known.contains(''), isFalse);
  });

  test('joins a word that was broken in two', () {
    expect(
      merge(
        'gelişimlerini tamamlayamay an',
        read('gelişimlerini:96 tamamlayamayan:95'),
      ),
      'gelişimlerini tamamlayamayan',
    );
    expect(
      merge('dönerek tekrarlay inız.', read('dönerek:95 tekrarlayınız.:96')),
      'dönerek tekrarlayınız.',
    );
  });

  test('keeps a real word unless the second reading is sure', () {
    expect(merge('Y yazınız.', read('Y:91 yazımız.:72')), 'Y yazınız.');
    expect(merge('sekilde', read('şekilde:73')), 'şekilde');
    expect(merge('dernek', read('demeklor:95')), 'dernek');
  });

  test('puts back rn only where m gives no real word', () {
    expect(
      merge(
        'demek kurma ve kurulu demeklere',
        read('demek:93 kurma:96 ve:96 kurulu:93 demeklere:48'),
      ),
      'demek kurma ve kurulu derneklere',
    );
  });

  test('repairs words without a second reading', () {
    expect(merge('anahtarıylu', const []), 'anahtarıyla');
    expect(merge('tekrarlayınız olurdu', const []), 'tekrarlayınız olurdu');
  });

  test('joins a broken word that also lost letters', () {
    expect(merge('tekrarluy nz.', read('tekrarlayınız.:89')), 'tekrarlayınız.');
  });

  test('reads a faded comma, but keeps sentences and abbreviations', () {
    expect(merge('çocuk. kendi', const []), 'çocuk, kendi');
    for (final line in ['çocuk. Kendi', 'vb. kendi', 'prof. kendi', 'son.']) {
      expect(merge(line, const []), line);
    }
  });

  test('does not lose the first letter of a line', () {
    expect(
      merge('Cevaplarınızın tümü', read('evaplarınızın:85 tümü:96')),
      'Cevaplarınızın tümü',
    );
  });

  test('uses the better reading of real lines from a phone', () {
    // Both readings as Android gave them for the same book page.
    final cases = {
      (
        'genç bir y aşta reșit say ima hariç. 18',
        'genç:96 bir:96 yaşta:93 reşit:96 sayılma:96 hariç.:85 18:96',
      ): 'genç bir yaşta reşit sayılma hariç. 18',
      ('yararına aykınılığı', 'yararına:95 aykırı:94 lığı:82'):
          'yararına aykırılığı',
      ('Birleşmiş Sözleşmesi dir.', 'Birleşmiş:97 Sözleşmesi”dir.:68'):
          'Birleşmiş Sözleşmesi"dir.',
      ('tamamlay amay an', 'tamamlayamayan:75'): 'tamamlayamayan',
      ('Devlet. aile', 'Devlet,:93 aile:95'): 'Devlet, aile',
      ('hakkına sahiptir.', 'hakkına:96 sahiptir,:92'): 'hakkına sahiptir.',
      ('kurma demek', 'kurma:96 dernek:96'): 'kurma dernek',
      ('kurma dernek', 'kurma:96 demek:93'): 'kurma dernek',
      ('Uygulamalı Test"\'e', 'Uygulamalı:96 Teste:55'): 'Uygulamalı Test"e',
      ('anahtarıylu', 'anahtarıyla:8'): 'anahtarıyla',
      ('O Devletler, çocuğun', '):81 Devletler,:95 çocuğun:95'):
          'O Devletler, çocuğun',
    };
    for (final MapEntry(:key, :value) in cases.entries) {
      expect(merge(key.$1, read(key.$2)), value);
    }
  });

  test('knows which lines need another look', () {
    expect(hasUnknownWord('altındaki her', known), isFalse);
    expect(hasUnknownWord('alundaki her', known), isTrue);
    expect(merge('alundaki her', const []), 'alundaki her');
    expect(merge('alundaki her', read('altındaki:94 her:96')), 'altındaki her');
  });

  test('puts back a closing quotation mark', () {
    expect(merge('"Var Teste', read('“Var:90 Test”e:87')), '"Var Test"e');
  });

  test('repairs parentheses only on a page of such questions', () {
    const broken = '1. (Fiziksel\n4 (0Çocuğun\n6. 0Çocukların\n8. (Devamı)';
    const clean = '\n2. ( ) Bir\n3. ( ) İki\n5. ( ) Üç';
    expect(repairQuestions(broken), broken);
    expect(
      repairQuestions('1. (Fiziksel\n4 (0Çocuğun\n6. 0Çocukların$clean'),
      '1. ( ) Fiziksel\n4. ( ) Çocuğun\n6. ( ) Çocukların$clean',
    );
    const others = '7. Devlet\n20 Kasım\n(Not) son\n8. (Ek) son';
    expect(repairQuestions('$others$clean'), '$others$clean');
  });

  test('writes empty parentheses of a question alike', () {
    for (final start in ['4. (0 ', '4. () ', '4. ()', '4. ( ) ', '4. ( ']) {
      expect(
        merge(
          '$start'
          'Çocuğun',
          const [],
        ),
        '4. ( ) Çocuğun',
      );
    }
    expect(merge('(0 Çocuğun', const []), '( ) Çocuğun');
    for (final line in [
      '(O gün',
      '( Ek bilgi',
      '(O gün) geldi',
      '1. (a) şıkkı',
      '(0 derece) su',
    ]) {
      expect(merge(line, const []), line);
    }
  });

  test('corrects misread letters and keeps the punctuation', () {
    // Real mistakes from a faded page.
    expect(
      merge(
        'sekilde itade cdilmesini cesaretlendirir.',
        read('şekilde:94 ifade:96 edilmesini:96 cesaretlendirir...:41'),
      ),
      'şekilde ifade edilmesini cesaretlendirir.',
    );
    expect(
      merge(
        'vurulması ve farkndalık üzerinde çalışılr.',
        read('vurulması:96 ve:96 farkındalık:96 üzerinde:97 çalışılır,:49'),
      ),
      'vurulması ve farkındalık üzerinde çalışılır.',
    );
  });

  test('ignores extra marks in the second reading', () {
    expect(
      merge(
        'olarak tanımlarıZ.',
        read('::39 olarak:96 tanımlarız.:95 iğ:0 K:0'),
      ),
      'olarak tanımlarız.',
    );
  });

  test('keeps words that the second reading missed or garbled', () {
    expect(
      merge('Deneysel Bilişsel notlar', read('o:20 yu:30 notlar:95')),
      'Deneysel Bilişsel notlar',
    );
    expect(merge('uzaktan', read('pedi:90')), 'uzaktan');
    expect(merge('Aynen kalsın', const []), 'Aynen kalsın');
  });

  test('does not repeat a word when two were read as one', () {
    expect(
      merge('Her ailenin dengesi', read('Herailenin:92 dengesi:96')),
      'Her ailenin dengesi',
    );
    expect(
      merge('istek var mı ?', read('istek:97 varmı:90 ?:72')),
      'istek var mı ?',
    );
  });

  test('never changes numbers or web addresses', () {
    expect(
      merge(
        '24.08.2010 www.unicef.org.tr sayfa 13',
        read('24.06.2010:96 www.unlcef.org.tr:96 sayfa:96 18:96'),
      ),
      '24.08.2010 www.unicef.org.tr sayfa 13',
    );
  });

  test('drops what pencil lines are read as', () {
    expect(merge('_ çocuk_ \\kendi | genç', const []), 'çocuk kendi genç');
    expect(
      merge('Ad: ____ www.a.gov.tr/a_b', const []),
      'Ad: ____ www.a.gov.tr/a_b',
    );
  });

  group('a word that a line broke in two', () {
    final words = TurkishWords.of(
      'gelişigüzel okumak istediği iste itiraflar iti raflara söyler söy '
              'geldi ve kitabı masaya'
          .split(' '),
    );

    test('takes the reading that makes a word', () {
      expect(joinBroken(['iste-'], ['liği', 'diği'], words), 'istediği');
      expect(joinBroken(['oku-'], ['nak'], words), 'okumak');
      expect(
        joinBroken(['gelişi-'], ['Güzel,', 'güzel,'], words),
        'gelişigüzel,',
      );
    });

    test('knows a hyphen that was not seen or looked like a full stop', () {
      expect(joinBroken(['söy', 'söy-'], ['ler'], words), 'söyler');
      expect(joinBroken(['iti.'], ['raflara'], words), 'itiraflara');
    });

    test('leaves two words alone', () {
      expect(joinBroken(['kitabı'], ['masaya'], words), isNull);
      expect(joinBroken(['geldi.'], ['ve'], words), isNull);
      expect(joinBroken(['Türk-'], ['İslam'], words), isNull);
    });
  });

  test('closes the gap before the suffix of a name', () {
    expect(joinSuffixes("bugün Ankara' nın içinde"), "bugün Ankara'nın içinde");
    expect(joinSuffixes("'Ankara' ne güzel"), "'Ankara' ne güzel");
    expect(joinSuffixes("Ankara' nınki"), "Ankara' nınki");
  });

  test('replaces digits that were read inside a word', () {
    expect(merge('ya5ta', read('yaşta:95')), 'yaşta');
    expect(merge('12 yaşta', read('12:95 yaşta:95')), '12 yaşta');
    expect(merge('A1', read('Aı:95')), 'A1');
  });

  test('finds a short word that was missed at the start of a line', () {
    expect(missedStart('Yılmaz geldi', read('şı:80 Yılmaz:95 geldi:95')), [
      'şı',
    ]);
    expect(missedStart('Yılmaz geldi', read('|:80 Yılmaz:95')), isEmpty);
    expect(missedStart('Yılmaz geldi', read('şı:20 Yılmaz:95')), isEmpty);
    expect(missedStart('Yılmaz geldi', read('bambaşka:90 bir:90')), isEmpty);
  });

  test('takes a comma that only the second reading saw at the end', () {
    expect(merge('her aile', read('her:96 aile,:96')), 'her aile,');
    expect(merge('aile var', read('aile,:96 var:96')), 'aile var');
  });

  test('corrects letters that Turkish cannot have in that place', () {
    final words = TurkishWords.of([
      'yeni', 'veni', 'tekrar', 'sorulabilir', 'değişen', 'yaşadığı', //
      'saatler', 'makale', 'ilk', 'dünyaya',
    ]);
    String fix(String line) => mergeReadings(line, const [], words);
    expect(fix('veni'), 'yeni');
    expect(fix('Tckrar dünyaya'), 'Tekrar dünyaya');
    expect(fix('sörülabilir.'), 'sorulabilir.');
    expect(fix('dežişen'), 'değişen');
    expect(fix('vaşadığı'), 'yaşadığı');
    expect(fix('Örneğin. "Bir'), 'Örneğin, "Bir');
    expect(fix('l-5 ya da l–7'), '1-5 ya da 1–7');
    // Unknown words without one clear answer stay.
    expect(fix('Schcnk saatlerinki'), 'Schcnk saatlerinki');
  });

  test('closes a gap within a word without a second reading', () {
    final words = TurkishWords.of(['makale', 'ilk', 'bir']);
    String fix(String line) => mergeReadings(line, const [], words);
    expect(fix('makaley le ilk'), 'makaleyle ilk');
    expect(fix('gelsey diniz bir'), 'gelseydiniz bir');
    expect(fix('makale ve ilk'), 'makale ve ilk');
  });

  test('puts a space after a question that runs into the next sentence', () {
    expect(merge('istek mı?Her aile', const []), 'istek mı? Her aile');
  });

  test('loses no word where two sentences were read as one word', () {
    final words = TurkishWords.of(['isterdiniz', 'tekrar', 'dünyaya']);
    expect(
      mergeReadings(
        'isterdiniz?,"Tekrar dünyaya',
        read('isterdiniz?”,:85 “Tekrar:96 dünyaya:93'),
        words,
      ),
      'isterdiniz?", "Tekrar dünyaya',
    );
  });

  test('keeps initials beside a word both readings have', () {
    expect(
      merge(
        'ilk olarak E. K. Strong',
        read('ilk:95 olarak:95 E.K.:92 Strong:96'),
      ),
      'ilk olarak E. K. Strong',
    );
  });

  test('puts back the dot of a large İ at the start of a line', () {
    expect(
      merge('ilgi alanları', read('İlgi:94 alanları:96')),
      'İlgi alanları',
    );
    expect(merge('bir ilgi', read('bir:96 İlgi:94')), 'bir ilgi');
  });

  test('lets two readings of three win', () {
    String third(String line, String second, String third) => mergeThird(
      line,
      read(second),
      merge(line, read(second)),
      read(third),
      known,
    );
    expect(
      third('Kuder ilgi', 'Kuder:90 ilgi:96', 'Cuder:82 ilgi:96'),
      'Kuder ilgi',
    );
    expect(
      third('kişi tip için', 'kişi:93 up:69 için:96', 'kişi:96 tıp:96 için:96'),
      'kişi tıp için',
    );
  });

  test('looks again at a word that only an unsure reading saw', () {
    expect(
      hasUnsureWord(
        'kişi tip için',
        read('kişi:93 up:69 için:96'),
        'kişi up için',
      ),
      isTrue,
    );
    expect(
      hasUnsureWord(
        'kişi tip için',
        read('kişi:93 tıp:69 için:96'),
        'kişi tıp için',
      ),
      isFalse,
    );
  });

  test('keeps foreign letters that only the first reading knows', () {
    expect(
      merge('Albay Picquart', read('Albay:97 Picguart:93')),
      'Albay Picquart',
    );
    expect(
      merge("Yarbay Picquart'in", read("Yarbay:97 Picguart'ın:93")),
      "Yarbay Picquart'ın",
    );
    expect(merge("de Morès'in", read("de:93 Morös'in:92")), "de Morès'in");
  });

  test('puts the apostrophe of a name back', () {
    expect(
      merge(
        "Scheurer-Kestner in adalet",
        read("Scheurer-Kestner'in:76 adalet:97"),
      ),
      "Scheurer-Kestner'in adalet",
    );
  });

  test('writes "hiçbir şey" as two words when it is printed so', () {
    final known = TurkishWords.of(['hiçbirşey', 'hiçbir', 'şey']);
    for (final line in ['hiçbirşey', 'hiçbir gey']) {
      expect(
        mergeReadings(line, read('hiçbir:94 şey:95'), known),
        'hiçbir şey',
      );
    }
    expect(
      mergeReadings('hiçbirşey', read('hiçbirşey:95'), known),
      'hiçbirşey',
    );
  });

  test('reads a large I after a capital as a small ı', () {
    expect(merge('KIsa süre', read('Kısa:97 süre:96')), 'Kısa süre');
    expect(merge('KISA', read('Kısa:97')), 'KISA');
  });

  test('keeps a word whole of which a letter was cut off', () {
    final known = TurkishWords.of(['yargıçlar', 'etkiledi']);
    expect(
      mergeReadings(
        'yargıçları etkiledi',
        read('yargıçlar:97 ı:45 etkiledi:97'),
        known,
      ),
      'yargıçları etkiledi',
    );
  });

  test('puts back a thin last letter', () {
    final known = TurkishWords.of(['genelkurmay']);
    expect(
      mergeReadings('genelkurmay', read('genelkurmayı:93'), known),
      'genelkurmayı',
    );
    expect(
      mergeReadings('genelkurmay', read('genelkurmayı:70'), known),
      'genelkurmay',
    );
  });

  test('repairs the lost start of a line in a broken word', () {
    final known = TurkishWords.of(['çocukları', 'oldugunu', 'olduğunu']);
    expect(joinBroken(['çocukla-'], ['n'], known), 'çocukları');
    expect(joinBroken(['saklıyor-'], ['ar.'], known), 'saklıyorlar.');
    expect(merge('ğunu açtı', read('gunu:90 açtı:95')), 'ğunu açtı');
  });

  test('finds the end of a line that the first reading passed over', () {
    final known = TurkishWords.of(['onu', 'koşar', 'kapatır']);
    String? whole(String line, String second) =>
        withMissedEnd(line, read(second), known);
    expect(whole('kapatır. koşar,', 'koşar,:95 onu:90'), 'kapatır. koşar, onu');
    expect(whole('ve General Gonse\'', "Gonse'un:80"), "ve General Gonse'un");
    expect(
      whole('kapatır. koşar,', 'koşar,:95 kor-:90'),
      'kapatır. koşar, kor-',
    );
    // Marks in the margin.
    expect(whole('kapatır. koşar,', 'koşar,:95 l:90'), isNull);
    expect(whole('kapatır. koşar,', 'koşar,:95 onu:30'), isNull);
    expect(whole('kapatır. koşar,', 'koşar,:95 lij:90'), isNull);
    expect(whole('kapatır. koşar,', 'kapatır.:95 koşar,:95'), isNull);
  });

  test('puts suffixes right', () {
    final known = TurkishWords.of(['koy', 'gerçeği', 'ortaya']);
    expect(
      mergeReadings('ortaya koy abilirdi.', [], known),
      'ortaya koyabilirdi.',
    );
    expect(mergeReadings("Clam'n Gonse'n", [], known), "Clam'ın Gonse'n");
    expect(mergeReadings("Rock'n Roll", [], known), "Rock'n Roll");
  });

  test('knows that some endings cannot be right', () {
    final known = TurkishWords.of(['oldugunu', 'olduğunu']);
    expect(joinBroken(['oldu-'], ['gunu'], known), 'olduğunu');
    expect(merge("bu Avrupa'y1", read("bu:95 Avrupa'y1:60")), "bu Avrupa'yı");
    // This one leads to a footnote.
    expect(
      merge("bu Avrupa'yı1", read("bu:95 Avrupa'yı1:60")),
      "bu Avrupa'yı1",
    );
  });

  test('loses no word when a pencil line joins two', () {
    expect(
      merge('çocuk_kendi. Genç', read('kendi.:95 Genç:95')),
      'çocuk kendi. Genç',
    );
    expect(merge('çocuk+kendi', read('kendi:95')), 'çocuk+kendi');
    expect(
      merge('sayılma. Her', read('sayıl:96 ma.:95 Her:96')),
      'sayılma. Her',
    );
  });

  test('does not add the start of a word that a pencil line cut', () {
    expect(
      missedStart('değerlendirmesi var', read('değ:80 değerlendirmesi:95')),
      isEmpty,
    );
  });

  test('reads ranges of numbers', () {
    expect(
      merge(
        'her çocukl-5 ya da -J istek',
        read('her:96 çocuk:92 1-5:93 ya:95 da:95 1—7:92 istek:96'),
      ),
      'her çocuk 1-5 ya da 1-7 istek',
    );
  });

  test('keeps the first letter of a line that the cut has touched', () {
    expect(
      merge('dileğinizi sorsa', read('lileğinizi:85 sorsa:96')),
      'dileğinizi sorsa',
    );
  });

  test('opens a quotation that is closed on the same line', () {
    expect(
      merge('birlikte Anormal Zekâ"', read('birlikte:93 “Anormal:70 Zekâ”:96')),
      'birlikte "Anormal Zekâ"',
    );
  });

  test('keeps a whole word that the second reading broke', () {
    final words = TurkishWords.of(['birinde', 'biride', 'biri', 'de']);
    expect(mergeReadings('birinde', read('biri:74 de:96'), words), 'birinde');
  });

  test('removes specks after a word and capitals within one', () {
    final words = TurkishWords.of(['yazılar', 'kısımlara', 'da', 've']);
    String fix(String line) => mergeReadings(line, const [], words);
    expect(fix('kIsımlara ye'), 'kısımlara ve');
    expect(fix('yazılar.. da'), 'yazılar da');
    expect(fix('yazılar,. ve'), 'yazılar, ve');
  });
}
