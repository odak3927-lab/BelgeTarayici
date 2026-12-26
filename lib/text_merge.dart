import 'dart:math' as math;

/// A word from the second reading; [confidence] runs from 0 to 100.
typedef ReadWord = ({String text, double confidence});

/// Corrects the words of [line] with a second reading of the same line.
///
/// A word is only replaced by a similar one, so that a failed second reading,
/// for example of handwriting or a logo, does no harm. Punctuation, numbers and
/// web addresses stay as they were first read.
String mergeReadings(String line, List<ReadWord> second) {
  final first = line.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (first.isEmpty || second.isEmpty) return line;

  // Match the words in order, at the lowest total difference.
  const alone = .6;
  final cost = List.generate(
    first.length + 1,
    (i) => List.generate(second.length + 1, (j) => (i + j) * alone),
  );
  double pair(int i, int j) =>
      _difference(_Word(first[i]).core, _Word(second[j].text).core);
  for (var i = 1; i <= first.length; i++) {
    for (var j = 1; j <= second.length; j++) {
      cost[i][j] = [
        cost[i - 1][j - 1] + pair(i - 1, j - 1),
        cost[i - 1][j] + alone,
        cost[i][j - 1] + alone,
      ].reduce(math.min);
    }
  }
  final words = [...first];
  var i = first.length, j = second.length;
  while (i > 0 && j > 0) {
    if (cost[i][j] == cost[i - 1][j - 1] + pair(i - 1, j - 1)) {
      if (!_isJoined(first, i - 1, second[j - 1].text)) {
        words[i - 1] = _better(first[i - 1], second[j - 1]);
      }
      i--;
      j--;
    } else if (cost[i][j] == cost[i - 1][j] + alone) {
      i--;
    } else {
      j--;
    }
  }
  return words.join(' ');
}

/// Whether the second reading ran the word at [i] together with its neighbour.
bool _isJoined(List<String> first, int i, String second) {
  final core = _Word(first[i]).core, other = _Word(second).core;
  final difference = _difference(core, other);
  return (i > 0 &&
          _difference(_Word(first[i - 1]).core + core, other) < difference) ||
      (i + 1 < first.length &&
          _difference(core + _Word(first[i + 1]).core, other) < difference);
}

String _better(String first, ReadWord second) {
  final word = _Word(first);
  final other = _Word(second.text).core;
  if (!_letters.hasMatch(word.core) || !_letters.hasMatch(other)) return first;
  final difference = _difference(word.core, other);
  final accept =
      (second.confidence >= 40 && difference <= .35) ||
      (second.confidence >= 80 && difference <= .5);
  return accept ? '${word.before}$other${word.after}' : first;
}

final _letters = RegExp(r"^[\p{L}'’]+$", unicode: true);

/// A word without the punctuation around it.
class _Word {
  factory _Word(String text) {
    final match = _parts.firstMatch(text)!;
    return _Word._(match[1]!, match[2]!, match[3]!);
  }

  _Word._(this.before, this.core, this.after);

  static final _parts = RegExp(
    r'^([^\p{L}\p{N}]*)(.*?)([^\p{L}\p{N}]*)$',
    unicode: true,
    dotAll: true,
  );

  final String before;
  final String core;
  final String after;
}

/// 0 for the same word, 1 for entirely different ones.
double _difference(String a, String b) {
  if (a == b) return 0;
  if (a.isEmpty || b.isEmpty) return 1;
  var row = [for (var j = 0; j <= b.length; j++) j];
  for (var i = 1; i <= a.length; i++) {
    final next = [i];
    for (var j = 1; j <= b.length; j++) {
      next.add(
        [
          row[j] + 1,
          next[j - 1] + 1,
          row[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1),
        ].reduce(math.min),
      );
    }
    row = next;
  }
  return row.last / math.max(a.length, b.length);
}
