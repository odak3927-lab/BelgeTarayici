import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;

import 'card_finder.dart';
import 'card_fixer.dart';

/// Android's own code for large pictures. Every call can fail, for example in
/// tests; the callers then do the same work in Dart.
const _channel = MethodChannel('belge_tarayici/images');

/// A picture and where its top left corner goes on a page.
typedef PlacedPicture = ({RawPicture picture, int left, int top});

/// A photo that Android keeps open while the card is looked for.
class PhonePhoto {
  PhonePhoto._(this._id, this.width, this.height, this.small, this.colours);

  static Future<PhonePhoto> open(
    String path, {
    required int smallHeight,
    bool colour = false,
  }) async {
    final answer = (await _channel.invokeMapMethod<String, Object?>('open', {
      'path': path,
      'smallHeight': smallHeight,
      'colour': colour,
    }))!;
    return PhonePhoto._(
      answer['id']! as int,
      answer['width']! as int,
      answer['height']! as int,
      GreyImage(
        answer['grey']! as Uint8List,
        answer['smallWidth']! as int,
        answer['smallHeight']! as int,
      ),
      answer['rgba'] as Uint8List?,
    );
  }

  final int _id;
  final int width, height;

  /// The whole photo, small and grey.
  final GreyImage small;

  /// The same in red, green, blue and alpha, if asked for.
  final Uint8List? colours;

  /// The red, green, blue and alpha of the area between four corners.
  Future<Uint8List> flat(
    List<img.Point> corners,
    int width,
    int height,
  ) async => (await _channel.invokeMethod<Uint8List>('flat', {
    'id': _id,
    'corners': [
      for (final corner in corners) ...[
        corner.x.toDouble(),
        corner.y.toDouble(),
      ],
    ],
    'width': width,
    'height': height,
  }))!;

  /// The pixels of a part of the photo, exactly as they are.
  Future<RawPicture> part(int left, int top, int width, int height) async {
    final rgba = (await _channel.invokeMethod<Uint8List>('part', {
      'id': _id,
      'left': left,
      'top': top,
      'width': width,
      'height': height,
    }))!;
    return (width: width, height: height, rgba: rgba);
  }

  /// Saves the whole photo, upright, as a JPEG file.
  Future<void> save(String path, int quality) => _channel.invokeMethod('save', {
    'id': _id,
    'path': path,
    'quality': quality,
  });

  Future<void> close() => _channel.invokeMethod('close', {'id': _id});
}

/// Whether there is room for several large pages at once. If Android does not
/// say, there is not.
Future<bool> hasMuchMemory() async {
  try {
    return await _channel.invokeMethod<bool>('hasMuchMemory') ?? false;
  } catch (_) {
    return false;
  }
}

/// Reads a picture file, upright.
Future<RawPicture> decodeOnPhone(String path) async {
  final answer = (await _channel.invokeMapMethod<String, Object?>('decode', {
    'path': path,
  }))!;
  return (
    width: answer['width']! as int,
    height: answer['height']! as int,
    rgba: answer['rgba']! as Uint8List,
  );
}

Map<String, Object> _raw(RawPicture picture) => {
  'width': picture.width,
  'height': picture.height,
  'rgba': picture.rgba,
};

/// Saves a picture as a JPEG file.
Future<void> writeOnPhone(RawPicture picture, String path) =>
    _channel.invokeMethod('write', {'picture': _raw(picture), 'path': path});

/// A picture as a JPEG file in memory.
Future<Uint8List> encodeOnPhone(RawPicture picture, int quality) async =>
    (await _channel.invokeMethod<Uint8List>('encode', {
      'picture': _raw(picture),
      'quality': quality,
    }))!;

/// [sides] as JPEG files, and a white page with [prints] on it.
Future<({List<Uint8List> sides, Uint8List page})> composeOnPhone({
  required int width,
  required int height,
  required List<RawPicture> sides,
  required List<PlacedPicture> prints,
}) async {
  final answer = (await _channel.invokeMapMethod<String, Object?>('compose', {
    'width': width,
    'height': height,
    'sides': [for (final side in sides) _raw(side)],
    'prints': [
      for (final print in prints)
        {..._raw(print.picture), 'left': print.left, 'top': print.top},
    ],
  }))!;
  return (
    sides: (answer['sides']! as List<Object?>).cast<Uint8List>(),
    page: answer['page']! as Uint8List,
  );
}
