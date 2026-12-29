import 'dart:io';

import 'package:flutter/services.dart';

/// Lets the user choose where a backup goes or comes from: a folder of the
/// phone, a memory card or an app such as Google Drive.
class Backup {
  const Backup();

  static const _channel = MethodChannel('belge_tarayici/backup');

  /// Writes all documents in [root] into one file. Returns false when the user
  /// chooses no place for it.
  Future<bool> save(Directory root, String name) async => (await _channel
      .invokeMethod<bool>('save', {'folder': root.path, 'name': name}))!;

  /// Unpacks a backup into the empty folder [target]. Returns false when the
  /// user chooses no file.
  Future<bool> load(Directory target) async =>
      (await _channel.invokeMethod<bool>('load', {'folder': target.path}))!;
}

String backupName(DateTime now) {
  String two(int value) => value.toString().padLeft(2, '0');
  return 'belge-tarayici-yedek-'
      '${now.year}-${two(now.month)}-${two(now.day)}.zip';
}
