import 'dart:io';

import 'package:belge_tarayici/document_order.dart';
import 'package:belge_tarayici/document_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('compares names as people do', () {
    final sorted = [
      '2 fiş',
      '10 fiş',
      'araba',
      'Can',
      'Çay',
      'Ders 2',
      'ders 10',
      'Irmak',
      'İzin',
      'Kâğıt',
      'kalem',
      'Oda',
      'Ödev',
      'Sınav',
      'Şeker',
      'Tarama 28.12.2026 23.05',
      'Tarama 01.01.2027 08.00',
      'Uçak',
      'Ütü',
      'Zil',
    ];
    final mixed = [...sorted]..shuffle();
    mixed.sort((a, b) => nameKey(a).compareTo(nameKey(b)));
    expect(mixed, sorted);
  });

  test('keeps the look of the list on the phone', () async {
    final folder = Directory.systemTemp.createTempSync('gorunum_test');
    addTearDown(() => folder.deleteSync(recursive: true));
    // Before the first scan, the folder is not there yet.
    final store = DocumentStore(Directory('${folder.path}/taramalar'));
    expect(await store.listLook(), defaultLook);
    const look = (order: DocumentOrder.nameReversed, grid: true);
    await store.saveListLook(look);
    expect(await store.listLook(), look);
    expect(await store.list(), isEmpty);
    await File('${folder.path}/taramalar/gorunum.json').writeAsString('{');
    expect(await store.listLook(), defaultLook);
  });
}
