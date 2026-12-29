import 'dart:ui';

import 'document_store.dart';
import 'page_lines.dart';
import 'searchable_pdf.dart';

/// A place on a page where the searched text stands. It has several [boxes]
/// when it goes on in the next line. They are measured in parts of the page's
/// width and height.
typedef PlaceHit = ({int page, List<Rect> boxes});

/// Every place where [query] stands in the [lines] of a document, whose pages
/// have these [sizes] in pixels. When the words of [query] nowhere follow one
/// another, the places of each single word are given.
List<PlaceHit> findPlaces(
  String query,
  List<List<PageLine>> lines,
  List<Size?> sizes,
) {
  final words = searchKey(query).trim().split(RegExp(r'\s+'));
  if (words.join().length < 2) return [];
  final texts = [for (final page in lines) _PageText(page)];
  List<PlaceHit> find(List<String> wanted) => [
    for (final (page, text) in texts.indexed)
      if (sizes[page] case final size?)
        for (final (start, end) in text.places(wanted))
          (page: page, boxes: text.boxes(start, end, size)),
  ];
  final together = find([words.join(' ')]);
  if (together.isNotEmpty || words.length == 1) return together;
  return find(words.where((word) => word.length > 1).toList());
}

/// The lines of a page as one text, in which every letter knows its place.
class _PageText {
  _PageText(this._lines) {
    for (final (index, line) in _lines.indexed) {
      if (_key.isNotEmpty) {
        // A word that was broken with a hyphen is found as a whole.
        final broken =
            _hyphen.hasMatch(_lines[index - 1].text) &&
            _lowercase.hasMatch(line.text);
        if (broken) {
          final whole = _key.toString();
          _key
            ..clear()
            ..write(whole.substring(0, whole.length - 1));
          _letters.removeLast();
        } else {
          _key.write(' ');
          _letters.add(null);
        }
      }
      _key.write(searchKey(line.text));
      for (var i = 0; i < line.text.length; i++) {
        _letters.add((line: index, letter: i));
      }
    }
  }

  final List<PageLine> _lines;
  final _key = StringBuffer();
  final _letters = <({int line, int letter})?>[];

  static final _hyphen = RegExp(r'\p{L}[-\u00AD\u2010]$', unicode: true);
  static final _lowercase = RegExp(r'^\p{Ll}', unicode: true);

  Iterable<(int, int)> places(List<String> wanted) {
    final text = _key.toString();
    final found = <(int, int)>[
      for (final word in wanted)
        for (
          var at = text.indexOf(word);
          at >= 0;
          at = text.indexOf(word, at + word.length)
        )
          (at, at + word.length),
    ];
    return found..sort((a, b) => a.$1.compareTo(b.$1));
  }

  List<Rect> boxes(int start, int end, Size size) {
    final parts = <int, ({int first, int last})>{};
    for (final letter in _letters.sublist(start, end).nonNulls) {
      final part = parts[letter.line];
      parts[letter.line] = (
        first: part?.first ?? letter.letter,
        last: letter.letter,
      );
    }
    return [
      for (final MapEntry(key: index, value: part) in parts.entries)
        _box(_lines[index], part.first, part.last, size),
    ];
  }

  Rect _box(PageLine line, int first, int last, Size size) {
    final places = placeWords(line);
    double? left, right;
    var at = 0, word = 0;
    for (final text in line.text.split(' ')) {
      if (text.isEmpty) {
        at++;
        continue;
      }
      final place = places[word++];
      final letter = (place.right - place.left) / text.length;
      if (first < at + text.length && last >= at) {
        left ??= place.left + letter * (first - at).clamp(0, text.length);
        right = place.left + letter * (last + 1 - at).clamp(0, text.length);
      }
      at += text.length + 1;
    }
    return Rect.fromLTRB(
      (left ?? line.left) / size.width,
      line.top / size.height,
      (right ?? line.right) / size.width,
      line.bottom / size.height,
    );
  }
}
