import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:belge_tarayici/excel_file.dart';
import 'package:belge_tarayici/page_lines.dart';
import 'package:belge_tarayici/receipt.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Rows of a receipt; two pieces with three spaces between them stand far
/// apart and are read as two lines.
List<PageLine> page(String text) => [
  for (final (row, line) in text.trim().split('\n').indexed)
    for (final (index, piece) in line.trim().split(RegExp(' {3,}')).indexed)
      PageLine(
        piece,
        index * 500 + 20,
        row * 40 + index * 3,
        index * 500 + 400,
        row * 40 + 30 + index * 3,
      ),
];

const market = '''
ÖRNEK MARKET A.Ş.
Çınar Mah. Deniz Cad. No:12 Kadıköy
KADIKÖY V.D. 1234567890
TARİH: 28/12/2026   SAAT: 14:32
FİŞ NO: 0045
EKMEK %1   *12,50
SÜT 1L %1   *38,90
2 AD X 15,00
DEFTER %10   *30,00
DETERJAN %20   *1.189,90
İNDİRİM   -20,00
ARA TOPLAM   *1.251,30
TOPKDV   *201,83
TOPLAM   *1.251,30
KREDİ KARTI   *1.251,30
KART NO: **** 1234
EKÜ NO: 0001   Z NO: 0123
''';

void main() {
  test('reads a receipt of a market', () {
    final receipt = readReceipt(page(market));
    expect(receipt.shop, 'ÖRNEK MARKET A.Ş.');
    expect(receipt.date, DateTime(2026, 12, 28));
    expect(receipt.number, '0045');
    expect(receipt.total, 125130);
    expect(receipt.vat, 20183);
    expect(receipt.items, [
      (name: 'EKMEK', vatRate: 1, amount: 1250),
      (name: 'SÜT 1L', vatRate: 1, amount: 3890),
      (name: 'DEFTER', vatRate: 10, amount: 3000),
      (name: 'DETERJAN', vatRate: 20, amount: 118990),
      (name: 'İNDİRİM', vatRate: null, amount: -2000),
    ]);
    expect(receipt.itemsFit, isTrue);
    expect(receipt.sure, isTrue);
  });

  test('gets along with misread letters and missing parts', () {
    final receipt = readReceipt(
      page('''
HOŞGELDİNİZ
Köşe Lokantası
05.01.27 12:10
Fiş No 7
MERCİMEK   % 10   90.00
T0PLAM
180,00
KDV %10   16,36
NAKİT   200,00
PARA ÜSTÜ   20,00
'''),
    );
    expect(receipt.shop, 'Köşe Lokantası');
    expect(receipt.date, DateTime(2027, 1, 5));
    expect(receipt.number, '7');
    expect(receipt.total, 18000);
    expect(receipt.vat, 1636);
    // Neither the items nor the paid amount say the same.
    expect(receipt.sure, isFalse);
    expect(receipt.itemsFit, isFalse);
  });

  test('reads made-up receipts as the phone saw them', () {
    // What the readers on the phone made of three drawn receipts.
    final pages = (jsonDecode(
      File('test/data_fisler.json').readAsStringSync(),
    ) as List<Object?>).cast<List<Object?>>();
    final receipts = [
      for (final page in pages)
        readReceipt([
          for (final line in page.cast<List<Object?>>())
            PageLine.fromJson(line),
        ]),
    ];
    expect(
      [
        for (final r in receipts)
          (r.shop, formatDay(r.date!), r.number, r.vat, r.total, r.sure),
      ],
      [
        ('ÖRNEK MARKET A.Ş.', '28.12.2026', '0045', 3489, 27130, true),
        ('KÖŞE LOKANTASI', '27.12.2026', '0113', 4091, 45000, true),
        ('YILDIZ KIRTASİYE', '26.12.2026', '21', 20825, 124950, true),
      ],
    );
    expect(receipts.every((receipt) => receipt.itemsFit), isTrue);
    expect(receipts.first.items.last, (
      name: 'ÇAMAŞIR DETERJ',
      vatRate: 20,
      amount: 18990,
    ));
  });

  test('says nothing about a page that is no receipt', () {
    final receipt = readReceipt(
      page('Bu bir kitap sayfası.\nBugün 31.02.2026 değil.'),
    );
    expect(receipt.total, isNull);
    expect(receipt.date, isNull);
    expect(receipt.items, isEmpty);
    expect(readReceipt(const []).shop, '');
  });

  test('a tax that cannot be right is left out', () {
    final receipt = readReceipt(page('TOPKDV   *100,00\nTOPLAM   *120,00'));
    expect(receipt.total, 12000);
    expect(receipt.vat, isNull);
  });

  test('writes and reads amounts', () {
    expect(formatMoney(123456789), '1.234.567,89');
    expect(formatMoney(5), '0,05');
    expect(formatMoney(-123400), '-1.234,00');
    for (final kurus in [0, 7, 99900, 100000, 123456789]) {
      expect(parseMoney(formatMoney(kurus)), kurus);
    }
    expect(parseMoney('1234.5'), 123450);
    expect(parseMoney('₺ 12'), 1200);
    expect(parseMoney('12,5,1'), isNull);
    expect(parseMoney('on'), isNull);
    expect(parseDay('5.1.2027'), DateTime(2027, 1, 5));
    expect(parseDay('5 Ocak'), isNull);
  });

  test('a receipt survives being kept', () {
    final receipt = readReceipt(page(market));
    final back = Receipt.fromJson(
      jsonDecode(jsonEncode(receipt.toJson())) as Map<String, Object?>,
    );
    expect(back.toJson(), receipt.toJson());
    expect(back.date, receipt.date);
  });

  test('makes an Excel file with a sum', () async {
    final file = receiptTable([
      readReceipt(page(market)),
      const Receipt(shop: 'A & B <c>', total: 1050),
      const Receipt(),
    ]);
    final parts = ZipDecoder().decodeBytes(file);
    String read(String name) => utf8.decode(parts.findFile(name)!.content);
    final sheet = read('xl/worksheets/sheet1.xml');
    expect(sheet, contains('<f>SUM(E2:E4)</f><v>1261.80</v>'));
    expect(sheet, contains('A &amp; B &lt;c&gt;'));
    expect(sheet, contains('Toplam bulunamadı'));
    if (Platform.environment['OUT'] case final out?) {
      await File(p.join(out, 'fisler.xlsx')).writeAsBytes(file);
    }
  });
}
