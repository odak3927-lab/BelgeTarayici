import 'dart:async';
import 'dart:io';

import 'package:belge_tarayici/album_page.dart';
import 'package:belge_tarayici/card_camera.dart';
import 'package:belge_tarayici/card_finder.dart';
import 'package:belge_tarayici/corners_page.dart';
import 'package:belge_tarayici/document_store.dart';
import 'package:belge_tarayici/gallery.dart';
import 'package:belge_tarayici/photo_album.dart';
import 'package:belge_tarayici/photo_page.dart';
import 'package:belge_tarayici/print_fixer.dart';
import 'package:belge_tarayici/share.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

class FakeCamera implements CardCamera {
  final seen = StreamController<GreyImage>.broadcast(sync: true);
  int photos = 0;

  @override
  double get aspectRatio => 3 / 4;
  @override
  Future<void> open() async {}
  @override
  Widget preview() => const ColoredBox(color: Colors.brown);
  @override
  Stream<GreyImage> frames() => seen.stream;
  @override
  Future<String> takePicture() async => '/foto${++photos}.jpg';
  @override
  Future<void> close() async {}
}

/// Keeps one album in memory, because widget tests cannot wait for real files.
class FakeStore extends DocumentStore {
  FakeStore() : super(Directory('/yok'));

  var album = const PhotoAlbum();
  final originals = <String>[];

  ScannedDocument get document => ScannedDocument(
    directory: Directory('/yok/1'),
    name: 'Düğün',
    createdAt: DateTime(2026),
    pagePaths: [for (final photo in album.photos) '/yok/${photo.finishedName}'],
    album: album,
  );

  @override
  Future<ScannedDocument> addPhoto(
    ScannedDocument document,
    String original, {
    List<double>? corners,
    bool sure = true,
  }) async {
    originals.add(original);
    final photo = AlbumPhoto(id: album.last + 1, corners: corners, sure: sure);
    album = album.copyWith(last: photo.id, photos: [...album.photos, photo]);
    return this.document;
  }

  @override
  Future<ScannedDocument> removePhoto(
    ScannedDocument document,
    AlbumPhoto photo,
  ) async {
    album = album.copyWith(
      photos: [...album.photos]..removeWhere((other) => other.id == photo.id),
    );
    return this.document;
  }

  @override
  Future<ScannedDocument> changePhoto(
    ScannedDocument document,
    AlbumPhoto photo, {
    int? turns,
    bool? plain,
    List<double>? corners,
  }) async {
    album = album.withPhoto(
      photo.changed(turns: turns, plain: plain, corners: corners),
    );
    return this.document;
  }

  @override
  Future<ScannedDocument> noteInGallery(
    ScannedDocument document,
    AlbumPhoto photo,
    String place,
  ) async {
    album = album.withPhoto(photo.savedAt(place));
    return this.document;
  }
}

class FakeGallery implements Gallery {
  final saved = <String>[];
  Object? problem;

  @override
  Future<String> save(
    String path, {
    required String album,
    required String name,
    String? instead,
  }) async {
    if (problem case final problem?) throw problem;
    saved.add('$name${instead == null ? '' : ' yerine $instead'}');
    return instead ?? 'yer ${saved.length}';
  }
}

void main() {
  group('store', () {
    late Directory temp;
    late DocumentStore store;
    final wishes = <PrintWish>[];

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('album');
      wishes.clear();
      store = DocumentStore(
        Directory(p.join(temp.path, 'taramalar')),
        finish: (original, wish, out) async {
          wishes.add(wish);
          await File(out)
              .writeAsString('${await File(original).readAsString()}!');
        },
      );
    });
    tearDown(() => temp.delete(recursive: true));

    Future<String> shot(String text) async {
      final file = File(p.join(temp.path, '$text.jpg'));
      await file.writeAsString(text);
      return file.path;
    }

    List<String> filesOf(ScannedDocument album) =>
        [for (final file in album.directory.listSync()) p.basename(file.path)]
          ..sort();

    test('adds, changes and removes photos one by one', () async {
      var album = await store.createAlbum(
        name: 'Düğün',
        album: const PhotoAlbum(year: 1985),
      );
      final one = await shot('bir'), two = await shot('iki');
      // The second does not wait for the first.
      final adding = [store.addPhoto(album, one), store.addPhoto(album, two)];
      album = (await Future.wait(adding)).last;
      expect(filesOf(album), [
        'bilgi.json',
        'foto_0001.jpg',
        'foto_0002.jpg',
        'hazir_0001_1.jpg',
        'hazir_0002_1.jpg',
      ]);
      expect(wishes.first, (
        size: PrintSize.small,
        turns: 0,
        plain: false,
        year: 1985,
        corners: null,
      ));

      album = await store.noteInGallery(album, album.album!.photos[0], 'yer');
      expect(album.album!.photos[0].isInGallery, isTrue);
      album = await store.changePhoto(album, album.album!.photos[0], turns: 5);
      final turned = album.album!.photos[0];
      expect(
        (turned.turns, turned.isInGallery, turned.gallery),
        (1, false, 'yer'),
      );
      expect(p.basename(album.pagePaths.first), 'hazir_0001_2.jpg');

      album = await store.removePhoto(album, turned);
      expect(filesOf(album), [
        'bilgi.json',
        'foto_0002.jpg',
        'hazir_0002_1.jpg',
      ]);
      // A number is never used again.
      album = await store.addPhoto(album, await shot('uc'));
      expect(album.album!.last, 3);

      // Corners that nobody can be sure of, until they are set by hand.
      album = await store.addPhoto(
        album,
        await shot('dort'),
        corners: wholePicture,
        sure: false,
      );
      expect(album.album!.photos.last.sure, isFalse);
      const right = [.1, .1, .9, .1, .1, .9, .9, .9];
      album = await store.changePhoto(
        album,
        album.album!.photos.last,
        corners: right,
      );
      expect(album.album!.photos.last.sure, isTrue);
      expect(wishes.last.corners, right);

      album = await store.resizeAlbum(album, PrintSize.large);
      expect(album.album!.size, PrintSize.large);
      expect(wishes.last.size, PrintSize.large);

      // Changes of the name and the folder leave the photos alone.
      await store.rename(album, 'Köy');
      await store.moveTo((await store.list()).single, 'Aile');
      final listed = (await store.list()).single;
      expect((listed.name, listed.folder), ('Köy', 'Aile'));
      expect(listed.album!.toJson(), album.album!.toJson());
      expect(await File(listed.pagePaths.last).readAsString(), 'dort!');
    });

    test('a photo that fails leaves the others alone', () async {
      var album = await store.createAlbum(name: 'A', album: const PhotoAlbum());
      await expectLater(
        store.addPhoto(album, '/yok.jpg'),
        throwsA(isA<FileSystemException>()),
      );
      album = await store.addPhoto(album, await shot('bir'));
      expect(album.album!.photos, hasLength(1));
    });
  });

  group('camera', () {
    late FakeCamera camera;
    late FakeStore store;
    ScannedDocument? result;
    var sure = true;

    GreyImage photo(int stripe) {
      final bytes = Uint8List(480 * 640)..fillRange(0, 480 * 640, 60);
      for (var y = 160; y < 480; y++) {
        bytes.fillRange(y * 480 + 40, y * 480 + 440, 210);
        if (y > 180 && y < 460) {
          bytes.fillRange(y * 480 + stripe, y * 480 + stripe + 120, 40);
        }
      }
      return GreyImage(bytes, 480, 640);
    }

    final table = GreyImage(
      Uint8List(480 * 640)..fillRange(0, 480 * 640, 60),
      480,
      640,
    );

    setUp(() {
      camera = FakeCamera();
      store = FakeStore();
      result = null;
      sure = true;
    });

    Future<void> open(WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await Navigator.of(context).push(
                MaterialPageRoute<ScannedDocument>(
                  builder: (_) => PhotoPage(
                    openAlbum: () async => store.document,
                    store: store,
                    openCamera: () => camera,
                    find: (photo) async => (
                      path: '$photo.kesik',
                      corners: wholePicture,
                      sure: sure,
                    ),
                  ),
                ),
              ),
              child: const Text('aç'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('aç'));
      await tester.pumpAndSettle();
    }

    Future<void> show(
      WidgetTester tester,
      GreyImage image, [
      int milliseconds = 900,
    ]) async {
      final clock = Stopwatch()..start();
      while (clock.elapsedMilliseconds < milliseconds) {
        camera.seen.add(image);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)),
        );
        await tester.pump();
      }
    }

    testWidgets('takes one after the other, each only once', (tester) async {
      await open(tester);
      await show(tester, table, 300);
      expect(camera.photos, 0);
      await show(tester, photo(60), 1500);
      expect(camera.photos, 1);
      expect(find.textContaining('Sıradaki fotoğrafı koy'), findsOneWidget);

      // Lost from sight and found again, it is still the same photo.
      await show(tester, table, 300);
      await show(tester, photo(60));
      expect(camera.photos, 1);

      // The next one, laid on top without showing the table.
      await show(tester, photo(280), 1500);
      expect(camera.photos, 2);
      expect(find.text('2 fotoğraf çekildi'), findsOneWidget);

      await tester.tap(find.byTooltip('Son fotoğrafı sil'));
      await tester.pump();
      await tester.pump();
      expect(store.album.photos, hasLength(1));

      await tester.tap(find.text('Bitti'));
      await tester.pumpAndSettle();
      expect(result!.album!.photos, hasLength(1));
      expect(store.originals.first, '/foto1.jpg.kesik');
    });

    testWidgets('does not take a photo by itself with doubtful edges', (
      tester,
    ) async {
      await open(tester);
      // One edge goes on and on, like a joint in the table.
      final image = photo(60);
      for (var x = 0; x < 480; x++) {
        for (var y = 480; y < 640; y++) {
          image.bytes[y * 480 + x] = 200;
        }
      }
      await show(tester, image, 2500);
      expect(camera.photos, 0);
    });

    testWidgets('asks for the corners when they are doubtful', (tester) async {
      sure = false;
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('shutter')));
      await show(tester, table, 300);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Kenarları düzelt'), findsOneWidget);
      await tester.tap(find.text('Vazgeç'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(
        find.textContaining('albümden de düzeltebilirsin'),
        findsOneWidget,
      );
      await tester.tap(find.text('Bitti'));
      await tester.pumpAndSettle();
      expect(result!.album!.photos.single.sure, isFalse);
    });

    testWidgets('the button works without edges, and leaving empty is fine', (
      tester,
    ) async {
      await open(tester);
      await tester.tap(find.text('Bitti'));
      await tester.pumpAndSettle();
      expect(result, isNull);

      await open(tester);
      await tester.tap(find.byKey(const ValueKey('shutter')));
      await show(tester, table, 200);
      await tester.tap(find.text('Bitti'));
      await tester.pumpAndSettle();
      expect(result!.album!.photos, hasLength(1));
    });
  });

  group('corners', () {
    testWidgets('are dragged to where they belong', (tester) async {
      final folder = Directory.systemTemp.createTempSync('kose');
      addTearDown(() => folder.deleteSync(recursive: true));
      final file = File('${folder.path}/a.jpg')
        ..writeAsBytesSync(img.encodeJpg(img.Image(width: 300, height: 400)));
      List<double>? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await Navigator.of(context).push(
                MaterialPageRoute<List<double>>(
                  builder: (_) => CornersPage(
                    path: file.path,
                    corners: const [.2, .2, .8, .2, .2, .8, .8, .8],
                  ),
                ),
              ),
              child: const Text('aç'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('aç'));
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      final area = tester.getRect(find.byKey(const ValueKey('corners')));
      final width = area.width - 40, height = area.height - 40;
      Offset at(double x, double y) =>
          area.topLeft + Offset(20 + x * width, 20 + y * height);
      // The finger need not be exactly on it.
      final finger = await tester.startGesture(
        at(.8, .8) + const Offset(10, -10),
      );
      await finger.moveBy(Offset(.1 * width, .05 * height));
      await tester.pump();
      await finger.up();
      // A corner cannot be dragged past the others.
      await tester.dragFrom(at(.2, .2), Offset(width, height));
      await tester.pump();
      await tester.tap(find.text('Tamam'));
      await tester.pumpAndSettle();
      expect(result![6], closeTo(.9, .01));
      expect(result![7], closeTo(.85, .01));
      expect(result!.sublist(2, 6), [.8, .2, .2, .8]);
      expect(result![0], lessThan(.8));
    });
  });

  group('album page', () {
    late FakeStore store;
    late FakeGallery gallery;

    Future<void> open(WidgetTester tester) async {
      store = FakeStore();
      gallery = FakeGallery();
      for (final name in ['a', 'b']) {
        await store.addPhoto(store.document, name);
      }
      await tester.pumpWidget(
        MaterialApp(
          home: AlbumPage(
            document: store.document,
            store: store,
            sharing: const Sharing(),
            gallery: gallery,
            takePhotos: (_, store, _, {album}) => store.addPhoto(album!, 'c'),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('saves to the gallery only what is not there yet', (
      tester,
    ) async {
      await open(tester);
      await tester.tap(find.text('Galeriye kaydet (2)'));
      await tester.pumpAndSettle();
      expect(gallery.saved, ['Düğün 001', 'Düğün 002']);
      expect(find.text('Galeride'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Fotoğraf 2'));
      await tester.pumpAndSettle();
      // The photo has the screen, the buttons only its lower end.
      expect(tester.getSize(find.byType(PageView)).height, greaterThan(400));
      await tester.tap(find.byTooltip('Sağa döndür'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Renkleri canlandır'));
      await tester.pumpAndSettle();
      expect(store.album.photos[1].turns, 1);
      expect(store.album.photos[1].plain, isTrue);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.tap(find.text('Devam et'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Galeriye kaydet (2)'));
      await tester.pumpAndSettle();
      expect(gallery.saved.skip(2), ['Düğün 002 yerine yer 2', 'Düğün 003']);
    });

    testWidgets('says when the gallery is not allowed', (tester) async {
      await open(tester);
      gallery.problem = PlatformException(code: 'denied');
      await tester.tap(find.text('Galeriye kaydet (2)'));
      await tester.pumpAndSettle();
      expect(find.textContaining('izin gerekiyor'), findsOneWidget);
      expect(find.text('Galeriye kaydet (2)'), findsOneWidget);
    });

    testWidgets('deletes a photo after asking', (tester) async {
      await open(tester);
      await tester.tap(find.bySemanticsLabel('Fotoğraf 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Sil'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Sil'));
      await tester.pumpAndSettle();
      expect(find.text('1 / 1'), findsOneWidget);
      expect(store.album.photos.single.id, 2);
    });
  });
}
