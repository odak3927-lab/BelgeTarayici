import 'dart:async';
import 'dart:typed_data';

import 'package:belge_tarayici/card_camera.dart';
import 'package:belge_tarayici/card_finder.dart';
import 'package:belge_tarayici/card_page.dart';
import 'package:camera_platform_interface/camera_platform_interface.dart'
    show CameraException;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class FakeCamera implements CardCamera {
  final seen = StreamController<GreyImage>.broadcast(sync: true);
  Object? problem;
  int photos = 0;
  bool closed = false;
  bool loses = false;

  @override
  double get aspectRatio => 3 / 4;
  @override
  Future<void> open() async {
    if (problem case final problem?) throw problem;
  }

  @override
  Widget preview() => const ColoredBox(color: Colors.brown);
  @override
  Stream<GreyImage> frames() => seen.stream;
  @override
  Future<String> takePicture() async {
    photos++;
    return loses ? Completer<String>().future : '/foto$photos.jpg';
  }

  @override
  Future<void> close() async => closed = true;
}

void main() {
  late FakeCamera camera;
  CardShots? shots;
  var closed = false;

  setUp(() {
    camera = FakeCamera();
    shots = null;
    closed = false;
  });

  final table = GreyImage(
    Uint8List(480 * 640)..fillRange(0, 480 * 640, 70),
    480,
    640,
  );
  final card = () {
    final bytes = Uint8List.fromList(table.bytes);
    for (var y = 194; y < 446; y++) {
      bytes.fillRange(y * 480 + 40, y * 480 + 440, 200);
    }
    return GreyImage(bytes, 480, 640);
  }();

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              shots = await Navigator.of(context).push(
                MaterialPageRoute<CardShots>(
                  builder: (_) => CardPage(
                    openCamera: () => camera,
                    cut: (photo, _) async => '$photo.kart',
                  ),
                ),
              );
              closed = true;
            },
            child: const Text('aç'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('aç'));
    await tester.pumpAndSettle();
  }

  /// Shows the camera the same picture for a real [time].
  Future<void> show(
    WidgetTester tester,
    GreyImage image, [
    Duration time = const Duration(milliseconds: 900),
  ]) async {
    final clock = Stopwatch()..start();
    while (clock.elapsed < time) {
      camera.seen.add(image);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  testWidgets('takes both sides by itself, each only once', (tester) async {
    await open(tester);
    expect(find.textContaining('Kartı çerçevenin içine'), findsOneWidget);
    await show(tester, table);
    expect(camera.photos, 0);
    await show(tester, card);
    expect(camera.photos, 1);
    expect(find.text('Kimlik: arka yüz'), findsOneWidget);

    // The front is still lying there and must not be taken as the back.
    await show(tester, card);
    expect(camera.photos, 1);
    expect(find.textContaining('Şimdi kartı çevir'), findsOneWidget);

    await show(tester, table, const Duration(milliseconds: 300));
    await show(tester, card);
    expect(shots?.paths, ['/foto1.jpg.kart', '/foto2.jpg.kart']);
    expect(camera.closed, isTrue);
  });

  testWidgets('the button works at any time', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('shutter')));
    await tester.pumpAndSettle();
    expect(find.text('Kimlik: arka yüz'), findsOneWidget);
    await tester.tap(find.text('Ön yüzü yeniden çek'));
    await tester.pumpAndSettle();
    expect(find.text('Kimlik: ön yüz'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('shutter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('shutter')));
    await tester.pumpAndSettle();
    expect(shots?.paths, ['/foto2.jpg.kart', '/foto3.jpg.kart']);
  });

  testWidgets('starts the camera again when a photo gets lost', (tester) async {
    camera.loses = true;
    await open(tester);
    final stuck = camera;
    await tester.tap(find.byKey(const ValueKey('shutter')));
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('Çekiliyor'), findsOneWidget);
    camera = FakeCamera();
    await tester.pump(const Duration(seconds: 12));
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('Fotoğraf çekilemedi'), findsOneWidget);
    expect(stuck.closed, isTrue);
    await tester.tap(find.byKey(const ValueKey('shutter')));
    await tester.pumpAndSettle();
    expect(find.text('Kimlik: arka yüz'), findsOneWidget);
  });

  testWidgets('a card can have only a front', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('shutter')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yalnızca ön yüz'));
    await tester.pumpAndSettle();
    expect(shots?.paths, ['/foto1.jpg.kart']);
  });

  testWidgets('offers the other scanner without a camera', (tester) async {
    camera.problem = CameraException('CameraAccessDenied', 'no');
    await open(tester);
    expect(find.textContaining('kamera izni'), findsOneWidget);
    camera.problem = null;
    await tester.tap(find.text('Yeniden dene'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Diğer tarayıcı'));
    await tester.pumpAndSettle();
    expect(shots?.otherScanner, isTrue);
  });

  testWidgets('backing out gives nothing', (tester) async {
    await open(tester);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(closed, isTrue);
    expect(shots, isNull);
    expect(camera.closed, isTrue);
  });

  testWidgets('a picture without the card does not start the wait anew', (
    tester,
  ) async {
    await open(tester);
    final clock = Stopwatch()..start();
    for (var i = 0; camera.photos == 0 && i < 100; i++) {
      camera.seen.add(i % 4 == 3 ? table : card);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump();
    }
    expect(camera.photos, 1);
    expect(clock.elapsedMilliseconds, lessThan(1500));
    await tester.pumpAndSettle();
  });

  testWidgets('says when a lamp shines on the card', (tester) async {
    final bytes = Uint8List.fromList(card.bytes);
    for (var y = 260; y < 380; y++) {
      bytes.fillRange(y * 480 + 150, y * 480 + 300, 255);
    }
    await open(tester);
    await show(tester, GreyImage(bytes, 480, 640));
    expect(find.textContaining('Işık karta vuruyor'), findsOneWidget);
    expect(camera.photos, 0);
  });

  testWidgets('takes the back of a card that is turned quickly', (
    tester,
  ) async {
    GreyImage side(int from, int to) {
      final bytes = Uint8List.fromList(card.bytes);
      for (var y = 220; y < 420; y++) {
        bytes.fillRange(y * 480 + from, y * 480 + to, 90);
      }
      return GreyImage(bytes, 480, 640);
    }

    await open(tester);
    await show(tester, side(80, 180));
    await show(tester, side(80, 180));
    expect(camera.photos, 1);
    await show(tester, side(300, 400));
    expect(camera.photos, 2);
    expect(shots?.paths, hasLength(2));
  });

  /// How long the camera must look at [pictures], one after the other, until
  /// another photo is taken.
  Future<int> wait(WidgetTester tester, List<GreyImage> pictures) async {
    final before = camera.photos;
    final clock = Stopwatch()..start();
    for (var i = 0; camera.photos == before && i < 150; i++) {
      camera.seen.add(pictures[i % pictures.length]);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump();
    }
    return clock.elapsedMilliseconds;
  }

  GreyImage striped(int step, int dark) {
    final bytes = Uint8List.fromList(card.bytes);
    for (var y = 230; y < 410; y++) {
      for (var x = 80; x < 400; x++) {
        if (x ~/ step % 3 == 0) bytes[y * 480 + x] = dark;
      }
    }
    return GreyImage(bytes, 480, 640);
  }

  testWidgets('a plain back is taken as soon as a busy front', (tester) async {
    await open(tester);
    await wait(tester, [striped(4, 20)]);
    // The hand that turns the card, much sharper than the back.
    await show(tester, table, const Duration(milliseconds: 300));
    final hand = GreyImage(
      Uint8List.fromList([
        for (var i = 0; i < 480 * 640; i++) i % 6 < 3 ? 20 : 230,
      ]),
      480,
      640,
    );
    await show(tester, hand, const Duration(milliseconds: 200));
    expect(await wait(tester, [striped(60, 170)]), lessThan(1100));
    expect(camera.photos, 2);
    await tester.pumpAndSettle();
  });

  testWidgets('a restless hand does not keep the camera waiting', (
    tester,
  ) async {
    GreyImage moved(int by) {
      final bytes = Uint8List.fromList(table.bytes);
      for (var y = 194 + by; y < 446 + by; y++) {
        bytes.fillRange(y * 480 + 40 + by, y * 480 + 440 + by, 200);
        if (y < 240 || y > 400) continue;
        for (var x = 100 + by; x < 380; x += 40) {
          bytes.fillRange(y * 480 + x, y * 480 + x + 20, 40);
        }
      }
      return GreyImage(bytes, 480, 640);
    }

    await open(tester);
    expect(await wait(tester, [moved(-8), moved(8)]), lessThan(3500));
    expect(camera.photos, 1);
    await tester.pumpAndSettle();
  });

  testWidgets('says at once that the back is taken', (tester) async {
    final cuts = Completer<String>();
    await tester.pumpWidget(
      MaterialApp(
        home: CardPage(
          openCamera: () => camera,
          cut: (photo, _) => cuts.future,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('shutter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('shutter')));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('kartı kaldırabilirsin'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    cuts.complete('/yok.jpg');
    await tester.pump();
  });
}
