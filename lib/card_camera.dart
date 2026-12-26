import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/widgets.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import 'card_finder.dart';

/// The camera behind the card screen. The phone is held upright.
abstract class CardCamera {
  Future<void> open();

  /// Width by height of the upright preview.
  double get aspectRatio;
  Widget preview();

  /// Small upright pictures of what the camera sees.
  Stream<GreyImage> frames();

  /// Takes a full photo and returns its path.
  Future<String> takePicture();
  Future<void> close();
}

/// Uses the camera plugin below its usual controller. Only there can the sizes
/// be left to Android, which picks a small one for [frames] and the largest one
/// for photos.
class PhoneCardCamera implements CardCamera {
  CameraPlatform get _platform => CameraPlatform.instance;
  int? _id;
  int _sensorTurns = 1;
  double _aspectRatio = 3 / 4;

  @override
  double get aspectRatio => _aspectRatio;

  @override
  Future<void> open() async {
    final cameras = await _platform.availableCameras();
    final camera = cameras.firstWhere(
      (camera) => camera.lensDirection == CameraLensDirection.back,
      orElse: () => throw CameraException('noCamera', 'No back camera'),
    );
    _sensorTurns = camera.sensorOrientation ~/ 90;
    final id = await _platform.createCameraWithSettings(
      camera,
      const MediaSettings(),
    );
    _id = id;
    final ready = _platform.onCameraInitialized(id).first;
    await _platform.initializeCamera(id);
    final size = await ready.timeout(const Duration(seconds: 10));
    final sides = [size.previewWidth, size.previewHeight]..sort();
    if (sides.first > 0) _aspectRatio = sides.first / sides.last;
  }

  @override
  Widget preview() => _platform.buildPreview(_id!);

  @override
  Stream<GreyImage> frames() =>
      _platform.onStreamedFrameAvailable(_id!).map((frame) {
        final plane = frame.planes.first;
        return GreyImage.fromPlane(
          plane.bytes,
          width: frame.width,
          height: frame.height,
          rowStride: plane.bytesPerRow,
          pixelStride: plane.bytesPerPixel ?? 1,
          quarterTurns: _sensorTurns,
        );
      });

  @override
  Future<String> takePicture() async =>
      (await _platform.takePicture(_id!)).path;

  @override
  Future<void> close() async {
    final id = _id;
    _id = null;
    if (id != null) await _platform.dispose(id);
  }
}

/// Cuts the card out of a photo, saves it as a new file and removes the photo.
Future<String> cutCardFile(String photo, CardFrame frame) async {
  final file = File(photo);
  final bytes = await file.readAsBytes();
  final pixels = await _decodeOnPhone(bytes);
  final out = p.join(
    Directory.systemTemp.path,
    'kart_${DateTime.now().microsecondsSinceEpoch}.jpg',
  );
  await Isolate.run(() async {
    final img.Image image;
    if (pixels != null) {
      image = img.Image.fromBytes(
        width: pixels.width,
        height: pixels.height,
        bytes: pixels.rgba.materialize(),
        numChannels: 4,
      );
    } else {
      final decoded = img.decodeImage(bytes);
      if (decoded == null) throw FormatException('Unknown picture', photo);
      image = img.bakeOrientation(decoded);
    }
    final card = cutCard(image, frame);
    await File(out).writeAsBytes(img.encodeJpg(card, quality: 95));
  });
  await file.delete();
  return out;
}

/// Android's own decoder is several times faster than the one in Dart, and
/// turns the picture upright as well. Null when it cannot read the picture.
Future<({int width, int height, TransferableTypedData rgba})?> _decodeOnPhone(
  Uint8List bytes,
) async {
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final codec = await ui.instantiateImageCodecWithSize(
      buffer,
      // Phones with very many pixels: more than this does not show on a card.
      getTargetSize: (width, height) {
        final part = math.min(1, 4100 / math.max(width, height));
        return ui.TargetImageSize(
          width: (width * part).round(),
          height: (height * part).round(),
        );
      },
    );
    final image = (await codec.getNextFrame()).image;
    codec.dispose();
    final data = await image.toByteData();
    final (width, height) = (image.width, image.height);
    image.dispose();
    if (data == null) return null;
    return (
      width: width,
      height: height,
      rgba: TransferableTypedData.fromList([data]),
    );
  } catch (error) {
    debugPrint('Slow way for the card picture: $error');
    return null;
  }
}
