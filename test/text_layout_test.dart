import 'package:belge_tarayici/text_layout.dart';
import 'package:belge_tarayici/turkish_words.dart';
import 'package:flutter_test/flutter_test.dart';

OcrLine line(String text, double left, double top, double right) =>
    OcrLine(text, left, top, right, top + 20);

void main() {
  test('joins printed lines into paragraphs', () {
    expect(
      layoutText([
        line('Çocuk hakları bütün', 0, 0, 500),
        line('çocukları kapsar.', 0, 30, 300),
        line('Yeni bir paragraf', 0, 60, 280),
      ]),
      'Çocuk hakları bütün çocukları kapsar.\nYeni bir paragraf',
    );
  });

  test('joins words split at the end of a line', () {
    expect(
      layoutText([
        line('Ulusal ve uluslar-', 0, 0, 500),
        line('arası hukuk, Türk-', 0, 30, 500),
        line('İslam tarihi', 0, 60, 200),
      ]),
      'Ulusal ve uluslararası hukuk, Türk- İslam tarihi',
    );
  });

  test('puts the pieces of a widely spaced line together', () {
    expect(
      layoutText([
        line('Kanunu,', 420, 2, 500),
        line('Çocuk', 0, 0, 90),
        line('Koruma', 200, 1, 300),
        line('16.04.2010', 0, 30, 150),
      ]),
      'Çocuk Koruma Kanunu, 16.04.2010',
    );
  });

  test('reads columns one after the other, below their heading', () {
    final lines = [line('Başlık', 0, 0, 1000)];
    for (var i = 0; i < 6; i++) {
      lines
        ..add(line('sağ$i', 520, 40.0 + 30 * i, 1000))
        ..add(line('sol$i', 0, 40.0 + 30 * i, 480));
    }
    expect(
      layoutText(lines),
      'Başlık\n\nsol0 sol1 sol2 sol3 sol4 sol5\n\n'
      'sağ0 sağ1 sağ2 sağ3 sağ4 sağ5',
    );
  });

  test('has no text for an empty page', () {
    expect(layoutText([]), '');
    expect(layoutText([line(' ', 0, 0, 10)]), '');
  });

  test('joins a sentence where a curled page moves the margin', () {
    expect(
      layoutText([
        line('Resmin altındaki geniş yazı', 0, 0, 500),
        line('Komite, belirli konularda', 0, 60, 430),
        line('araştırma isteyebilir.', 0, 90, 400),
        line('elma', 0, 120, 60),
        line('armut', 0, 150, 70),
      ]),
      'Resmin altındaki geniş yazı\nKomite, belirli konularda araştırma '
      'isteyebilir.\nelma\narmut',
    );
  });

  test('corrects words with what the other readings saw', () {
    final known = TurkishWords.of(['istediği', 'yolda', 'kaldı', 'bütün']);
    expect(
      layoutText([
        const OcrLine('Bunu herkesin iste-', 0, 0, 500, 20),
        const OcrLine(
          "liği belliydi, Ankara'",
          0,
          30,
          500,
          50,
          starts: ['diği'],
        ),
        const OcrLine('nın yolunda. O yolda.', 0, 60, 500, 80),
        const OcrLine('kaldı bütün gün.', 0, 90, 300, 110),
      ], known: known),
      "Bunu herkesin istediği belliydi, Ankara'nın yolunda. O yolda, "
      'kaldı bütün gün.',
    );
  });
}
