import 'package:flutter/services.dart';

/// The phone's own gallery, where other apps see the pictures too.
class Gallery {
  const Gallery();

  static const _channel = MethodChannel('belge_tarayici/gallery');

  /// Copies the picture at [path] into the gallery's [album] and returns where
  /// it is. A copy made earlier at [instead] is replaced if it still exists.
  Future<String> save(
    String path, {
    required String album,
    required String name,
    String? instead,
  }) async => (await _channel.invokeMethod<String>('save', {
    'path': path,
    'album': album,
    'name': name,
    'instead': instead,
  }))!;

  /// Whether saving failed because the user does not allow it. Only Android 9
  /// and older ask.
  static bool isDenied(Object error) =>
      error is PlatformException && error.code == 'denied';
}
