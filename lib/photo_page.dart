import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:camera_platform_interface/camera_platform_interface.dart'
    show CameraException;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'card_camera.dart';
import 'card_finder.dart';
import 'document_store.dart';
import 'print_finder.dart';
import 'print_fixer.dart';
import 'scanner.dart';

/// Keeps the screen lit while photos are taken without touching it.
Future<void> keepScreenOn(bool on) async {
  try {
    await const MethodChannel('belge_tarayici/screen')
        .invokeMethod('keepOn', on);
  } catch (_) {
    // The screen only turns dark sooner.
  }
}

/// Takes one printed photo after the other. Each is taken by itself as soon as
/// it lies still, and saved while the next one is put in its place.
///
/// Ends with the album as it is then, or null when it has no photo.
class PhotoPage extends StatefulWidget {
  const PhotoPage({
    super.key,
    required this.openAlbum,
    required this.store,
    this.album,
    this.openCamera = PhoneCardCamera.new,
    this.cut = cutPrintFile,
  });

  /// Makes the album when the first photo is there.
  final Future<ScannedDocument> Function() openAlbum;
  final DocumentStore store;

  /// The album to go on with.
  final ScannedDocument? album;
  final CardCamera Function() openCamera;
  final CutPrintFunction cut;

  @override
  State<PhotoPage> createState() => _PhotoPageState();
}

enum _Sight { nothing, small, cutOff, same, good }

class _PhotoPageState extends State<PhotoPage> {
  static const _still = Duration(milliseconds: 450);
  static const _stillInGlare = Duration(milliseconds: 1800);

  /// From then on a photo is also taken when it seems less sharp than before.
  static const _longEnough = Duration(milliseconds: 1300);
  static const _patience = Duration(seconds: 12);

  /// So many photos may wait to be worked on; each takes a lot of memory.
  static const _mostWaiting = 2;

  CardCamera? _camera;
  StreamSubscription<GreyImage>? _frames;
  Object? _error;
  bool _ready = false;
  bool _taking = false;
  bool _leaving = false;

  late ScannedDocument? _album = widget.album;
  Future<void> _work = Future.value();
  int _waiting = 0;
  int _taken = 0;

  /// Photos of this series that can still be taken back.
  int _undoable = 0;
  String? _note;

  // What the last frames showed.
  _Sight _sight = _Sight.nothing;
  Corners? _corners;
  Size _frameSize = const Size(3, 4);
  final _steady = Stopwatch();
  final _sharp = <double>[];
  int _missed = 0;
  bool _glare = false;

  /// What was photographed last. It must not be taken a second time.
  Float64List? _lastLook;
  Float64List? _look;
  int _gone = 0;
  int _other = 0;

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    keepScreenOn(true);
    _open();
  }

  @override
  void dispose() {
    SystemChrome.setPreferredOrientations([]);
    keepScreenOn(false);
    _frames?.cancel();
    _camera?.close();
    super.dispose();
  }

  Future<void> _open() async {
    setState(() => _error = null);
    final camera = widget.openCamera();
    try {
      await camera.open();
      if (!mounted) return await camera.close();
      _camera = camera;
      _frames = camera.frames().listen(_see, onError: (_) {});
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

  void _see(GreyImage frame) {
    if (_taking || _leaving || !mounted) return;
    final small = SmallPicture.fromFrame(frame);
    final corners = findPrint(small);
    final before = _corners;
    if (corners == null) {
      _gone++;
      // Do not let the outline flicker.
      if (++_missed <= 2) return;
      _reset();
      _show(_Sight.nothing, null, false, small);
      return;
    }
    _missed = 0;
    final all = [
      corners.topLeft,
      corners.topRight,
      corners.bottomRight,
      corners.bottomLeft,
    ];
    final now = _look = printLook(small, corners);
    final last = _lastLook;
    final isOther = last == null || likeness(last, now) < .93;
    // Without having left, the photo is only another one if that is certain.
    _other = isOther ? _other + 1 : 0;
    final isNew = isOther && (_gone >= 3 || _other >= 6 || last == null);

    double edge(num value, int size) =>
        math.min(value, size - 1 - value) / size;
    final near = [
      for (final p in all) ...[edge(p.x, small.width), edge(p.y, small.height)],
    ].reduce(math.min);
    final xs = [for (final p in all) p.x], ys = [for (final p in all) p.y];
    final box = math.Rectangle(
      xs.reduce(math.min),
      ys.reduce(math.min),
      xs.reduce(math.max) - xs.reduce(math.min),
      ys.reduce(math.max) - ys.reduce(math.min),
    );
    final sight = near < .012
        ? _Sight.cutOff
        : math.max(box.width / small.width, box.height / small.height) < .45
        ? _Sight.small
        : isNew
        ? _Sight.good
        : _Sight.same;
    if (sight != _Sight.good) {
      _reset();
      _show(sight, corners, false, small);
      return;
    }

    final scale = frame.height / small.height;
    final part = math.Rectangle(
      box.left * scale,
      box.top * scale,
      box.width * scale,
      box.height * scale,
    );
    final glares = glare(frame, part) > .06;
    final sharp = sharpness(frame, part);
    _sharp.add(sharp);
    if (_sharp.length > 6) _sharp.removeAt(0);
    final moved = before == null
        ? double.infinity
        : [
                before.topLeft.distanceTo(corners.topLeft),
                before.topRight.distanceTo(corners.topRight),
                before.bottomLeft.distanceTo(corners.bottomLeft),
                before.bottomRight.distanceTo(corners.bottomRight),
              ].reduce(math.max) /
              small.height;
    if (moved > .016) {
      _steady.reset();
    }
    _steady.start();
    final time = _steady.elapsed;
    final isSharp = sharp > _sharp.reduce(math.max) * .7;
    if (_waiting < _mostWaiting &&
        time >= (glares ? _stillInGlare : _still) &&
        (isSharp || time >= _longEnough)) {
      _take();
      return;
    }
    _show(sight, corners, glares, small);
  }

  void _reset() {
    _steady
      ..stop()
      ..reset();
    _sharp.clear();
  }

  void _show(_Sight sight, Corners? corners, bool glares, SmallPicture small) =>
      setState(() {
        _sight = sight;
        _corners = corners;
        _glare = glares;
        _frameSize = Size(small.width.toDouble(), small.height.toDouble());
      });

  Future<void> _take() async {
    if (_taking || !_ready || _waiting >= _mostWaiting) return;
    setState(() {
      _taking = true;
      _note = null;
    });
    try {
      final photo = await _camera!.takePicture().timeout(_patience);
      HapticFeedback.mediumImpact();
      _lastLook = _look;
      _gone = 0;
      _other = 0;
      _reset();
      _keep(photo);
    } catch (error, stack) {
      debugPrint('Photo failed: $error\n$stack');
      if (!mounted) return;
      _reset();
      setState(() => _note = 'Fotoğraf çekilemedi. Yeniden dene.');
      if (error is TimeoutException) await _reopen();
    } finally {
      if (mounted) setState(() => _taking = false);
    }
  }

  /// Cuts out and saves the photo while the next one is being placed.
  void _keep(String photo) {
    _waiting++;
    _work = _work.then((_) async {
      String? cut;
      try {
        final result = await widget.cut(photo);
        cut = result.path;
        final album = _album ??= await widget.openAlbum();
        _album = await widget.store.addPhoto(album, result.path);
        _taken++;
        _undoable++;
        if (!result.found) {
          _note =
              'Son fotoğrafın kenarları bulunamadı, kare olduğu gibi '
              'kaydedildi. Zemin düz ve koyu olursa daha kolay bulunur.';
        }
      } catch (error, stack) {
        debugPrint('Photo not saved: $error\n$stack');
        _lastLook = null;
        _note =
            'Son fotoğraf kaydedilemedi. Telefonda boş yer olduğundan emin '
            'ol ve onu yeniden çek.';
      } finally {
        if (cut != null) await deleteCopies([cut]);
        _waiting--;
        if (mounted) setState(() {});
      }
    });
    if (mounted) setState(() {});
  }

  Future<void> _undo() async {
    final album = _album;
    if (_undoable == 0 || _waiting > 0 || album == null) return;
    _undoable--;
    try {
      _album = await widget.store.removePhoto(album, album.album!.photos.last);
      _taken--;
      // The same photo may be taken again.
      _lastLook = null;
      _note = 'Son fotoğraf silindi. Yeniden çekebilirsin.';
    } catch (error, stack) {
      debugPrint('Photo not removed: $error\n$stack');
      _note = 'Son fotoğraf silinemedi.';
    }
    if (mounted) setState(() {});
  }

  Future<void> _finish() async {
    if (_leaving) return;
    setState(() => _leaving = true);
    await _work;
    if (mounted) Navigator.pop(context, _album);
  }

  String get _hint {
    if (_leaving) return 'Son fotoğraf hazırlanıyor…';
    if (_taking) return 'Çekiliyor, sabit tut…';
    if (_note case final note?) return note;
    if (_waiting >= _mostWaiting) return 'Öncekiler hazırlanıyor, bir saniye…';
    return switch (_sight) {
      _Sight.nothing when _taken > 0 => 'Sıradaki fotoğrafı koy.',
      _Sight.nothing =>
        'Fotoğrafı düz ve koyu bir zemine koy.\n'
            'Kendisi çekmezse düğmeye dokun.',
      _Sight.small => 'Biraz yaklaş.',
      _Sight.cutOff => 'Fotoğrafın tamamı görünsün.',
      _Sight.same => 'Çekildi. Sıradaki fotoğrafı koy.',
      _Sight.good when _glare =>
        'Işık fotoğrafta parlıyor.\nTelefonu ya da lambayı biraz kaydır.',
      _Sight.good => 'Güzel, sabit tut…',
    };
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (popped, _) {
      if (!popped) _finish();
    },
    child: Theme(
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
          title: Text(
            _taken == 0 ? 'Fotoğraf çek' : '$_taken fotoğraf çekildi',
          ),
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
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          _hint,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 17,
                          ),
                        ),
                      ),
                    ),
                    _buttons(),
                  ],
                ),
        ),
      ),
    ),
  );

  Widget _view() => AspectRatio(
    aspectRatio: _camera!.aspectRatio,
    child: Stack(
      fit: StackFit.expand,
      children: [
        _camera!.preview(),
        CustomPaint(
          painter: _OutlinePainter(
            corners: _corners,
            frame: _frameSize,
            color: _taking || _sight == _Sight.good
                ? const Color(0xFF69F0AE)
                : Colors.white,
          ),
        ),
      ],
    ),
  );

  Widget _buttons() {
    final idle = _ready && !_taking && !_leaving && _waiting < _mostWaiting;
    final last = _undoable > 0 ? _album?.pagePaths.lastOrNull : null;
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          Expanded(
            child: last == null
                ? const SizedBox()
                : Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: Image.file(
                          File(last),
                          key: ValueKey(last),
                          width: 52,
                          height: 64,
                          cacheWidth: 200,
                          fit: BoxFit.contain,
                          errorBuilder: (_, _, _) =>
                              const SizedBox(width: 52, height: 64),
                        ),
                      ),
                      IconButton(
                        onPressed: idle && _waiting == 0 ? _undo : null,
                        tooltip: 'Son fotoğrafı sil',
                        icon: const Icon(Icons.undo),
                      ),
                    ],
                  ),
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
            child: Align(
              alignment: Alignment.centerRight,
              child: _leaving
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: CircularProgressIndicator(),
                    )
                  : FilledButton(
                      onPressed: _finish,
                      child: const Text('Bitti'),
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
                  ? 'Fotoğraf çekmek için kamera izni gerekiyor. İzni '
                        'telefonun ayarlarından da verebilirsin.'
                  : 'Kamera açılamadı.\nAyrıntı: ${scanErrorDetail(error)}',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 16),
            ),
            const SizedBox(height: 24),
            FilledButton(onPressed: _open, child: const Text('Yeniden dene')),
          ],
        ),
      ),
    );
  }
}

/// Draws the edges that were found. Preview and frames share the centre and
/// the long side, but not always their proportions.
class _OutlinePainter extends CustomPainter {
  const _OutlinePainter({
    required this.corners,
    required this.frame,
    required this.color,
  });

  final Corners? corners;
  final Size frame;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final corners = this.corners;
    if (corners == null) return;
    final scale = size.height / frame.height;
    Offset at(math.Point<double> p) => Offset(
      size.width / 2 + (p.x + .5 - frame.width / 2) * scale,
      (p.y + .5) * scale,
    );
    final outline = Path()
      ..addPolygon([
        at(corners.topLeft),
        at(corners.topRight),
        at(corners.bottomRight),
        at(corners.bottomLeft),
      ], true);
    canvas
      ..clipRect(Offset.zero & size)
      ..drawPath(outline, Paint()..color = color.withValues(alpha: .12))
      ..drawPath(
        outline,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = 3
          ..color = color,
      );
  }

  @override
  bool shouldRepaint(_OutlinePainter old) =>
      old.corners != corners || old.color != color || old.frame != frame;
}
