import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// Lets someone drag the four corners of a photo to where they belong in the
/// picture at [path]. Ends with the corners, or null when nothing was changed.
class CornersPage extends StatefulWidget {
  const CornersPage({super.key, required this.path, required this.corners});

  final String path;

  /// Upper left, upper right, lower left and lower right corner, each x and y
  /// in parts of the width and height.
  final List<double> corners;

  @override
  State<CornersPage> createState() => _CornersPageState();
}

class _CornersPageState extends State<CornersPage> {
  /// In the order around the photo, so that lines between them make its edges.
  late final _corners = [
    for (final i in const [0, 1, 3, 2])
      Offset(widget.corners[2 * i], widget.corners[2 * i + 1]),
  ];
  ui.Image? _picture;
  bool _failed = false;

  /// The corner under the finger, and where it would be without any limit.
  int? _held;
  Offset _wanted = Offset.zero;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _picture?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final buffer = await ui.ImmutableBuffer.fromUint8List(
        await File(widget.path).readAsBytes(),
      );
      final codec = await ui.instantiateImageCodecWithSize(
        buffer,
        getTargetSize: (width, height) {
          final part = math.min(1.0, 2400 / math.max(width, height));
          return ui.TargetImageSize(
            width: (width * part).round(),
            height: (height * part).round(),
          );
        },
      );
      final picture = (await codec.getNextFrame()).image;
      codec.dispose();
      if (!mounted) return picture.dispose();
      setState(() => _picture = picture);
    } catch (error, stack) {
      debugPrint('Picture not opened: $error\n$stack');
      if (mounted) setState(() => _failed = true);
    }
  }

  void _grab(Offset finger, Size size) {
    var nearest = 0;
    double off(int i) =>
        (_corners[i].scale(size.width, size.height) - finger).distance;
    for (var i = 1; i < 4; i++) {
      if (off(i) < off(nearest)) nearest = i;
    }
    if (off(nearest) > 90) return;
    setState(() {
      _held = nearest;
      _wanted = _corners[nearest];
    });
  }

  void _drag(Offset by, Size size) {
    final held = _held;
    if (held == null) return;
    _wanted += Offset(by.dx / size.width, by.dy / size.height);
    final moved = Offset(
      _wanted.dx.clamp(0.0, 1.0),
      _wanted.dy.clamp(0.0, 1.0),
    );
    final all = [..._corners]..[held] = moved;
    if (!_isPhoto(all)) return;
    setState(() => _corners[held] = moved);
  }

  /// Whether the edges go once around, without a dent or a crossing.
  bool _isPhoto(List<Offset> all) {
    for (var i = 0; i < 4; i++) {
      final a = all[i], b = all[(i + 1) % 4], c = all[(i + 2) % 4];
      final one = b - a, two = c - b;
      if (one.dx * two.dy - one.dy * two.dx < .002) return false;
    }
    return true;
  }

  void _done() {
    final [a, b, c, d] = _corners;
    Navigator.pop<List<double>>(context, [
      for (final corner in [a, b, d, c]) ...[corner.dx, corner.dy],
    ]);
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF00796B),
        brightness: Brightness.dark,
      ),
    ),
    child: Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: const Text('Kenarları düzelt'),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: _failed
                  ? const Center(
                      child: Text(
                        'Fotoğraf açılamadı.',
                        style: TextStyle(color: Colors.white),
                      ),
                    )
                  : _picture == null
                  ? const Center(child: CircularProgressIndicator())
                  : LayoutBuilder(builder: _area),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 8, 24, 0),
              child: Text(
                'Yuvarlakları fotoğrafın köşelerine sürükle.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white, fontSize: 16),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                spacing: 12,
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Vazgeç'),
                    ),
                  ),
                  Expanded(
                    child: FilledButton(
                      onPressed: _picture == null ? null : _done,
                      child: const Text('Tamam'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _area(BuildContext context, BoxConstraints room) {
    const margin = _CornersPainter.margin;
    final picture = _picture!;
    final scale = math.min(
      (room.maxWidth - 2 * margin) / picture.width,
      (room.maxHeight - 2 * margin) / picture.height,
    );
    final size = Size(picture.width * scale, picture.height * scale);
    return Center(
      child: GestureDetector(
        key: const ValueKey('corners'),
        behavior: HitTestBehavior.opaque,
        // At once, or the first part of the way would be lost.
        onPanDown: (details) =>
            _grab(details.localPosition - const Offset(margin, margin), size),
        onPanUpdate: (details) => _drag(details.delta, size),
        onPanEnd: (_) => setState(() => _held = null),
        onPanCancel: () => setState(() => _held = null),
        child: CustomPaint(
          size: Size(size.width + 2 * margin, size.height + 2 * margin),
          painter: _CornersPainter(picture, [..._corners], _held),
        ),
      ),
    );
  }
}

class _CornersPainter extends CustomPainter {
  const _CornersPainter(this.picture, this.corners, this.held);

  /// Room around the picture for fingers.
  static const margin = 20.0;

  final ui.Image picture;
  final List<Offset> corners;
  final int? held;

  @override
  void paint(Canvas canvas, Size size) {
    final area =
        const Offset(margin, margin) &
        Size(size.width - 2 * margin, size.height - 2 * margin);
    final whole =
        Offset.zero & Size(picture.width.toDouble(), picture.height.toDouble());
    final smooth = Paint()..filterQuality = FilterQuality.medium;
    canvas.drawImageRect(picture, whole, area, smooth);

    final places = [
      for (final corner in corners)
        area.topLeft + corner.scale(area.width, area.height),
    ];
    final outline = Path()..addPolygon(places, true);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = const Color(0xFF69F0AE);
    canvas
      ..drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(area)
          ..addPath(outline, Offset.zero),
        Paint()..color = const Color(0x88000000),
      )
      ..drawPath(outline, line);
    final held = this.held;
    for (final (i, place) in places.indexed) {
      // The one under the finger stays open, to show what is there.
      canvas.drawCircle(
        place,
        13,
        Paint()..color = Color(i == held ? 0x22FFFFFF : 0x99FFFFFF),
      );
      canvas.drawCircle(place, 13, line);
    }

    if (held == null) return;
    // A closer look at the held corner, on the side away from the finger.
    const radius = 62.0, closer = 3.0;
    final place = places[held];
    final glass = Offset(
      place.dx > size.width / 2 ? radius + 8 : size.width - radius - 8,
      place.dy > size.height / 2 ? radius + 8 : size.height - radius - 8,
    );
    final round = Path()
      ..addOval(Rect.fromCircle(center: glass, radius: radius));
    canvas
      ..save()
      ..clipPath(round)
      ..drawPaint(Paint()..color = Colors.black)
      ..translate(glass.dx, glass.dy)
      ..scale(closer)
      ..translate(-place.dx, -place.dy)
      ..drawImageRect(picture, whole, area, smooth)
      ..drawPath(outline, line..strokeWidth = .7)
      ..restore()
      ..drawPath(
        round,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = Colors.white,
      );
  }

  @override
  bool shouldRepaint(_CornersPainter old) => true;
}
