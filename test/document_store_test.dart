import 'dart:io';
import 'dart:typed_data';

import 'package:belge_tarayici/document_store.dart';
import 'package:belge_tarayici/page_lines.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;
  late DocumentStore store;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('belge_test');
    store = DocumentStore(Directory(p.join(temp.path, 'taramalar')));
  });
  tearDown(() => temp.delete(recursive: true));

  Future<String> source(String name) async {
    final file = File(p.join(temp.path, name));
    await file.writeAsString(name);
    return file.path;
  }

  Future<ScannedDocument> add(DateTime now) async => store.add(
    pdfPath: await source('a.pdf'),
    pagePaths: [await source('ilk'), await source('ikinci')],
    now: now,
  );

  test('is empty before the first scan', () async {
    expect(await store.list(), isEmpty);
  });

  test('keeps the PDF and the page order', () async {
    await add(DateTime(2026, 12, 26, 8, 5));
    final document = (await store.list()).single;
    expect(document.name, 'Tarama 26.12.2026 08.05');
    expect(await File(document.pdfPath).readAsString(), 'a.pdf');
    expect(
      [for (final path in document.pagePaths) await File(path).readAsString()],
      ['ilk', 'ikinci'],
    );
  });

  test('lists the newest scan first', () async {
    await add(DateTime(2026, 1, 1));
    await add(DateTime(2026, 1, 3));
    await add(DateTime(2026, 1, 2));
    expect([for (final d in await store.list()) d.createdAt.day], [3, 2, 1]);
  });

  test('restores deleted documents and leaves the others alone', () async {
    final first = await add(DateTime(2026, 1, 1));
    final second = await add(DateTime(2026, 1, 2));
    await store.saveText(first, ['eski yazı', '', 'son']);
    final folder = await store.prepareRestore();
    for (final document in [first, second]) {
      final copy = p.join(folder.path, p.basename(document.directory.path));
      await Directory(copy).create();
      await for (final file in document.directory.list()) {
        await File(file.path).copy(p.join(copy, p.basename(file.path)));
      }
    }
    // No document at all.
    await Directory(p.join(folder.path, '7')).create();
    expect(await store.list(), hasLength(2));
    await store.delete(first);
    await store.rename(second, 'Yeni ad');

    expect(await store.finishRestore(folder), (added: 1, kept: 1));
    expect(await folder.exists(), isFalse);
    final documents = await store.list();
    expect(
      [for (final d in documents) d.name],
      ['Yeni ad', 'Tarama 01.01.2026 00.00'],
    );
    expect(await store.savedText(documents.last), ['eski yazı', '', 'son']);
  });

  test('moves documents between folders', () async {
    final plain = await add(DateTime(2026));
    expect(plain.folder, isNull);
    await store.moveTo(plain, 'Kira');
    await store.rename((await store.list()).single, 'Ocak');
    final moved = (await store.list()).single;
    expect((moved.name, moved.folder), ('Ocak', 'Kira'));
    expect((await store.showOriginal(moved, true)).folder, 'Kira');
    await store.moveTo(moved, null);
    expect((await store.list()).single.folder, isNull);
  });

  test('searches the text that an older version has read', () async {
    final document = await add(DateTime(2026));
    expect(await store.searchText(document), isNull);
    String file(String name) => p.join(document.directory.path, name);
    await File(file('belge.metin9.txt')).writeAsString('dokuz');
    await File(file('belge.metin11.txt')).writeAsString('on bir');
    expect(await store.savedText(document), isNull);
    expect(await store.searchText(document), ['on bir']);
    await store.saveText(
      document,
      ['yeni', 'iki'],
      [
        [
          const PageLine('yeni', 1, 2, 30, 14, [(left: 1, right: 30)]),
        ],
        [],
      ],
    );
    final lines = (await store.savedLines(document))!;
    expect(lines.map((page) => page.length), [1, 0]);
    expect(lines.first.single.toJson(), ['yeni', 1, 2, 30, 14, 1, 30]);
    expect(await store.searchText(document), ['yeni', 'iki']);
  });

  test('remembers the last backup', () async {
    await add(DateTime(2026));
    expect(await store.lastBackup(), isNull);
    await store.noteBackup(DateTime(2026, 5, 4, 3));
    expect(await store.lastBackup(), DateTime(2026, 5, 4, 3));
    expect(await store.list(), hasLength(1));
  });

  test('renames and deletes', () async {
    final document = await add(DateTime(2026));
    await store.rename(document, '  Kira sözleşmesi ');
    final renamed = (await store.list()).single;
    expect(renamed.name, 'Kira sözleşmesi');
    expect(renamed.createdAt, DateTime(2026));
    await store.delete(renamed);
    expect(await store.list(), isEmpty);
  });

  test('a failed save leaves nothing behind', () async {
    await expectLater(
      store.add(pdfPath: await source('a.pdf'), pagePaths: ['/yok.jpg']),
      throwsA(isA<FileSystemException>()),
    );
    expect(await store.root.list().toList(), isEmpty);
  });

  test('still shows a scan whose details are damaged', () async {
    final document = await add(DateTime(2026, 5, 4));
    await File(p.join(document.directory.path, 'bilgi.json'))
        .writeAsString('{');
    expect((await store.list()).single.createdAt, DateTime(2026, 5, 4));
  });

  test('keeps the original next to the corrected version', () async {
    store = DocumentStore(
      store.root,
      fix: (paths) async => (
        pages: [
          for (final _ in paths) Uint8List.fromList([1]),
        ],
        pdf: Uint8List.fromList([2]),
      ),
    );
    final fixed = await store.addFixed(await add(DateTime(2026)));
    expect(fixed.hasFixed, isTrue);
    expect(await File(fixed.pdfPath).readAsBytes(), [2]);
    expect(fixed.pagePaths, hasLength(2));
    expect(await File(fixed.pagePaths.first).readAsBytes(), [1]);

    await store.showOriginal(fixed, true);
    await store.rename((await store.list()).single, 'Yeni ad');
    final original = (await store.list()).single;
    expect(original.showsOriginal, isTrue);
    expect(await File(original.pdfPath).readAsString(), 'a.pdf');
    expect(await File(original.pagePaths.first).readAsString(), 'ilk');
  });

  test('keeps the text of each version apart', () async {
    store = DocumentStore(
      store.root,
      fix: (_) async => (pages: [Uint8List(1)], pdf: Uint8List(1)),
    );
    final fixed = await store.addFixed(await add(DateTime(2026)));
    expect(await store.savedText(fixed), isNull);
    await store.saveText(fixed, ['düz']);
    expect(await store.savedText(fixed), ['düz']);
    final original = await store.showOriginal(fixed, true);
    expect(await store.savedText(original), isNull);
  });

  test('a page that needs no correction stays as scanned', () async {
    store = DocumentStore(store.root, fix: (_) async => null);
    final document = await store.addFixed(await add(DateTime(2026)));
    expect(document.hasFixed, isFalse);
  });

  test('search ignores Turkish letter case', () {
    expect(searchKey('İSTANBUL FIŞ'), searchKey('istanbul fış'));
  });

  test('share name is a valid file name', () {
    expect(shareName('Fatura 1/2: Ocak', '.pdf'), 'Fatura 1-2- Ocak.pdf');
    expect(shareName(' ', '.jpg'), 'Belge.jpg');
  });
}
