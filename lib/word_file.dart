import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// A Word file with the text of the [pages], each beginning on a new page.
/// Every line of the text becomes a paragraph.
Uint8List wordFile(List<String> pages) {
  final body = StringBuffer();
  var newPage = false;
  for (final page in pages) {
    for (final line in page.split('\n')) {
      if (line.trim().isEmpty) continue;
      body
        ..write('<w:p>')
        ..write(newPage ? '<w:pPr><w:pageBreakBefore/></w:pPr>' : '')
        ..write('<w:r><w:t xml:space="preserve">${_escape(line)}</w:t></w:r>')
        ..write('</w:p>');
      newPage = false;
    }
    if (body.isNotEmpty) newPage = true;
  }
  final archive = Archive();
  void add(String name, String text) =>
      archive.addFile(ArchiveFile.bytes(name, utf8.encode('$_head$text')));
  add('[Content_Types].xml', _types);
  add('_rels/.rels', _links('officeDocument', 'word/document.xml'));
  add(
    'word/document.xml',
    '<w:document $_space><w:body>$body$_paper</w:body></w:document>',
  );
  add('word/_rels/document.xml.rels', _links('styles', 'styles.xml'));
  add('word/styles.xml', _styles);
  return ZipEncoder().encodeBytes(archive);
}

String _escape(String text) => const HtmlEscape(HtmlEscapeMode.element)
    .convert(text.replaceAll(RegExp(r'[\x00-\x08\x0B-\x1F\uFFFE\uFFFF]'), ' '));

const _head = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n';
const _space =
    'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"';
const _package = 'http://schemas.openxmlformats.org/package/2006';
const _office =
    'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
const _part = 'application/vnd.openxmlformats-officedocument.wordprocessingml';

const _types =
    '<Types xmlns="$_package/content-types">'
    '<Default Extension="rels" '
    'ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
    '<Override PartName="/word/document.xml" '
    'ContentType="$_part.document.main+xml"/>'
    '<Override PartName="/word/styles.xml" ContentType="$_part.styles+xml"/>'
    '</Types>';

String _links(String type, String target) =>
    '<Relationships xmlns="$_package/relationships">'
    '<Relationship Id="rId1" Type="$_office/$type" Target="$target"/>'
    '</Relationships>';

// A4 with margins of 2.5 cm.
const _paper =
    '<w:sectPr><w:pgSz w:w="11906" w:h="16838"/>'
    '<w:pgMar w:top="1417" w:right="1417" w:bottom="1417" w:left="1417" '
    'w:header="708" w:footer="708" w:gutter="0"/></w:sectPr>';

const _styles =
    '<w:styles $_space><w:docDefaults><w:rPrDefault><w:rPr>'
    '<w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:cs="Calibri"/>'
    '<w:sz w:val="24"/><w:szCs w:val="24"/><w:lang w:val="tr-TR"/>'
    '</w:rPr></w:rPrDefault><w:pPrDefault><w:pPr>'
    '<w:spacing w:after="120" w:line="276" w:lineRule="auto"/>'
    '</w:pPr></w:pPrDefault></w:docDefaults>'
    '<w:style w:type="paragraph" w:default="1" w:styleId="Normal">'
    '<w:name w:val="Normal"/></w:style></w:styles>';
