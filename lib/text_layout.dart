import 'text_merge.dart';
import 'turkish_words.dart';

/// One line of recognised text and where it is on the page.
class OcrLine {
  const OcrLine(
    this.text,
    this.left,
    this.top,
    this.right,
    this.bottom, {
    this.starts = const [],
    this.ends = const [],
  });

  final String text;

  /// What else the first and the last word of the line were read as.
  final List<String> starts;
  final List<String> ends;

  final double left;
  final double top;
  final double right;
  final double bottom;

  double get height => bottom - top;
  double get middle => (top + bottom) / 2;
}

/// Puts recognised lines in reading order and joins them into paragraphs, so
/// that copied text does not break off at the end of every printed line. With
/// [known] words, words that were broken at the end of a line are corrected.
String layoutText(List<OcrLine> lines, {TurkishWords? known}) {
  final usable = [
    for (final line in lines)
      if (line.text.trim().isNotEmpty) line,
  ];
  if (usable.isEmpty) return '';
  return _columns(rowsOf(usable))
      .map((column) => _paragraphs(column, known))
      .where((text) => text.isNotEmpty)
      .join('\n\n');
}

/// Pieces that stand next to each other, for example in justified text where
/// wide gaps split a line, become one row.
List<List<OcrLine>> rowsOf(List<OcrLine> lines) {
  final rows = <List<OcrLine>>[];
  for (final line in [...lines]..sort((a, b) => a.middle.compareTo(b.middle))) {
    final last = rows.lastOrNull;
    if (last != null) {
      final middle =
          last.fold(0.0, (sum, piece) => sum + piece.middle) / last.length;
      final height = last
          .followedBy([line])
          .map((piece) => piece.height)
          .reduce((a, b) => a < b ? a : b);
      if ((line.middle - middle).abs() < height * .5) {
        last.add(line);
        continue;
      }
    }
    rows.add([line]);
  }
  for (final row in rows) {
    row.sort((a, b) => a.left.compareTo(b.left));
  }
  return rows;
}

/// Splits facing pages and newspaper columns, which are read one after the
/// other. Headings above the columns stay in front.
List<List<OcrLine>> _columns(List<List<OcrLine>> rows) {
  List<OcrLine> joined(Iterable<List<OcrLine>> rows) => [
    for (final row in rows) _join(row),
  ];

  for (var skip = 0; skip <= 3 && rows.length - skip >= 5; skip++) {
    final body = rows.skip(skip).expand((row) => row).toList();
    final gap = _gutter(body);
    if (gap == null) continue;
    return [
      if (skip > 0) joined(rows.take(skip)),
      ..._columns(rowsOf([...body.where((line) => line.right <= gap)])),
      ..._columns(rowsOf([...body.where((line) => line.left >= gap)])),
    ];
  }
  return [joined(rows)];
}

/// An empty strip from top to bottom with a real column on both sides.
double? _gutter(List<OcrLine> lines) {
  final sorted = [...lines]..sort((a, b) => a.left.compareTo(b.left));
  final left = sorted.first.left;
  final right = lines.map((l) => l.right).reduce((a, b) => a > b ? a : b);
  final width = right - left;
  var reach = sorted.first.right;
  for (var i = 1; i < sorted.length; i++) {
    final start = sorted[i].left;
    if (start - reach > width * .02 &&
        reach - left > width * .25 &&
        right - start > width * .25 &&
        i >= 5 &&
        sorted.length - i >= 5) {
      return (reach + start) / 2;
    }
    if (sorted[i].right > reach) reach = sorted[i].right;
  }
  return null;
}

OcrLine _join(List<OcrLine> row) => OcrLine(
  row.map((piece) => piece.text.trim()).join(' '),
  row.first.left,
  row.map((piece) => piece.top).reduce((a, b) => a < b ? a : b),
  row.map((piece) => piece.right).reduce((a, b) => a > b ? a : b),
  row.map((piece) => piece.bottom).reduce((a, b) => a > b ? a : b),
  starts: row.first.starts,
  ends: row.last.ends,
);

String _paragraphs(List<OcrLine> lines, TurkishWords? known) {
  final left = lines.map((l) => l.left).reduce((a, b) => a < b ? a : b);
  final right = lines.map((l) => l.right).reduce((a, b) => a > b ? a : b);
  final width = right - left;
  final out = StringBuffer(lines.first.text);
  for (var i = 1; i < lines.length; i++) {
    final before = lines[i - 1], line = lines[i];
    // A printed line that reaches the right margin goes on in the next one,
    // unless there is a clear gap or the next line is indented.
    final close =
        line.top - before.bottom < before.height * 1.2 &&
        line.left - before.left < before.height * 1.2;
    // Where the page curls, the margin is not straight. There a long line
    // still goes on when the next one starts in the middle of a sentence.
    final midSentence =
        before.right - before.left > width * .6 &&
        !_ended.hasMatch(before.text) &&
        _lowercase.hasMatch(line.text);
    final goesOn = close && (right - before.right < width * .06 || midSentence);
    final word = goesOn && known != null
        ? joinBroken(
            [before.text.split(' ').last, ...before.ends],
            [line.text.split(' ').first, ...line.starts],
            known,
          )
        : null;
    if (!goesOn) {
      out.write('\n${line.text}');
    } else if (word != null) {
      final text = out.toString();
      out
        ..clear()
        ..write(text.substring(0, text.lastIndexOf(RegExp(r'[ \n]')) + 1))
        ..write(word)
        ..write(line.text.substring(line.text.split(' ').first.length));
    } else if (_apostrophe.hasMatch(before.text) &&
        _lowercase.hasMatch(line.text)) {
      out.write(line.text);
    } else if (_hyphenated.hasMatch(before.text) &&
        _lowercase.hasMatch(line.text)) {
      final text = out.toString();
      out
        ..clear()
        ..write(text.substring(0, text.length - 1))
        ..write(line.text);
    } else {
      if (known != null) {
        final text = out.toString();
        out
          ..clear()
          ..write(endOfLine(text, line.text.split(' ').first, known));
      }
      out.write(' ${line.text}');
    }
  }
  return out.toString();
}

final _ended = RegExp(r'[.:;!?…]["”’)]*$');
final _hyphenated = RegExp(r'\p{L}[-\u00AD\u2010]$', unicode: true);
final _apostrophe = RegExp("\\p{L}['’]\$", unicode: true);
final _lowercase = RegExp(r'^\p{Ll}', unicode: true);
