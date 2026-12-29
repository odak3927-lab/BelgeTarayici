import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'card_fixer.dart';
import 'phone_images.dart';

/// A signature drawn with the finger, cut out to its own size.
class Signature {
  const Signature._(this.strokes, this.width, this.height);

  /// Null when next to nothing was drawn.
  static Signature? of(List<List<ui.Offset>> drawn) {
    final points = [for (final stroke in drawn) ...stroke];
    if (points.length < 5) return null;
    var box = ui.Rect.fromPoints(points.first, points.first);
    for (final point in points) {
      box = box.expandToInclude(ui.Rect.fromPoints(point, point));
    }
    box = box.inflate(_pen * 2);
    return Signature._(
      [
        for (final stroke in drawn)
          [for (final point in stroke) point - box.topLeft],
      ],
      box.width,
      box.height,
    );
  }

  factory Signature.fromJson(Map<String, Object?> json) => Signature._(
    [
      for (final stroke in json['strokes']! as List<Object?>)
        [
          for (final [x, y] in (stroke! as List<Object?>).cast<List<Object?>>())
            ui.Offset((x! as num).toDouble(), (y! as num).toDouble()),
        ],
    ],
    (json['width']! as num).toDouble(),
    (json['height']! as num).toDouble(),
  );

  final List<List<ui.Offset>> strokes;
  final double width;
  final double height;

  static const _pen = 3.0;
  static const ink = ui.Color(0xFF14276B);

  Map<String, Object?> toJson() => {
    'width': width,
    'height': height,
    'strokes': [
      for (final stroke in strokes)
        [
          for (final point in stroke) [point.dx, point.dy],
        ],
    ],
  };

  void paint(ui.Canvas canvas, ui.Size size) {
    canvas
      ..save()
      ..scale(size.width / width, size.height / height);
    paintStrokes(canvas, strokes);
    canvas.restore();
  }

  static void paintStrokes(ui.Canvas canvas, List<List<ui.Offset>> strokes) {
    final pen = ui.Paint()
      ..color = ink
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = _pen
      ..strokeCap = ui.StrokeCap.round
      ..strokeJoin = ui.StrokeJoin.round;
    final dot = ui.Paint()..color = ink;
    for (final stroke in strokes) {
      if (stroke.isEmpty) continue;
      if (stroke.length < 3) {
        canvas.drawCircle(stroke.first, _pen * .7, dot);
        continue;
      }
      // Curves through the middles between the points look like real ink.
      final path = ui.Path()..moveTo(stroke.first.dx, stroke.first.dy);
      for (var i = 1; i < stroke.length - 1; i++) {
        final middle = (stroke[i] + stroke[i + 1]) / 2;
        path.quadraticBezierTo(
          stroke[i].dx,
          stroke[i].dy,
          middle.dx,
          middle.dy,
        );
      }
      path.lineTo(stroke.last.dx, stroke.last.dy);
      canvas.drawPath(path, pen);
    }
  }
}

/// The page at [path] as a new JPEG with [signature] on it. [place] is measured
/// in parts of the page's width and height.
Future<Uint8List> signPage(
  String path,
  Signature signature,
  ui.Rect place,
) async {
  RawPicture page;
  try {
    page = await decodeOnPhone(path);
  } catch (error) {
    debugPrint('Slow way for reading the page: $error');
    page = await Isolate.run(() async {
      final image = img.bakeOrientation(
        img.decodeJpg(await File(path).readAsBytes())!,
      );
      return (
        width: image.width,
        height: image.height,
        rgba: image
            .convert(numChannels: 4, alpha: 255)
            .getBytes(order: img.ChannelOrder.rgba),
      );
    });
  }
  final width = math.max(1, (place.width * page.width).round());
  final height = math.max(1, (place.height * page.height).round());
  final recorder = ui.PictureRecorder();
  signature.paint(
    ui.Canvas(recorder),
    ui.Size(width.toDouble(), height.toDouble()),
  );
  final picture = recorder.endRecording();
  final drawn = await picture.toImage(width, height);
  picture.dispose();
  final ink = (await drawn.toByteData())!.buffer.asUint8List();
  drawn.dispose();
  final left = (place.left * page.width).round();
  final top = (place.top * page.height).round();
  final paper = page;
  final signed = await Isolate.run(() {
    // What Android sends cannot be changed itself.
    final page = (
      width: paper.width,
      height: paper.height,
      rgba: Uint8List.fromList(paper.rgba),
    );
    _blend(page, ink, left, top, width, height);
    return page;
  });
  try {
    return await encodeOnPhone(signed, 94);
  } catch (error) {
    debugPrint('Slow way for writing the page: $error');
    return Isolate.run(
      () => img.encodeJpg(
        img.Image.fromBytes(
          width: signed.width,
          height: signed.height,
          bytes: signed.rgba.buffer,
          bytesOffset: signed.rgba.offsetInBytes,
          numChannels: 4,
        ).convert(numChannels: 3),
        quality: 94,
      ),
    );
  }
}

/// Lays [ink], whose colours are already weakened by its alpha, on [page].
void _blend(
  RawPicture page,
  Uint8List ink,
  int left,
  int top,
  int width,
  int height,
) {
  for (var y = math.max(0, -top); y < height; y++) {
    if (top + y >= page.height) break;
    for (var x = math.max(0, -left); x < width; x++) {
      if (left + x >= page.width) break;
      final from = (y * width + x) * 4;
      final rest = 255 - ink[from + 3];
      if (rest == 255) continue;
      final to = ((top + y) * page.width + left + x) * 4;
      for (var c = 0; c < 3; c++) {
        page.rgba[to + c] = math.min(
          255,
          ink[from + c] + (page.rgba[to + c] * rest / 255).round(),
        );
      }
    }
  }
}
