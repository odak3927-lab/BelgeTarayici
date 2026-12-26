import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:camera_platform_interface/camera_platform_interface.dart'
    show CameraException;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'card_camera.dart';
import 'card_finder.dart';
import 'card_fixer.dart';
import 'scanner.dart';

/// What the card screen ends with: the pictures of the card's sides, or the
/// wish to use the other scanner. Null when the user backs out.
typedef CardShots = ({List<String> paths, bool otherScanner});

/// Opens the card screen.
typedef CaptureCardFunction = Future<CardShots?> Function(BuildContext context);

Future<CardShots?> captureCardOnPhone(BuildContext context) =>
    Navigator.of(context).push(
      MaterialPageRoute<CardShots>(
        builder: (_) => const CardPage(openCamera: PhoneCardCamera.new),
      ),
    );

/// Takes both sides of a card through a clear frame in the middle of the
/// screen. The picture is taken as soon as the card lies still in the frame;
/// the button works at any time.
class CardPage extends StatefulWidget {
  const CardPage({super.key, required this.openCamera, this.cut = cutCardFile});

  final CardCamera Function() openCamera;
  final Future<String> Function(String photo, CardFrame frame) cut;

  @override
  State<CardPage> createState() => _CardPageState();
}

class _CardPageState extends State<CardPage> {
  /// Part of the preview's width that the frame takes.
  static const _part = .88;

  /// How long the card has to lie still, and how long when a lamp shines on
  /// it, which leaves time to read the hint and move the phone.
  static const _still = Duration(milliseconds: 350);
  static const _stillInGlare = Duration(milliseconds: 1800);

  /// After so long in the frame the picture is taken although one of the signs
  /// for a steady card is missing, and later although all of them are.
  static const _longInPlace = Duration(milliseconds: 1000);
  static const _tooLongInPlace = Duration(milliseconds: 2200);

  /// So many pictures in a row may miss the card before waiting starts anew. A
  /// hand is never quite still, and in dim light an edge is easily lost.
  static const _misses = 2;

  /// A camera that has not delivered a photo by then has lost it.
  static const _patience = Duration(seconds: 12);

  CardCamera? _camera;
  StreamSubscription<GreyImage>? _frames;
  Object? _error;
  bool _ready = false;
  bool _taking = false;
  bool _finished = false;

  /// All pictures are taken and only need to be cut out.
  bool _cutting = false;
  bool _failed = false;

  /// The cut out front, while the back is being taken.
  Future<String>? _front;

  // What the last frames showed.
  CardPlace _place = CardPlace.none;
  Corners? _last;
  final _clock = Stopwatch();

  /// Since when the card is in the frame, still or not.
  final _inPlace = Stopwatch();

  /// How sharp the last pictures were. Only a few, because the hand that turns
  /// the card is often sharper than the back of the card.
  final _sharp = <double>[];
  int _missed = 0;
  bool _glare = false;

  /// After the front, the same side must first leave the frame.
  bool _mustLeave = false;
  int _gone = 0;

  /// What the front looked like, to notice that the card has been turned.
  Float64List? _frontLook;
  Float64List? _seen;

  CardFrame get _frame => CardFrame(_part * _camera!.aspectRatio);

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    _open();
  }

  @override
  void dispose() {
    SystemChrome.setPreferredOrientations([]);
    _frames?.cancel();
    _camera?.close();
    if (!_finished) _discard(_front);
    super.dispose();
  }

  void _discard(Future<String>? side) =>
      side?.then((path) => deleteCopies([path])).ignore();

  Future<void> _open() async {
    setState(() => _error = null);
    final camera = widget.openCamera();
    try {
      await camera.open();
      if (!mounted) return await camera.close();
      _camera = camera;
      _frames = camera.frames().listen(_look, onError: (_) {});
      setState(() => _ready = true);
    } catch (error, stack) {
      debugPrint('Camera failed: $error\n$stack');
      camera.close().ignore();
      if (mounted) setState(() => _error = error);
    }
  }

  /// Starts the camera again after it got stuck.
  Future<void> _reopen() async {
    final stuck = _camera;
    setState(() => _ready = false);
    _frames?.cancel();
    _frames = null;
    _camera = null;
    await stuck?.close();
    if (mounted) await _open();
  }

  void _look(GreyImage image) {
    if (_taking || !mounted) return;
    final frame = _frame.on(image.width, image.height);
    final card = findCard(image, frame);
    final place = placeInFrame(card, frame);
    final sharp = sharpness(image, frame);
    _sharp.add(sharp);
    if (_sharp.length > 6) _sharp.removeAt(0);
    final isSharp = sharp > _sharp.reduce(math.max) * .7;
    final last = _last;
    _last = card;

    if (_mustLeave) {
      // A card that is turned quickly is in place again before the camera has
      // seen the empty table.
      final front = _frontLook;
      final turned =
          front != null &&
          place == CardPlace.inPlace &&
          isSharp &&
          !sameLook(front, look(image, frame));
      _gone = turned || place != CardPlace.inPlace ? _gone + 1 : 0;
      if (_gone >= 3) {
        setState(() {
          _startOver(mustLeave: false);
          _place = place;
          _last = card;
        });
      }
      return;
    }
    final before = _seen;
    final now = _seen = look(image, frame);
    final glares = glare(image, frame) > .04;
    final isInPlace = place == CardPlace.inPlace;
    // The edges found can jump to a printed line and back while the card itself
    // does not move, so either sign is enough.
    final steady =
        isInPlace &&
        ((last != null && _moved(last, card!) < frame.width * .02) ||
            (before != null && lookChange(before, now) < 4));
    if (isInPlace) _inPlace.start();
    final waited = _inPlace.elapsed;
    final still =
        isInPlace &&
        (steady && (isSharp || waited >= _longInPlace) ||
            waited >= _tooLongInPlace);
    if (still) {
      _missed = 0;
      _clock.start();
      if (_clock.elapsed >= (glares ? _stillInGlare : _still) ||
          waited >= _tooLongInPlace) {
        _take();
        return;
      }
    } else if (++_missed > _misses) {
      _clock
        ..stop()
        ..reset();
      if (!isInPlace) {
        _inPlace
          ..stop()
          ..reset();
      }
    } else if (_clock.isRunning && place != CardPlace.inPlace) {
      // Do not let the hint flicker.
      if (card == null) _last = last;
      return;
    }
    if (place != _place || glares != _glare) {
      setState(() {
        _place = place;
        _glare = glares;
      });
    }
  }

  double _moved(Corners a, Corners b) => [
    a.topLeft.distanceTo(b.topLeft),
    a.topRight.distanceTo(b.topRight),
    a.bottomLeft.distanceTo(b.bottomLeft),
    a.bottomRight.distanceTo(b.bottomRight),
  ].reduce(math.max);

  void _startOver({required bool mustLeave}) {
    _place = CardPlace.none;
    _last = null;
    _sharp.clear();
    _gone = 0;
    _missed = 0;
    _glare = false;
    _mustLeave = mustLeave;
    _inPlace
      ..stop()
      ..reset();
    _clock
      ..stop()
      ..reset();
  }

  Future<void> _take() async {
    if (_taking || !_ready) return;
    setState(() {
      _taking = true;
      _failed = false;
    });
    try {
      final photo = await _camera!.takePicture().timeout(_patience);
      HapticFeedback.mediumImpact();
      final side = widget.cut(photo, _frame);
      if (!mounted) return _discard(side);
      final front = _front;
      if (front == null) {
        // Runs on while the user turns the card; checked at the end.
        side.ignore();
        setState(() {
          _front = side;
          _frontLook = _seen;
          _startOver(mustLeave: true);
        });
      } else {
        setState(() => _cutting = true);
        await _finish([front, side]);
      }
    } catch (error, stack) {
      debugPrint('Card picture failed: $error\n$stack');
      if (!mounted) return;
      setState(() {
        _failed = true;
        _cutting = false;
        _startOver(mustLeave: _front != null);
      });
      if (error is TimeoutException) await _reopen();
    } finally {
      if (mounted && !_finished) setState(() => _taking = false);
    }
  }

  Future<void> _finish(List<Future<String>> sides) async {
    final paths = await Future.wait(sides);
    if (!mounted) {
      deleteCopies(paths);
      return;
    }
    _finished = true;
    Navigator.pop(context, (paths: paths, otherScanner: false));
  }

  Future<void> _frontOnly() async {
    setState(() => _taking = _cutting = true);
    try {
      await _finish([_front!]);
    } catch (error, stack) {
      debugPrint('Card picture failed: $error\n$stack');
      _repeatFront();
    }
  }

  void _repeatFront() {
    if (!mounted) return;
    _discard(_front);
    setState(() {
      _front = null;
      _taking = _cutting = false;
      _startOver(mustLeave: false);
    });
  }

  void _useOther() =>
      Navigator.pop(context, (paths: const <String>[], otherScanner: true));

  String get _hint {
    if (_cutting) return 'Çekildi, kartı kaldırabilirsin.\nHazırlanıyor…';
    if (_taking) return 'Çekiliyor, sabit tut…';
    if (_failed) return 'Fotoğraf çekilemedi. Yeniden dene.';
    if (_mustLeave) return 'Ön yüz tamam. Şimdi kartı çevir.';
    return switch (_place) {
      CardPlace.none =>
        'Kartı çerçevenin içine yerleştir.\n'
            'Kendisi çekmezse düğmeye dokun.',
      CardPlace.tooFar => 'Biraz yaklaş.',
      CardPlace.tooClose => 'Biraz uzaklaş.',
      CardPlace.askew => 'Kartı düz tut.',
      CardPlace.inPlace when _glare =>
        'Işık karta vuruyor.\nTelefonu biraz yana kaydır.',
      CardPlace.inPlace => 'Güzel, sabit tut…',
    };
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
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
          title: Text(_front == null ? 'Kimlik: ön yüz' : 'Kimlik: arka yüz'),
        ),
        body: SafeArea(
          child: _error != null
              ? _problem(_error!)
              : Column(
                  children: [
                    Expanded(
                      child: Center(
                        child: _ready
                            ? _view()
                            : const CircularProgressIndicator(),
                      ),
                    ),
                    _buttons(),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _view() {
    final inPlace = _taking || (_place == CardPlace.inPlace && !_mustLeave);
    return AspectRatio(
      aspectRatio: _camera!.aspectRatio,
      child: Stack(
        fit: StackFit.expand,
        children: [
          _camera!.preview(),
          CustomPaint(
            painter: _GlassPainter(
              part: _part,
              color: inPlace ? const Color(0xFF69F0AE) : Colors.white,
            ),
          ),
          Align(
            alignment: const Alignment(0, .72),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  _hint,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buttons() {
    final idle = _ready && !_taking;
    final hasFront = _front != null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
      child: Row(
        children: [
          Expanded(
            child: hasFront
                ? TextButton(
                    onPressed: idle ? _repeatFront : null,
                    child: const Text(
                      'Ön yüzü yeniden çek',
                      textAlign: TextAlign.center,
                    ),
                  )
                : const SizedBox(),
          ),
          Semantics(
            button: true,
            enabled: idle,
            label: 'Fotoğraf çek',
            child: GestureDetector(
              onTap: idle ? _take : null,
              child: Container(
                key: const ValueKey('shutter'),
                width: 72,
                height: 72,
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 4),
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: idle ? Colors.white : Colors.white38,
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: TextButton(
              onPressed: !idle
                  ? null
                  : hasFront
                  ? _frontOnly
                  : _useOther,
              child: Text(
                hasFront ? 'Yalnızca ön yüz' : 'Diğer tarayıcı',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _problem(Object error) {
    final denied =
        error is CameraException && error.code.startsWith('CameraAccessDenied');
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              denied
                  ? 'Kartı çekmek için kamera izni gerekiyor. İzni telefonun '
                        'ayarlarından da verebilirsin.'
                  : 'Kamera açılamadı.\nAyrıntı: ${scanErrorDetail(error)}',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 16),
            ),
            const SizedBox(height: 24),
            FilledButton(onPressed: _open, child: const Text('Yeniden dene')),
            const SizedBox(height: 8),
            TextButton(
              onPressed: _useOther,
              child: const Text('Diğer tarayıcıyla çek'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Darkens everything except a clear card shape in the middle.
class _GlassPainter extends CustomPainter {
  const _GlassPainter({required this.part, required this.color});

  final double part;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width * part;
    final glass = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: width,
      height: width / cardRatio,
    );
    // Cards have round corners of 3.18 mm.
    final shape = RRect.fromRectAndRadius(
      glass,
      Radius.circular(width * 3.18 / 85.6),
    );
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(Offset.zero & size)
        ..addRRect(shape),
      Paint()..color = const Color(0x99000000),
    );
    // A thin shine from the upper left, like on a pane of glass.
    canvas.drawRRect(
      shape,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0x26FFFFFF), Color(0x00FFFFFF)],
          stops: [0, .35],
        ).createShader(glass),
    );
    canvas.drawRRect(
      shape,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_GlassPainter old) =>
      old.color != color || old.part != part;
}
