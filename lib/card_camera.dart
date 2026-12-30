import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/widgets.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import 'card_finder.dart';
import 'card_fixer.dart';
import 'phone_images.dart';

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
        GreyImage upright(
          CameraImagePlane plane,
          int width,
          int height, [
          List<GreyImage> Function()? colours,
        ]) => GreyImage.fromPlane(
          plane.bytes,
          width: width,
          height: height,
          rowStride: plane.bytesPerRow,
          pixelStride: plane.bytesPerPixel ?? 1,
          quarterTurns: _sensorTurns,
          colours: colours,
        );
        final CameraImageData(:planes, :width, :height) = frame;
        return upright(
          planes.first,
          width,
          height,
          planes.length < 3
              ? null
              : () => [
                  // The colours have half as many pixels both ways.
                  for (final plane in planes.sublist(1, 3))
                    upright(plane, width ~/ 2, height ~/ 2),
                ],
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
  final out = p.join(
    Directory.systemTemp.path,
    'kart_${DateTime.now().microsecondsSinceEpoch}.jpg',
  );
  try {
    await _cutOnPhone(photo, frame, out);
  } catch (error) {
    debugPrint('Slow way for the card picture: $error');
    await Isolate.run(() async {
      final decoded = img.decodeImage(await File(photo).readAsBytes());
      if (decoded == null) throw FormatException('Unknown picture', photo);
      final card = cutCard(img.bakeOrientation(decoded), frame);
      await File(out).writeAsBytes(img.encodeJpg(card, quality: 95));
    });
  }
  await File(photo).delete();
  return out;
}

/// Android holds the photo; here only the places of the corners are worked out.
Future<void> _cutOnPhone(String path, CardFrame frame, String out) async {
  final photo = await PhonePhoto.open(path, smallHeight: smallHeightFor(frame));
  try {
    final small = photo.small;
    final scale = photo.height / small.height;
    final rough = await Isolate.run(() => roughCorners(small, frame, scale));
    final around = surroundings(rough);
    final seen = await photo.flat(around.corners, around.width, around.height);
    final (wide, high) = (photo.width, photo.height);
    final corners = await Isolate.run(
      () => exactCornersIn(seen, rough, wide, high),
    );

    // Only the part with the card, exactly as it is in the photo: Android's own
    // way of bending a picture blurs small print a little.
    int within(double value, int size) => value.round().clamp(0, size - 1);
    final across = [for (final corner in corners) corner.x.toDouble()]..sort();
    final down = [for (final corner in corners) corner.y.toDouble()]..sort();
    final left = within(across.first - 3, photo.width);
    final right = within(across.last + 3, photo.width);
    final top = within(down.first - 3, photo.height);
    final bottom = within(down.last + 3, photo.height);
    final part = await photo.part(
      left,
      top,
      right - left + 1,
      bottom - top + 1,
    );
    final width = cutWidth(rough);
    final card = await cutOutRaw(
      part,
      [
        for (final corner in corners)
          img.Point(corner.x - left, corner.y - top),
      ],
      width,
      (width / cardRatio).round(),
    );
    await writeOnPhone(card, out);
    final table = tableColour(seen);
    if (table != null) {
      final file = File(out);
      await file.writeAsBytes(withTable(await file.readAsBytes(), table));
    }
  } finally {
    await photo.close();
  }
}
