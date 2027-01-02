import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset;

import 'page_marks.dart';

/// Lays [marks], by page, over the pages of [pdf]. Everything else in it stays
/// as it is: letters stay letters, sharp and searchable.
///
/// Throws a [FormatException] when the file is locked, damaged or does not have
/// [pageCount] pages.
Uint8List markPdf(Uint8List pdf, int pageCount, Map<int, MarkDrawing> marks) {
  final file = _PdfFile(pdf);
  final pages = file.pages();
  if (pages.length != pageCount) throw const FormatException('Page count');
  final out = _Writer(file);
  for (final MapEntry(key: index, value: drawing) in marks.entries) {
    final page = pages[index];
    out.replace(page.ref, _marked(file, out, page.whole, drawing));
  }
  return out.finish(file.trailer['Root'], info: file.trailer['Info']);
}

/// A new PDF with only the pages of [pdf] named in [chosen], in that order.
/// Nothing of the other pages is left in it.
Uint8List pickPages(Uint8List pdf, int pageCount, List<int> chosen) {
  final file = _PdfFile(pdf);
  final pages = file.pages();
  if (pages.length != pageCount) throw const FormatException('Page count');
  final out = _Writer(file);
  final parent = out.reserve();
  final kids = <Object?>[];
  for (final page in pages) {
    // A link may still lead to a page that is not taken along.
    out.replace(page.ref, null);
  }
  for (final index in chosen) {
    final page = {...pages[index].whole};
    for (final key in const [
      'B', 'AA', 'Metadata', 'PieceInfo', 'StructParents', 'Tabs', 'Thumb', //
    ]) {
      page.remove(key);
    }
    page['Parent'] = parent;
    final annotations = file.resolve(page['Annots']);
    if (annotations is List<Object?>) {
      page['Annots'] = [
        for (final entry in annotations)
          if (file.resolve(entry) case final Map<String, Object?> annotation)
            out.add(_alone(file, annotation)),
      ];
    }
    kids.add(out.add(page));
  }
  out.fill(parent, {
    'Type': const _Name('Pages'),
    'Kids': kids,
    'Count': _Raw('${kids.length}'),
  });
  final root = file.resolve(file.trailer['Root']);
  final layers = root is Map<String, Object?> ? root['OCProperties'] : null;
  return out.finish(
    out.add({
      'Type': const _Name('Catalog'),
      'Pages': parent,
      // Without it, layers that are switched off would show.
      'OCProperties': ?layers,
    }),
  );
}

/// An annotation without what ties it to other pages.
Map<String, Object?> _alone(_PdfFile file, Map<String, Object?> annotation) {
  final copy = {...annotation};
  for (final key in const [
    'P', 'Parent', 'Popup', 'IRT', 'Dest', 'AA', 'StructParent', 'Kids', //
  ]) {
    copy.remove(key);
  }
  final action = file.resolve(copy['A']);
  final kind = action is Map<String, Object?>
      ? file.resolve(action['S'])
      : null;
  if (kind is! _Name || kind.text != 'URI') {
    copy.remove('A');
  } else {
    copy['A'] = {...action! as Map<String, Object?>}..remove('Next');
  }
  return copy;
}

Map<String, Object?> _marked(
  _PdfFile file,
  _Writer out,
  Map<String, Object?> page,
  MarkDrawing drawing,
) {
  final box = _box(file, page);
  final turn = ((_number(file.resolve(page['Rotate'])) ?? 0) ~/ 90) % 4;
  final w = box.right - box.left, h = box.top - box.bottom;
  final (wide, high) = turn.isEven ? (w, h) : (h, w);
  // From the page as it is seen to the page as it is stored.
  final matrix = switch (turn) {
    0 => [1.0, 0.0, 0.0, 1.0, box.left, box.bottom],
    1 => [0.0, 1.0, -1.0, 0.0, box.right, box.bottom],
    2 => [-1.0, 0.0, 0.0, -1.0, box.right, box.top],
    _ => [0.0, -1.0, 1.0, 0.0, box.left, box.top],
  };
  final pictures = <String, Object?>{};
  final code = StringBuffer();
  final sx = wide / drawing.size.width, sy = high / drawing.size.height;
  String at(Offset point) => '${_f(point.dx * sx)} ${_f(high - point.dy * sy)}';
  for (final (:line, :colour, :width, :marker) in drawing.strokes) {
    if (line.isEmpty) continue;
    final rgb = [
      for (final shift in const [16, 8, 0]) _f((colour >> shift & 255) / 255),
    ].join(' ');
    code.write(
      'q ${marker ? '/M gs 0 J' : '1 J'} 1 j $rgb RG ${_f(width * sx)} w\n'
      '${at(line.first)} m\n',
    );
    for (final point in line.length == 1 ? line : line.skip(1)) {
      code.write('${at(point)} l\n');
    }
    code.write('S Q\n');
  }
  for (final (index, note) in drawing.notes.indexed) {
    final (box: place, :width, :height, :rgb) = note;
    pictures['N$index'] = out.add(
      _Stream({
        'Type': const _Name('XObject'),
        'Subtype': const _Name('Image'),
        'Width': _Raw('$width'),
        'Height': _Raw('$height'),
        'ColorSpace': const _Name('DeviceRGB'),
        'BitsPerComponent': const _Raw('8'),
        'Filter': const _Name('FlateDecode'),
      }, Uint8List.fromList(zlib.encode(rgb))),
    );
    code.write(
      'q ${_f(place.width * sx)} 0 0 ${_f(place.height * sy)} '
      '${at(place.bottomLeft)} cm /N$index Do Q\n',
    );
  }
  final form = out.add(
    _Stream({
      'Type': const _Name('XObject'),
      'Subtype': const _Name('Form'),
      'BBox': [
        for (final n in [0.0, 0.0, wide, high]) _Raw(_f(n)),
      ],
      'Matrix': [for (final n in matrix) _Raw(_f(n))],
      'Resources': {
        'ExtGState': {
          'M': {
            'Type': const _Name('ExtGState'),
            'BM': const _Name('Multiply'),
          },
        },
        'XObject': pictures,
      },
    }, latin1.encode('$code')),
  );

  final resources = switch (file.resolve(page['Resources'])) {
    final Map<String, Object?> map => {...map},
    _ => <String, Object?>{},
  };
  final objects = switch (file.resolve(resources['XObject'])) {
    final Map<String, Object?> map => {...map},
    _ => <String, Object?>{},
  };
  var name = 'Isaret';
  while (objects.containsKey(name)) {
    name += 'x';
  }
  objects[name] = form;
  resources['XObject'] = objects;
  final contents = page['Contents'];
  final old = file.resolve(contents);
  return {
    ...page,
    'Resources': resources,
    'Contents': [
      out.add(_Stream({}, latin1.encode('q\n'))),
      if (old is List<Object?>) ...old else if (old is _Stream) contents,
      out.add(_Stream({}, latin1.encode('\nQ q /$name Do Q\n'))),
    ],
  };
}

/// The part of the page that is shown.
({double left, double bottom, double right, double top}) _box(
  _PdfFile file,
  Map<String, Object?> page,
) {
  ({double left, double bottom, double right, double top})? read(String key) {
    final box = file.resolve(page[key]);
    if (box is! List<Object?> || box.length < 4) return null;
    final n = [for (final entry in box) _number(file.resolve(entry))];
    if (n.take(4).contains(null)) return null;
    final made = (
      left: math.min(n[0]!, n[2]!),
      bottom: math.min(n[1]!, n[3]!),
      right: math.max(n[0]!, n[2]!),
      top: math.max(n[1]!, n[3]!),
    );
    return made.right - made.left < 1 || made.top - made.bottom < 1
        ? null
        : made;
  }

  final paper = read('MediaBox') ?? (left: 0, bottom: 0, right: 612, top: 792);
  final crop = read('CropBox');
  if (crop == null) return paper;
  final both = (
    left: math.max(paper.left, crop.left),
    bottom: math.max(paper.bottom, crop.bottom),
    right: math.min(paper.right, crop.right),
    top: math.min(paper.top, crop.top),
  );
  return both.right - both.left < 1 || both.top - both.bottom < 1
      ? paper
      : both;
}

String _f(double value) {
  final text = value.toStringAsFixed(4);
  return text.replaceFirst(RegExp(r'\.?0+$'), '');
}

double? _number(Object? value) =>
    value is _Raw ? double.tryParse(value.text) : null;

/// Numbers, strings, true and false, exactly as they stand in the file.
class _Raw {
  const _Raw(this.text);

  final String text;
}

/// A name without its slash, otherwise as it stands in the file.
class _Name {
  const _Name(this.text);

  final String text;
}

class _Ref {
  const _Ref(this.number);

  final int number;
}

/// An object that is not in the old file.
class _New {
  _New(this.number);

  final int number;
}

class _Stream {
  _Stream(this.head, this.bytes);

  final Map<String, Object?> head;
  final Uint8List bytes;
}

typedef _Page = ({int ref, Map<String, Object?> whole});

/// Reads the objects of a PDF.
class _PdfFile {
  _PdfFile(this.bytes) {
    // Some files have something else before their real start.
    _shift = math.max(0, _find('%PDF-', 0, math.min(bytes.length, 1024)));
    final start = _findLast('startxref');
    if (start < 0) throw const FormatException('No startxref');
    final reader = _Reader(bytes, start + 9);
    var at = int.tryParse(_rawOf(reader.value()));
    final seen = <int>{};
    final more = <int>[];
    while (at != null && seen.add(at)) {
      final head = _readPlaces(at + _shift);
      if (trailer.isEmpty) trailer = head;
      // Newer entries come first, and the first one counts.
      if (_int(head['XRefStm']) case final other? when seen.add(other)) {
        _readPlaces(other + _shift);
      }
      if (_int(head['Prev']) case final before?) more.add(before);
      at = more.isEmpty ? null : more.removeAt(0);
    }
    if (trailer.containsKey('Encrypt')) throw const FormatException('Locked');
  }

  final Uint8List bytes;
  late final int _shift;
  Map<String, Object?> trailer = {};

  /// Where each object stands: in the file, or in another object.
  final _places = <int, ({int at, int? holder})?>{};
  final _known = <int, Object?>{};
  final _holders = <int, Map<int, Object?>>{};

  static String _rawOf(Object? value) => value is _Raw ? value.text : '';
  static int? _int(Object? value) => int.tryParse(_rawOf(value));

  int _find(String text, int from, int to) {
    final code = latin1.encode(text);
    outer:
    for (var i = from; i <= to - code.length; i++) {
      for (var j = 0; j < code.length; j++) {
        if (bytes[i + j] != code[j]) continue outer;
      }
      return i;
    }
    return -1;
  }

  int _findLast(String text) {
    for (var i = bytes.length - text.length; i >= 0; i--) {
      if (_find(text, i, i + text.length) == i) return i;
    }
    return -1;
  }

  Map<String, Object?> _readPlaces(int at) {
    final reader = _Reader(bytes, at);
    if (!reader.skipWord('xref')) return _readPlaceStream(at);
    while (!reader.skipWord('trailer')) {
      final first = _int(reader.value()), count = _int(reader.value());
      if (first == null || count == null) throw const FormatException('xref');
      for (var i = 0; i < count; i++) {
        final place = _int(reader.value());
        reader.value();
        final used = reader.skipWord('n');
        if (place == null || (!used && !reader.skipWord('f'))) {
          throw const FormatException('xref');
        }
        _places.putIfAbsent(
          first + i,
          () => used ? (at: place + _shift, holder: null) : null,
        );
      }
    }
    return reader.value()! as Map<String, Object?>;
  }

  Map<String, Object?> _readPlaceStream(int at) {
    final stream = _objectAt(at, null);
    if (stream is! _Stream) throw const FormatException('xref');
    final head = stream.head;
    final widths = [for (final w in head['W']! as List<Object?>) _int(w)!];
    final parts = head['Index'] is List<Object?>
        ? [for (final n in head['Index']! as List<Object?>) _int(n)!]
        : [0, _int(head['Size'])!];
    final data = _unpack(stream);
    var i = 0;
    int next(int width, int missing) {
      if (width == 0) return missing;
      var value = 0;
      for (var k = 0; k < width; k++) {
        value = value << 8 | data[i++];
      }
      return value;
    }

    for (var p = 0; p + 1 < parts.length; p += 2) {
      for (var n = 0; n < parts[p + 1]; n++) {
        final kind = next(widths[0], 1);
        final a = next(widths[1], 0), b = next(widths[2], 0);
        _places.putIfAbsent(
          parts[p] + n,
          () => switch (kind) {
            1 => (at: a + _shift, holder: null),
            2 => (at: b, holder: a),
            _ => null,
          },
        );
      }
    }
    return head;
  }

  /// The object that starts at [at]. With a [number], only that one will do.
  Object? _objectAt(int at, int? number) {
    if (at < 0 || at >= bytes.length) throw const FormatException('Place');
    final reader = _Reader(bytes, at);
    final found = _int(reader.value());
    reader.value();
    if (!reader.skipWord('obj') || (number != null && found != number)) {
      throw FormatException('No object $number at $at');
    }
    final value = reader.value();
    if (value is! Map<String, Object?> || !reader.skipWord('stream')) {
      return value;
    }
    var start = reader.at;
    if (bytes[start] == 13) start++;
    if (bytes[start] == 10) start++;
    final length = _int(resolve(value['Length']));
    var end = length == null ? -1 : start + length;
    if (end < start ||
        end > bytes.length ||
        !_Reader(bytes, end).skipWord('endstream')) {
      end = _find('endstream', start, bytes.length);
      if (end < 0) throw const FormatException('Stream');
      if (end > start && bytes[end - 1] == 10) end--;
      if (end > start && bytes[end - 1] == 13) end--;
    }
    return _Stream(value, Uint8List.sublistView(bytes, start, end));
  }

  Object? resolve(Object? value) {
    for (var i = 0; value is _Ref && i < 20; i++) {
      value = object(value.number);
    }
    return value is _Ref ? null : value;
  }

  Object? object(int number) {
    if (_known.containsKey(number)) return _known[number];
    final place = _places[number];
    return _known[number] = switch (place) {
      null => null,
      (:final at, holder: null) => _objectAt(at, number),
      (at: _, :final holder?) => _inside(holder)[number],
    };
  }

  /// The objects in the object numbered [holder], by their own numbers.
  Map<int, Object?> _inside(int holder) => _holders[holder] ??= () {
    final stream = _objectAt(_places[holder]!.at, holder);
    if (stream is! _Stream) throw const FormatException('Object stream');
    final data = _unpack(stream);
    final first = _int(resolve(stream.head['First']))!;
    final count = _int(resolve(stream.head['N']))!;
    final heads = _Reader(data, 0);
    final places = [
      for (var i = 0; i < count; i++)
        (_int(heads.value())!, _int(heads.value())!),
    ];
    return {
      for (final (number, at) in places)
        number: _Reader(data, first + at).value(),
    };
  }();

  Uint8List _unpack(_Stream stream) {
    var filter = resolve(stream.head['Filter']);
    var options = resolve(stream.head['DecodeParms']);
    if (filter is List<Object?>) {
      if (filter.length > 1) throw const FormatException('Filters');
      filter = filter.isEmpty ? null : resolve(filter.single);
    }
    if (options is List<Object?>) {
      options = options.isEmpty ? null : resolve(options.first);
    }
    if (filter == null) return stream.bytes;
    if (filter is! _Name || filter.text != 'FlateDecode') {
      throw const FormatException('Filter');
    }
    final data = Uint8List.fromList(zlib.decode(stream.bytes));
    if (options is! Map<String, Object?>) return data;
    final kind = _int(resolve(options['Predictor'])) ?? 1;
    if (kind == 1) return data;
    if (kind < 10) throw const FormatException('Predictor');
    final colours = _int(resolve(options['Colors'])) ?? 1;
    final bits = _int(resolve(options['BitsPerComponent'])) ?? 8;
    final columns = _int(resolve(options['Columns'])) ?? 1;
    return _undoPng(
      data,
      (columns * colours * bits + 7) ~/ 8,
      math.max(1, colours * bits ~/ 8),
    );
  }

  static Uint8List _undoPng(Uint8List data, int width, int step) {
    final rows = data.length ~/ (width + 1);
    final out = Uint8List(rows * width);
    for (var y = 0; y < rows; y++) {
      final kind = data[y * (width + 1)];
      for (var x = 0; x < width; x++) {
        final to = y * width + x;
        final a = x >= step ? out[to - step] : 0;
        final b = y > 0 ? out[to - width] : 0;
        final c = x >= step && y > 0 ? out[to - width - step] : 0;
        out[to] =
            data[y * (width + 1) + 1 + x] +
            switch (kind) {
              0 => 0,
              1 => a,
              2 => b,
              3 => (a + b) ~/ 2,
              4 => _paeth(a, b, c),
              _ => throw const FormatException('Predictor'),
            };
      }
    }
    return out;
  }

  static int _paeth(int a, int b, int c) {
    final p = a + b - c;
    final pa = (p - a).abs(), pb = (p - b).abs(), pc = (p - c).abs();
    return pa <= pb && pa <= pc ? a : (pb <= pc ? b : c);
  }

  /// All pages with what they take over from the groups they are in.
  List<_Page> pages() {
    final root = resolve(trailer['Root']);
    if (root is! Map<String, Object?>) throw const FormatException('Root');
    final found = <_Page>[];
    final seen = <int>{};
    void walk(Object? entry, Map<String, Object?> above) {
      if (entry is! _Ref || !seen.add(entry.number)) {
        throw const FormatException('Page tree');
      }
      final node = resolve(entry);
      if (node is! Map<String, Object?>) throw const FormatException('Page');
      final whole = {
        for (final key in const ['Resources', 'MediaBox', 'CropBox', 'Rotate'])
          key: ?(node[key] ?? above[key]),
      };
      final kids = resolve(node['Kids']);
      if (kids is List<Object?>) {
        for (final kid in kids) {
          walk(kid, whole);
        }
      } else {
        found.add((ref: entry.number, whole: {...node, ...whole}));
      }
    }

    walk(root['Pages'], const {});
    return found;
  }
}

/// Reads one value after the other.
class _Reader {
  _Reader(this.bytes, this.at);

  final Uint8List bytes;
  int at;

  static bool _isSpace(int c) =>
      c == 32 || c == 10 || c == 13 || c == 9 || c == 12 || c == 0;

  static bool _isEnd(int c) =>
      _isSpace(c) || '()<>[]{}/%'.codeUnits.contains(c);

  void _skipSpace() {
    while (at < bytes.length) {
      if (bytes[at] == 37) {
        while (at < bytes.length && bytes[at] != 10 && bytes[at] != 13) {
          at++;
        }
      } else if (_isSpace(bytes[at])) {
        at++;
      } else {
        return;
      }
    }
  }

  bool skipWord(String word) {
    _skipSpace();
    if (at + word.length > bytes.length) return false;
    for (var i = 0; i < word.length; i++) {
      if (bytes[at + i] != word.codeUnitAt(i)) return false;
    }
    at += word.length;
    return true;
  }

  String _text(int from) =>
      latin1.decode(Uint8List.sublistView(bytes, from, at));

  String _word() {
    final from = at;
    while (at < bytes.length && !_isEnd(bytes[at])) {
      at++;
    }
    if (at == from) throw FormatException('Nothing to read at $at');
    return _text(from);
  }

  Object? value([int depth = 0]) {
    if (depth > 200) throw const FormatException('Too deep');
    _skipSpace();
    if (at >= bytes.length) throw const FormatException('End of file');
    switch (bytes[at]) {
      case 47: // A slash.
        at++;
        return _Name(at < bytes.length && _isEnd(bytes[at]) ? '' : _word());
      case 91: // [
        at++;
        final list = <Object?>[];
        while (!skipWord(']')) {
          list.add(value(depth + 1));
        }
        return list;
      case 40: // (
        final from = at;
        var open = 0;
        do {
          if (at >= bytes.length) throw const FormatException('String');
          final c = bytes[at++];
          if (c == 92) at++;
          if (c == 40) open++;
          if (c == 41) open--;
        } while (open > 0);
        return _Raw(_text(from));
      case 60: // <
        if (skipWord('<<')) {
          final map = <String, Object?>{};
          while (!skipWord('>>')) {
            final key = value(depth + 1);
            if (key is! _Name) throw const FormatException('Key');
            map[key.text] = value(depth + 1);
          }
          return map;
        }
        final from = at;
        while (at < bytes.length && bytes[at] != 62) {
          at++;
        }
        at++;
        return _Raw(_text(from));
    }
    final word = _word();
    if (word == 'null') return null;
    final number = int.tryParse(word);
    if (number == null || number < 0) return _Raw(word);
    // It may be the start of a reference, such as "12 0 R".
    final after = at;
    _skipSpace();
    while (at < bytes.length && bytes[at] >= 48 && bytes[at] <= 57) {
      at++;
    }
    _skipSpace();
    if (at > after + 1 &&
        at < bytes.length &&
        bytes[at] == 82 &&
        (at + 1 == bytes.length || _isEnd(bytes[at + 1]))) {
      at++;
      return _Ref(number);
    }
    at = after;
    return _Raw(word);
  }
}

/// Writes the objects that can be reached into a new file.
class _Writer {
  _Writer(this.file);

  final _PdfFile file;
  final _out = BytesBuilder(copy: false);

  /// The new numbers of old objects, and what is written in their place.
  final _numbers = <int, int>{};
  final _instead = <int, Object?>{};
  final _made = <int, Object?>{};
  final _waiting = <(int, Object? Function())>[];
  int _last = 0;

  void replace(int old, Object? value) => _instead[old] = value;

  _New reserve() => _New(++_last);

  void fill(_New place, Object? value) => _made[place.number] = value;

  _New add(Object? value) {
    final place = reserve();
    fill(place, value);
    return place;
  }

  Uint8List finish(Object? root, {Object? info}) {
    _put('%PDF-1.7\n%âãÏÓ\n');
    final tail = StringBuffer('/Root ');
    _write(root, tail);
    if (info is _Ref) {
      tail.write('/Info ');
      _write(info, tail);
    }
    for (final MapEntry(key: number, :value) in _made.entries) {
      _waiting.add((number, () => value));
    }
    final places = <int, int>{};
    while (_waiting.isNotEmpty) {
      final (number, read) = _waiting.removeLast();
      places[number] = _out.length;
      final value = read();
      final text = StringBuffer('$number 0 obj\n');
      if (value is _Stream) {
        _write({...value.head, 'Length': _Raw('${value.bytes.length}')}, text);
        text.write('\nstream\n');
        _put('$text');
        _out.add(value.bytes);
        _put('\nendstream\nendobj\n');
      } else {
        _write(value, text);
        text.write('\nendobj\n');
        _put('$text');
      }
    }
    final start = _out.length;
    final table = StringBuffer('xref\n0 ${_last + 1}\n0000000000 65535 f \n');
    for (var number = 1; number <= _last; number++) {
      table.write('${'${places[number]!}'.padLeft(10, '0')} 00000 n \n');
    }
    _put(
      '${table}trailer\n<</Size ${_last + 1}$tail>>\n'
      'startxref\n$start\n%%EOF\n',
    );
    return _out.takeBytes();
  }

  void _put(String text) => _out.add(latin1.encode(text));

  int _numberOf(int old) => _numbers[old] ??= () {
    final number = ++_last;
    _waiting.add((
      number,
      () => _instead.containsKey(old) ? _instead[old] : file.object(old),
    ));
    return number;
  }();

  void _write(Object? value, StringBuffer to) {
    switch (value) {
      case null:
        to.write('null ');
      case _Raw(:final text):
        to.write('$text ');
      case _Name(:final text):
        to.write('/$text ');
      case _Ref(:final number):
        to.write('${_numberOf(number)} 0 R ');
      case _New(:final number):
        to.write('$number 0 R ');
      case final List<Object?> list:
        to.write('[');
        for (final entry in list) {
          _write(entry, to);
        }
        to.write(']');
      case final Map<String, Object?> map:
        to.write('<<');
        for (final MapEntry(:key, :value) in map.entries) {
          to.write('/$key ');
          _write(value, to);
        }
        to.write('>>');
      case _:
        throw StateError('$value');
    }
  }
}
