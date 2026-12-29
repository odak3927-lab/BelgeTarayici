import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'receipt.dart';

/// An Excel file with one row for every receipt, their sum, and a second sheet
/// with all items.
Uint8List receiptTable(List<Receipt> receipts) {
  final sheet = _Sheet([12, 34, 12, 12, 14, 44])
    ..row([
      for (final title in [
        'Tarih', 'İşyeri', 'Fiş no', 'KDV', 'Toplam', 'Not', //
      ])
        _text(title, _bold),
    ]);
  for (final receipt in receipts) {
    sheet.row([
      _day(receipt.date),
      _text(receipt.shop),
      _text(receipt.number),
      _money(receipt.vat),
      _money(receipt.total),
      _text(
        receipt.total == null
            ? 'Toplam bulunamadı'
            : receipt.items.isEmpty || receipt.itemsFit
            ? ''
            : 'Okunan ürünlerin toplamı fişin toplamını tutmuyor',
      ),
    ]);
  }
  int sum(int? Function(Receipt receipt) of) =>
      receipts.fold(0, (sum, receipt) => sum + (of(receipt) ?? 0));
  final last = receipts.length + 1;
  sheet.row([
    _text('Toplam', _bold),
    _none,
    _none,
    _sum('D2:D$last', sum((receipt) => receipt.vat)),
    _sum('E2:E$last', sum((receipt) => receipt.total)),
  ]);

  final items = _Sheet([12, 34, 40, 10, 14])
    ..row([
      for (final title in ['Tarih', 'İşyeri', 'Ürün', 'KDV %', 'Tutar'])
        _text(title, _bold),
    ]);
  for (final receipt in receipts) {
    for (final item in receipt.items) {
      items.row([
        _day(receipt.date),
        _text(receipt.shop),
        _text(item.name),
        item.vatRate == null ? _none : _number('${item.vatRate}'),
        _money(item.amount),
      ]);
    }
  }

  final archive = Archive();
  void add(String name, String text) =>
      archive.addFile(ArchiveFile.bytes(name, utf8.encode('$_head$text')));
  add(
    '[Content_Types].xml',
    '<Types xmlns="$_package/content-types">'
        '<Default Extension="rels" ContentType='
        '"application/vnd.openxmlformats-package.relationships+xml"/>'
        '${_type('workbook', 'sheet.main')}${_type('styles', 'styles')}'
        '${_type('worksheets/sheet1', 'worksheet')}'
        '${_type('worksheets/sheet2', 'worksheet')}</Types>',
  );
  add('_rels/.rels', _links([('officeDocument', 'xl/workbook.xml')]));
  add(
    'xl/workbook.xml',
    '<workbook xmlns="$_main" xmlns:r="$_office"><sheets>'
        '<sheet name="Fişler" sheetId="1" r:id="rId1"/>'
        '<sheet name="Ürünler" sheetId="2" r:id="rId2"/>'
        '</sheets></workbook>',
  );
  add(
    'xl/_rels/workbook.xml.rels',
    _links([
      ('worksheet', 'worksheets/sheet1.xml'),
      ('worksheet', 'worksheets/sheet2.xml'),
      ('styles', 'styles.xml'),
    ]),
  );
  add('xl/styles.xml', _styles);
  add('xl/worksheets/sheet1.xml', sheet.finish());
  add('xl/worksheets/sheet2.xml', items.finish());
  return ZipEncoder().encodeBytes(archive);
}

const _bold = 1, _dayStyle = 2, _moneyStyle = 3, _boldMoney = 4;

/// What stands in a cell, without its address.
typedef _Cell = ({String attributes, String content});

const _Cell _none = (attributes: '', content: '');

_Cell _text(String text, [int style = 0]) => text.isEmpty
    ? _none
    : (
        attributes: 't="inlineStr" s="$style"',
        content:
            '<is><t xml:space="preserve">'
            '${const HtmlEscape(HtmlEscapeMode.element).convert(text.replaceAll(RegExp(r'[\x00-\x1F\uFFFE\uFFFF]'), ' '))}'
            '</t></is>',
      );

_Cell _number(String number, [int style = 0]) =>
    (attributes: 's="$style"', content: '<v>$number</v>');

String _plain(int kurus) {
  final rest = (kurus.abs() % 100).toString().padLeft(2, '0');
  return '${kurus < 0 ? '-' : ''}${kurus.abs() ~/ 100}.$rest';
}

_Cell _money(int? kurus) =>
    kurus == null ? _none : _number(_plain(kurus), _moneyStyle);

_Cell _sum(String cells, int kurus) => (
  attributes: 's="$_boldMoney"',
  content: '<f>SUM($cells)</f><v>${_plain(kurus)}</v>',
);

/// Excel counts the days since the end of 1899.
_Cell _day(DateTime? date) => date == null
    ? _none
    : _number(
        '${DateTime.utc(date.year, date.month, date.day).difference(DateTime.utc(1899, 12, 30)).inDays}',
        _dayStyle,
      );

class _Sheet {
  _Sheet(this._widths);

  final List<int> _widths;
  final _rows = StringBuffer();
  var _count = 0;

  void row(List<_Cell> cells) {
    _count++;
    _rows.write('<row r="$_count">');
    for (final (index, cell) in cells.indexed) {
      if (cell == _none) continue;
      final name = String.fromCharCode(65 + index);
      _rows.write('<c r="$name$_count" ${cell.attributes}>${cell.content}</c>');
    }
    _rows.write('</row>');
  }

  String finish() {
    final widths = [
      for (final (index, width) in _widths.indexed)
        '<col min="${index + 1}" max="${index + 1}" width="$width" '
            'customWidth="1"/>',
    ].join();
    // The titles stay on the screen while the rows move.
    return '<worksheet xmlns="$_main"><sheetViews><sheetView '
        'workbookViewId="0"><pane ySplit="1" topLeftCell="A2" '
        'activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>'
        '<cols>$widths</cols><sheetData>$_rows</sheetData></worksheet>';
  }
}

const _head = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n';
const _main = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
const _package = 'http://schemas.openxmlformats.org/package/2006';
const _office =
    'http://schemas.openxmlformats.org/officeDocument/2006/relationships';

String _type(String part, String type) =>
    '<Override PartName="/xl/$part.xml" ContentType="application/'
    'vnd.openxmlformats-officedocument.spreadsheetml.$type+xml"/>';

String _links(List<(String, String)> targets) =>
    '<Relationships xmlns="$_package/relationships">'
    '${[for (final (index, (type, target)) in targets.indexed) '<Relationship Id="rId${index + 1}" Type="$_office/$type" Target="$target"/>'].join()}'
    '</Relationships>';

const _font = '<sz val="11"/><name val="Calibri"/>';
const _styles =
    '<styleSheet xmlns="$_main">'
    '<numFmts count="1"><numFmt numFmtId="164" formatCode="dd\\.mm\\.yyyy"/>'
    '</numFmts>'
    '<fonts count="2"><font>$_font</font><font><b/>$_font</font></fonts>'
    '<fills count="2"><fill><patternFill patternType="none"/></fill>'
    '<fill><patternFill patternType="gray125"/></fill></fills>'
    '<borders count="1"><border><left/><right/><top/><bottom/><diagonal/>'
    '</border></borders>'
    '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" '
    'borderId="0"/></cellStyleXfs>'
    '<cellXfs count="5">'
    '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'
    '<xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" '
    'applyFont="1"/>'
    '<xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" '
    'applyNumberFormat="1"/>'
    '<xf numFmtId="4" fontId="0" fillId="0" borderId="0" xfId="0" '
    'applyNumberFormat="1"/>'
    '<xf numFmtId="4" fontId="1" fillId="0" borderId="0" xfId="0" '
    'applyNumberFormat="1" applyFont="1"/>'
    '</cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" '
    'builtinId="0"/></cellStyles></styleSheet>';
