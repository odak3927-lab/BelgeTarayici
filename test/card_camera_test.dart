import 'dart:io';

import 'package:belge_tarayici/card_camera.dart';
import 'package:belge_tarayici/card_finder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Phones store a photo as the sensor sees it, with a note on how to turn it.
  for (final (name, long) in [('usual', 1600), ('very large', 4800)]) {
    test('cuts the card out of a sideways photo of $name size', () async {
      final short = long * 3 ~/ 4;
      final unit = long / 1600;
      int at(num value) => (value * unit).round();
      // Upright, the card is 1000 by 631 with its red end on the left.
      final upright = img.Image(width: short, height: long)
        ..clear(img.ColorRgb8(60, 50, 40));
      img.fillRect(
        upright,
        x1: at(100),
        y1: at(484),
        x2: at(1100),
        y2: at(1115),
        color: img.ColorRgb8(215, 215, 215),
      );
      img.fillRect(
        upright,
        x1: at(140),
        y1: at(600),
        x2: at(300),
        y2: at(1000),
        color: img.ColorRgb8(200, 40, 40),
      );
      final stored = img.copyRotate(upright, angle: -90)
        ..exif.imageIfd.orientation = 6;
      final folder = await Directory.systemTemp.createTemp('kart');
      addTearDown(() => folder.delete(recursive: true));
      final photo = File('${folder.path}/foto.jpg');
      await photo.writeAsBytes(img.encodeJpg(stored, quality: 95));

      final cut = File(await cutCardFile(photo.path, const CardFrame(.66)));
      addTearDown(cut.delete);
      final card = img.decodeJpg(await cut.readAsBytes())!;
      expect(card.width / card.height, closeTo(1.586, .02));
      expect(card.width, inInclusiveRange(950, 1700));
      img.Pixel seen(double x, double y) =>
          card.getPixel((x * card.width).round(), (y * card.height).round());
      expect(seen(.12, .5).g, lessThan(90));
      expect(seen(.6, .5).g, greaterThan(190));
      expect(seen(.02, .05).g, greaterThan(190));
      expect(seen(.98, .95).g, greaterThan(190));
      expect(await photo.exists(), isFalse);
    });
  }
}
