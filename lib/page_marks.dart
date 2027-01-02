import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/painting.dart' show TextPainter, TextSpan, TextStyle;
import 'package:image/image.dart' as img;

import 'phone_images.dart';

/// A line drawn with the finger. Its [points] are measured in parts of the
/// page's width and height.
class MarkStroke {
  const MarkStroke(this.points, this.colour, {this.marker = false});

  factory MarkStroke.fromJson(Map<String, Object?> json) {
    final numbers = (json['points']! as List<Object?>).cast<num>();
    return MarkStroke(
      [
        for (var i = 0; i + 1 < numbers.length; i += 2)
          Offset(numbers[i].toDouble(), numbers[i + 1].toDouble()),
      ],
      Color(json['colour']! as int),
      marker: json['marker'] == true,
    );
  }

  final List<Offset> points;
  final Color colour;

  /// Whether the print shows through, as with a text marker.
  final bool marker;

  /// In parts of the page's width.
  double get width => marker ? .024 : .0035;

  /// The line on a page of this [size], with its corners rounded.
  List<Offset> on(Size size) {
    final at = [
      for (final point in points)
        Offset(point.dx * size.width, point.dy * size.height),
    ];
    if (at.length < 3) return at;
    final line = [at.first];
    var from = at.first;
    for (var i = 1; i < at.length - 1; i++) {
      final to = (at[i] + at[i + 1]) / 2;
      for (final t in const [.25, .5, .75, 1.0]) {
        line.add(
          from * ((1 - t) * (1 - t)) + at[i] * (2 * t * (1 - t)) + to * (t * t),
        );
      }
      from = to;
    }
    return line..add(at.last);
  }

  Map<String, Object?> toJson() => {
    'points': [
      for (final point in points) ...[_short(point.dx), _short(point.dy)],
    ],
    'colour': colour.toARGB32(),
    if (marker) 'marker': true,
  };
}

/// A few words on a small piece of yellow paper. [place] is its top left corner
/// in parts of the page's width and height.
class PageNote {
  const PageNote(this.text, this.place);

  factory PageNote.fromJson(Map<String, Object?> json) => PageNote(
    json['text']! as String,
    Offset((json['x']! as num).toDouble(), (json['y']! as num).toDouble()),
  );

  final String text;
  final Offset place;

  Map<String, Object?> toJson() => {
    'text': text,
    'x': _short(place.dx),
    'y': _short(place.dy),
  };

  static const _paper = Color(0xFFFFF3A6);
  static const _edge = Color(0xFFD9B92E);
  static const _ink = Color(0xFF2B2B2B);
  static const _margin = 12.0;

  /// The text as it stands on a page that is 1000 wide.
  TextPainter _layOut() => TextPainter(
    text: TextSpan(
      text: text,
      style: const TextStyle(color: _ink, fontSize: 24, height: 1.2),
    ),
    textDirection: TextDirection.ltr,
  )..layout(maxWidth: 300);

  /// Where the note lies on a page of this [size], always inside of it.
  Rect on(Size size) {
    final words = _layOut();
    final scale = size.width / 1000;
    final width = (words.width + _margin * 2) * scale;
    final height = (words.height + _margin * 2) * scale;
    words.dispose();
    return Rect.fromLTWH(
      math.max(0, math.min(place.dx * size.width, size.width - width)),
      math.max(0, math.min(place.dy * size.height, size.height - height)),
      width,
      height,
    );
  }

  void paint(Canvas canvas, Rect box) {
    final words = _layOut();
    final scale = box.width / (words.width + _margin * 2);
    final paper = Offset.zero & (box.size / scale);
    canvas
      ..save()
      ..translate(box.left, box.top)
      ..scale(scale)
      ..drawRect(paper, Paint()..color = _paper)
      ..drawRect(
        paper.deflate(1),
        Paint()
          ..color = _edge
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    words.paint(canvas, const Offset(_margin, _margin));
    canvas.restore();
    words.dispose();
  }
}

double _short(double value) => (value * 1e5).round() / 1e5;

/// Everything the user has put on one page. The page itself is never changed.
class PageMarks {
  const PageMarks({this.strokes = const [], this.notes = const []});

  factory PageMarks.fromJson(Map<String, Object?> json) => PageMarks(
    strokes: [
      for (final stroke in json['strokes']! as List<Object?>)
        MarkStroke.fromJson(stroke! as Map<String, Object?>),
    ],
    notes: [
      for (final note in json['notes']! as List<Object?>)
        PageNote.fromJson(note! as Map<String, Object?>),
    ],
  );

  final List<MarkStroke> strokes;
  final List<PageNote> notes;

  static const none = PageMarks();

  bool get isEmpty => strokes.isEmpty && notes.isEmpty;

  PageMarks copyWith({List<MarkStroke>? strokes, List<PageNote>? notes}) =>
      PageMarks(strokes: strokes ?? this.strokes, notes: notes ?? this.notes);

  Map<String, Object?> toJson() => {
    'strokes': [for (final stroke in strokes) stroke.toJson()],
    'notes': [for (final note in notes) note.toJson()],
  };

  /// Draws on a page that is there already: markers let its print through.
  void paint(Canvas canvas, Size size) {
    for (final stroke in strokes.where((stroke) => stroke.marker)) {
      _paintStroke(canvas, size, stroke);
    }
    for (final stroke in strokes.where((stroke) => !stroke.marker)) {
      _paintStroke(canvas, size, stroke);
    }
    for (final note in notes) {
      note.paint(canvas, note.on(size));
    }
  }

  void _paintStroke(Canvas canvas, Size size, MarkStroke stroke) {
    final line = stroke.on(size);
    if (line.isEmpty) return;
    final pen = Paint()
      ..color = stroke.colour
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke.width * size.width
      ..strokeCap = stroke.marker ? StrokeCap.butt : StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..blendMode = stroke.marker ? BlendMode.multiply : BlendMode.srcOver;
    if (line.length == 1) line.add(line.single + const Offset(.01, 0));
    final path = Path()..moveTo(line.first.dx, line.first.dy);
    for (final point in line.skip(1)) {
      path.lineTo(point.dx, point.dy);
    }
    canvas.drawPath(path, pen);
  }

  /// What is left after the eraser went over [place] on a page of this [size].
  PageMarks without(Offset place, Size size, double reach) {
    bool hit(MarkStroke stroke) {
      final line = stroke.on(size);
      final near = reach + stroke.width * size.width / 2;
      if (line.length == 1) return (line.single - place).distance < near;
      for (var i = 1; i < line.length; i++) {
        if (_distance(place, line[i - 1], line[i]) < near) return true;
      }
      return false;
    }

    final left = [
      for (final stroke in strokes)
        if (!hit(stroke)) stroke,
    ];
    final kept = [
      for (final note in notes)
        if (!note.on(size).contains(place)) note,
    ];
    return left.length == strokes.length && kept.length == notes.length
        ? this
        : PageMarks(strokes: left, notes: kept);
  }
}

double _distance(Offset point, Offset a, Offset b) {
  final along = b - a;
  final length = along.distanceSquared;
  if (length == 0) return (point - a).distance;
  final d = point - a;
  final t = ((d.dx * along.dx + d.dy * along.dy) / length).clamp(0.0, 1.0);
  return (point - (a + along * t)).distance;
}

/// Marks in a form that a PDF can take, for a page of a certain size. Lines are
/// measured from the top left corner.
class MarkDrawing {
  const MarkDrawing(this.size, this.strokes, this.notes);

  final Size size;
  final List<({List<Offset> line, int colour, double width, bool marker})>
  strokes;

  /// Notes as pictures in red, green and blue.
  final List<({Rect box, int width, int height, Uint8List rgb})> notes;
}

/// Makes [marks] ready for a page whose width is to its height as in [shape].
Future<MarkDrawing> drawMarks(PageMarks marks, Size shape) async {
  final size = Size(1000, 1000 * shape.height / shape.width);
  final notes = <({Rect box, int width, int height, Uint8List rgb})>[];
  for (final note in marks.notes) {
    final box = note.on(size);
    // Sharp enough for print.
    const scale = 2.5;
    final width = math.max(1, (box.width * scale).round());
    final height = math.max(1, (box.height * scale).round());
    final recorder = PictureRecorder();
    note.paint(
      Canvas(recorder),
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    );
    final picture = recorder.endRecording();
    final image = await picture.toImage(width, height);
    picture.dispose();
    final rgba = (await image.toByteData())!.buffer.asUint8List();
    image.dispose();
    final rgb = Uint8List(width * height * 3);
    for (var i = 0, j = 0; i < rgb.length; i += 3, j += 4) {
      rgb[i] = rgba[j];
      rgb[i + 1] = rgba[j + 1];
      rgb[i + 2] = rgba[j + 2];
    }
    notes.add((box: box, width: width, height: height, rgb: rgb));
  }
  return MarkDrawing(size, [
    for (final marker in [true, false])
      for (final stroke in marks.strokes)
        if (stroke.marker == marker)
          (
            line: stroke.on(size),
            colour: stroke.colour.toARGB32(),
            width: stroke.width * size.width,
            marker: marker,
          ),
  ], notes);
}

/// The page at [path] as a new JPEG with [marks] on it.
Future<Uint8List> markPicture(String path, PageMarks marks) async {
  final buffer = await ImmutableBuffer.fromFilePath(path);
  final codec = await instantiateImageCodecWithSize(
    buffer,
    // The largest side that every current phone can draw.
    getTargetSize: (width, height) {
      final scale = math.min(1.0, 4096 / math.max(width, height));
      return TargetImageSize(
        width: (width * scale).round(),
        height: (height * scale).round(),
      );
    },
  );
  final page = (await codec.getNextFrame()).image;
  codec.dispose();
  final recorder = PictureRecorder();
  final canvas = Canvas(recorder)..drawImage(page, Offset.zero, Paint());
  final width = page.width, height = page.height;
  marks.paint(canvas, Size(width.toDouble(), height.toDouble()));
  final picture = recorder.endRecording();
  final drawn = await picture.toImage(width, height);
  picture.dispose();
  page.dispose();
  final rgba = (await drawn.toByteData())!.buffer.asUint8List();
  drawn.dispose();
  try {
    return await encodeOnPhone((width: width, height: height, rgba: rgba), 94);
  } catch (_) {
    return Isolate.run(
      () => img.encodeJpg(
        img.Image.fromBytes(
          width: width,
          height: height,
          bytes: rgba.buffer,
          numChannels: 4,
        ).convert(numChannels: 3),
        quality: 94,
      ),
    );
  }
}
