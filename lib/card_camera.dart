import 'dart:async';
import 'dart:io';
import 'dart:isolate';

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
Future<String> cutCardFile(String photo, CardFrame frame) =>
    Isolate.run(() async {
      final file = File(photo);
      final image = img.decodeImage(await file.readAsBytes());
      if (image == null) throw FormatException('Unknown picture', photo);
      final card = cutCard(img.bakeOrientation(image), frame);
      final out = p.join(
        Directory.systemTemp.path,
        'kart_${DateTime.now().microsecondsSinceEpoch}.jpg',
      );
      await File(out).writeAsBytes(img.encodeJpg(card, quality: 95));
      await file.delete();
      return out;
    });
