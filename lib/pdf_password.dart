import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pdf/pdf.dart';
// The library leaves encryption to its users but does not export these.
// ignore_for_file: implementation_imports
import 'package:pdf/src/pdf/format/dict.dart';
import 'package:pdf/src/pdf/format/num.dart';
import 'package:pdf/src/pdf/format/object_base.dart';
import 'package:pdf/src/pdf/format/string.dart';
import 'package:pointycastle/api.dart' show KeyParameter, ParametersWithIV;
import 'package:pointycastle/block/aes.dart';
import 'package:pointycastle/block/modes/cbc.dart';

/// Locks a PDF, so that it opens only with [password]: AES with 256 bits, as
/// described in ISO 32000-2, 7.6 (revision 6). Must be made before the
/// document is written.
class PdfPassword extends PdfEncryption {
  PdfPassword(super.pdfDocument, String password) : _key = _random(32) {
    // The standard allows no more than 127 bytes.
    final all = utf8.encode(password);
    final secret = all.length > 127 ? all.sublist(0, 127) : all;
    final (user, userKey) = _entry(secret, const []);
    final (owner, ownerKey) = _entry(secret, user);
    const rights = -4;
    final checked = Uint8List(16)
      ..buffer.asByteData().setInt32(0, rights, Endian.little)
      ..fillRange(4, 8, 0xff)
      ..setAll(8, ascii.encode('Tadb'))
      ..setAll(12, _random(4));
    PdfString hex(List<int> bytes) => PdfString(
      Uint8List.fromList(bytes),
      format: PdfStringFormat.binary,
      encrypted: false,
    );
    params
      ..['/Filter'] = const PdfName('/Standard')
      ..['/V'] = const PdfNum(5)
      ..['/R'] = const PdfNum(6)
      ..['/Length'] = const PdfNum(256)
      ..['/P'] = const PdfNum(rights)
      ..['/U'] = hex(user)
      ..['/UE'] = hex(userKey)
      ..['/O'] = hex(owner)
      ..['/OE'] = hex(ownerKey)
      ..['/Perms'] = hex(_aes(_key, Uint8List(16), checked))
      ..['/CF'] = PdfDict.values({
        '/StdCF': PdfDict.values({
          '/AuthEvent': const PdfName('/DocOpen'),
          '/CFM': const PdfName('/AESV3'),
          '/Length': const PdfNum(32),
        }),
      })
      ..['/StmF'] = const PdfName('/StdCF')
      ..['/StrF'] = const PdfName('/StdCF');
  }

  /// What the contents are locked with. The password only unlocks this key.
  final Uint8List _key;

  @override
  Uint8List encrypt(Uint8List input, PdfObjectBase object) {
    final start = _random(16);
    final padding = 16 - input.length % 16;
    final padded = Uint8List(input.length + padding)
      ..setAll(0, input)
      ..fillRange(input.length, input.length + padding, padding);
    return Uint8List(16 + padded.length)
      ..setAll(0, start)
      ..setAll(16, _aes(_key, start, padded));
  }

  (Uint8List check, Uint8List key) _entry(List<int> secret, List<int> user) {
    final checkSalt = _random(8), keySalt = _random(8);
    return (
      Uint8List.fromList([
        ..._hash(secret, checkSalt, user),
        ...checkSalt,
        ...keySalt,
      ]),
      _aes(_hash(secret, keySalt, user), Uint8List(16), _key),
    );
  }
}

Uint8List _random(int length) {
  final random = Random.secure();
  return Uint8List.fromList([
    for (var i = 0; i < length; i++) random.nextInt(256),
  ]);
}

Uint8List _aes(Uint8List key, Uint8List start, Uint8List input) {
  final cipher = CBCBlockCipher(AESEngine())
    ..init(true, ParametersWithIV(KeyParameter(key), start));
  final output = Uint8List(input.length);
  for (var at = 0; at < input.length; at += 16) {
    cipher.processBlock(input, at, output, at);
  }
  return output;
}

/// Algorithm 2.B of the standard.
Uint8List _hash(List<int> secret, List<int> salt, List<int> user) {
  var key = sha256.convert([...secret, ...salt, ...user]).bytes;
  for (var round = 0; ; round++) {
    final once = [...secret, ...key, ...user];
    final input = Uint8List(once.length * 64);
    for (var i = 0; i < 64; i++) {
      input.setAll(i * once.length, once);
    }
    final locked = _aes(
      Uint8List.fromList(key.sublist(0, 16)),
      Uint8List.fromList(key.sublist(16, 32)),
      input,
    );
    final rest = locked.take(16).fold(0, (sum, byte) => sum + byte) % 3;
    key = [sha256, sha384, sha512][rest].convert(locked).bytes;
    if (round >= 63 && locked.last <= round + 1 - 32) break;
  }
  return Uint8List.fromList(key.sublist(0, 32));
}
