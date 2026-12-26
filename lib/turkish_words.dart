import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The Turkish words that Tesseract's language data knows.
///
/// Being in the list says little about a word, because it holds some mistakes
/// too, and long inflected words can be missing from it.
class TurkishWords {
  /// [bytes] holds one lowercase word per line, sorted by its UTF-8 bytes.
  TurkishWords(this._bytes);

  factory TurkishWords.of(Iterable<String> words) => TurkishWords(
    utf8.encode(
      (words.toList()..sort((a, b) => _compare(utf8.encode(a), utf8.encode(b))))
          .join('\n'),
    ),
  );

  static Future<TurkishWords> load() async {
    // Not named .gz, because Android's build tools unpack such assets.
    final data = await rootBundle.load('assets/tessdata/kelimeler.bin');
    return TurkishWords(await compute(_unpack, data.buffer.asUint8List()));
  }

  final Uint8List _bytes;

  bool contains(String word) {
    final target = utf8.encode(lowercase(word));
    if (target.isEmpty) return false;
    var low = 0, high = _bytes.length;
    while (low < high) {
      final middle = (low + high) ~/ 2;
      var start = middle, end = middle;
      while (start > low && _bytes[start - 1] != _newline) {
        start--;
      }
      while (end < high && _bytes[end] != _newline) {
        end++;
      }
      final order = _compare(Uint8List.sublistView(_bytes, start, end), target);
      if (order == 0) return true;
      if (order < 0) {
        low = end + 1;
      } else {
        high = start;
      }
    }
    return false;
  }

  /// Lowercase with the Turkish pairs I-ı and İ-i.
  static String lowercase(String word) =>
      word.replaceAll('İ', 'i').replaceAll('I', 'ı').toLowerCase();

  static const _newline = 10;

  static int _compare(Uint8List a, Uint8List b) {
    for (var i = 0; i < a.length && i < b.length; i++) {
      if (a[i] != b[i]) return a[i] - b[i];
    }
    return a.length - b.length;
  }
}

Uint8List _unpack(Uint8List packed) => Uint8List.fromList(gzip.decode(packed));
