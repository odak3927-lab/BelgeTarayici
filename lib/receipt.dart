import 'document_store.dart';
import 'page_lines.dart';
import 'text_layout.dart';

/// One bought thing on a receipt. Amounts are in kuruş.
typedef ReceiptItem = ({String name, int? vatRate, int amount});

/// What a receipt says. Amounts are in kuruş; what was not found is null.
class Receipt {
  const Receipt({
    this.shop = '',
    this.date,
    this.number = '',
    this.vat,
    this.total,
    this.items = const [],
    this.sure = false,
  });

  /// Reads what [toJson] made.
  factory Receipt.fromJson(Map<String, Object?> json) => Receipt(
    shop: json['shop']! as String,
    date: DateTime.tryParse(json['date'] as String? ?? ''),
    number: json['number']! as String,
    vat: json['vat'] as int?,
    total: json['total'] as int?,
    items: [
      for (final item
          in (json['items']! as List<Object?>).cast<List<Object?>>())
        (
          name: item[0]! as String,
          vatRate: item[1] as int?,
          amount: item[2]! as int,
        ),
    ],
    sure: true,
  );

  final String shop;
  final DateTime? date;
  final String number;
  final int? vat;
  final int? total;
  final List<ReceiptItem> items;

  /// Whether the total stands on the receipt twice, for example as the sum of
  /// the items or as the paid amount, or the user has looked at it.
  final bool sure;

  /// Whether the items add up to the total.
  bool get itemsFit =>
      items.isNotEmpty &&
      items.fold(0, (sum, item) => sum + item.amount) == total;

  Map<String, Object?> toJson() => {
    'shop': shop,
    'date': date?.toIso8601String(),
    'number': number,
    'vat': vat,
    'total': total,
    'items': [
      for (final item in items) [item.name, item.vatRate, item.amount],
    ],
  };
}

/// Finds the shop, the date, the amounts and the items in the read [lines] of
/// a Turkish receipt.
Receipt readReceipt(List<PageLine> lines) {
  final rows = [
    for (final row in rowsOf([
      for (final line in lines)
        OcrLine(line.text, line.left, line.top, line.right, line.bottom),
    ]))
      _Row(row.map((piece) => piece.text.trim()).join(' ')),
  ];

  /// The amount in a row, or alone in the row below it.
  int? amountAt(int index) =>
      rows[index].amount ??
      (index + 1 < rows.length && rows[index + 1].isAmountOnly
          ? rows[index + 1].amount
          : null);

  int? firstAmount(bool Function(_Row row) fits, {bool last = false}) {
    final places = [
      for (final (index, row) in rows.indexed)
        if (fits(row) && amountAt(index) != null) index,
    ];
    if (places.isEmpty) return null;
    return amountAt(last ? places.last : places.first);
  }

  final paid = [
    for (final (index, row) in rows.indexed)
      if (row.isPayment) ?amountAt(index),
  ];
  final total =
      firstAmount((row) => row.has(_grandTotal), last: true) ??
      firstAmount((row) => row.isTotal, last: true) ??
      paid.fold<int?>(null, (sum, amount) => (sum ?? 0) + amount);

  final wholeVat = firstAmount((row) => row.has(_wholeVat), last: true);
  final vatParts = [
    for (final row in rows)
      if (row.has(_partVat) && !row.has(_wholeVat)) ?row.amount,
  ];
  var vat =
      wholeVat ?? (vatParts.isEmpty ? null : vatParts.reduce((a, b) => a + b));
  // No more than a sixth of the total can be tax at the highest rate, 20 %.
  if (vat != null && total != null && vat > total / 6 + 1) vat = null;

  final dated = rows.indexWhere((row) => row.date != null);
  final numbered = rows.indexWhere((row) => row.number != null);
  final start = dated > numbered ? dated : numbered;
  var end = rows.indexWhere(
    (row) => row.isTotal || row.has(_wholeVat) || row.has(_grandTotal),
    start + 1,
  );
  if (end < 0) end = rows.length;
  final items = [for (final row in rows.take(end).skip(start + 1)) ?row.item];

  final head = rows.take(dated < 0 ? rows.length : dated);
  final shop = head
      .where((row) => row.couldBeShop)
      .map((row) => row.text)
      .firstOrNull;
  final sum = items.fold(0, (sum, item) => sum + item.amount);
  return Receipt(
    shop: shop ?? '',
    date: dated < 0 ? null : rows[dated].date,
    number: numbered < 0 ? '' : rows[numbered].number!,
    vat: vat,
    total: total,
    items: items,
    sure:
        total != null &&
        ((items.isNotEmpty && sum == total) ||
            paid.contains(total) &&
                rows.any(
                  (row) =>
                      (row.isTotal || row.has(_grandTotal)) &&
                      (row.amount ?? total) == total,
                )),
  );
}

final _grandTotal = RegExp(r'genel ?toplam|odenecek ?(tutar|toplam)');
final _wholeVat = RegExp(
  r'top\.? ?kdv|toplam ?kdv|kdv ?top|kdv ?tutar|hesaplanan ?kdv',
);
final _partVat = RegExp(r'^kdv\b');
final _total = RegExp(r'\btop(lam|\.|\b)|\btutar\b');
final _notTotal = RegExp(
  r'ara ?top|kdv|indirim|iskonto|puan|urun|adet|matrah|para ?ustu|bakiye',
);
final _payment = RegExp(
  r'\bnakit|kredi|banka|\bkart|visa|master|troy|bonus|yemek ?cek|havale',
);
final _notPaid = RegExp(r'para ?ustu|bakiye|kart ?no|puan');
final _discount = RegExp(r'indirim|iskonto');
final _notShop = RegExp(
  r'tesekkur|hos ?geldin|\bfis|fatura|tarih|saat|\bv\.? ?d\b|vergi|\bvkn|'
  r'\btckn|mersis|\bmah\b|mahalle|\bcad\b|cadde|\bsok\b|sokak|\btel\b|www|'
  r'http|\bno ?:|bilgi|musteri|kasiyer|kasa',
);
final _quantity = RegExp(r'^\d+([.,]\d+)? ?(ad|adet|kg|gr|lt|mt|pk|x|\*)\b');

final _amount = RegExp(
  r'(-?) ?(?<![\d.,])(\d{1,3}(?:[. ]\d{3})+|\d{1,7}) ?[.,] ?(\d{2})(?![\d.,/])'
  r' ?(-?)',
);
final _date = RegExp(
  r'(?<!\d)(\d{1,2}) ?[./-]{1,2} ?(\d{1,2}) ?[./-]{1,2} ?(\d{4}|\d{2})(?!\d)',
);
final _number = RegExp(
  r'(?:fis|belge|fatura|fiş) ?(?:no|sira ?no|n0)\b ?[:.\-]? ?([a-z]{0,3}\d+)',
);
final _rate = RegExp(r'% ?(\d{1,2})(?!\d)');

class _Row {
  _Row(String text) : text = text.replaceAll(RegExp(r'\s+'), ' ').trim() {
    // Zeros and ones are often read in place of the letters o and l.
    key = searchKey(this.text).replaceAllMapped(
      RegExp(r'(?<=[a-z])[01](?=[a-z])'),
      (match) => match[0] == '0' ? 'o' : 'l',
    );
  }

  final String text;
  late final String key;

  bool has(RegExp pattern) => pattern.hasMatch(key);

  bool get isTotal => has(_total) && !has(_notTotal) && !has(_payment);
  bool get isPayment => has(_payment) && !has(_notPaid);

  late final RegExpMatch? _last = _amount
      // A star or a currency sign stands in front of most amounts.
      .allMatches(text.replaceAll(_date, ' '))
      .lastOrNull;

  /// The last amount in the row.
  late final int? amount = _value(_last);

  static int? _value(RegExpMatch? match) {
    if (match == null) return null;
    final whole = int.parse(match[2]!.replaceAll(RegExp('[. ]'), ''));
    final value = whole * 100 + int.parse(match[3]!);
    return match[1] == '-' || match[4] == '-' ? -value : value;
  }

  bool get isAmountOnly => amount != null && !RegExp('[a-z]{3}').hasMatch(key);

  DateTime? get date {
    for (final match in _date.allMatches(text)) {
      final day = int.parse(match[1]!), month = int.parse(match[2]!);
      var year = int.parse(match[3]!);
      if (year < 100) year += 2000;
      if (year < 2000 || year > 2099 || month < 1 || month > 12) continue;
      final date = DateTime(year, month, day);
      if (day > 0 && date.month == month) return date;
    }
    return null;
  }

  String? get number => _number.firstMatch(key)?[1]?.toUpperCase();

  bool get couldBeShop =>
      RegExp(r'\p{L}{3}', unicode: true).hasMatch(text) &&
      amount == null &&
      !has(_notShop);

  ReceiptItem? get item {
    final amount = this.amount;
    if (amount == null || has(_notTotal) && !has(_discount)) return null;
    if (isPayment || has(_quantity)) return null;
    final at = text.lastIndexOf(_last![0]!.trim());
    var name = at < 0 ? text : text.substring(0, at);
    final rate = _rate.allMatches(name).lastOrNull;
    if (rate != null) name = name.substring(0, rate.start);
    name = name.replaceAll(RegExp(r'^[\s*#.:-]+|[\s*#.:₺%+-]+$'), '');
    if (!RegExp(r'\p{L}{2}', unicode: true).hasMatch(name)) return null;
    return (
      name: name,
      vatRate: rate == null ? null : int.parse(rate[1]!),
      amount: has(_discount) ? -amount.abs() : amount,
    );
  }
}

/// "1.234,56"
String formatMoney(int kurus) {
  final whole = (kurus.abs() ~/ 100).toString();
  final parts = [
    for (var i = whole.length; i > 0; i -= 3)
      whole.substring(i < 3 ? 0 : i - 3, i),
  ];
  final rest = (kurus.abs() % 100).toString().padLeft(2, '0');
  return '${kurus < 0 ? '-' : ''}${parts.reversed.join('.')},$rest';
}

/// Reads "1.234,56", "1234,5" or "1234.56". Null when it is no amount.
int? parseMoney(String text) {
  final plain = text.replaceAll(RegExp(r'\s|₺|TL', caseSensitive: false), '');
  final match = RegExp(r'^(\d{1,3}(?:\.\d{3})+|\d{1,8})(?:[.,](\d{1,2}))?$')
      .firstMatch(plain);
  if (match == null) return null;
  return int.parse(match[1]!.replaceAll('.', '')) * 100 +
      int.parse((match[2] ?? '').padRight(2, '0'));
}

/// "28.12.2026"
String formatDay(DateTime date) => formatDate(date).split(' ').first;

DateTime? parseDay(String text) => _Row(text).date;
