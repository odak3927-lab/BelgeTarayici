import 'dart:math' as math;

import 'turkish_words.dart';

/// A word from the second reading; [confidence] runs from 0 to 100.
typedef ReadWord = ({String text, double confidence});

/// Corrects the words of [line] with a second reading of the same line.
///
/// A word is only replaced by a similar one, so that a failed second reading,
/// for example of handwriting or a logo, does no harm. Punctuation, numbers and
/// web addresses stay as they were first read. A word that [known] has is not
/// given up for one that it does not have.
String mergeReadings(String line, List<ReadWord> second, TurkishWords known) {
  final first = line.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (first.isEmpty) return line;
  if (second.isEmpty) return _emptyParentheses(_correct(first, known));

  // Match the words in order, at the lowest total difference.
  const alone = .6;
  final cost = List.generate(
    first.length + 1,
    (i) => List.generate(second.length + 1, (j) => (i + j) * alone),
  );
  double pair(int i, int j) =>
      _difference(_Word(first[i]).core, _Word(second[j].text).core);
  double split(int i, int j) =>
      _isSplit(first[i], first[i + 1], second[j], known)
      ? _difference(
          _Word(first[i]).core + _Word(first[i + 1]).core,
          _Word(second[j].text).core,
        )
      : double.infinity;
  for (var i = 1; i <= first.length; i++) {
    for (var j = 1; j <= second.length; j++) {
      cost[i][j] = [
        cost[i - 1][j - 1] + pair(i - 1, j - 1),
        cost[i - 1][j] + alone,
        cost[i][j - 1] + alone,
        if (i > 1) cost[i - 2][j - 1] + split(i - 2, j - 1),
      ].reduce(math.min);
    }
  }
  final words = [...first];
  var i = first.length, j = second.length;
  while (i > 0 && j > 0) {
    if (i > 1 && cost[i][j] == cost[i - 2][j - 1] + split(i - 2, j - 1)) {
      words[i - 2] =
          _Word(first[i - 2]).before +
          _Word(second[j - 1].text).core +
          _Word(first[i - 1]).after;
      words.removeAt(i - 1);
      i -= 2;
      j--;
    } else if (cost[i][j] == cost[i - 1][j - 1] + pair(i - 1, j - 1)) {
      if (!_isJoined(first, i - 1, second[j - 1].text)) {
        words[i - 1] = _better(first[i - 1], second[j - 1], known);
      }
      i--;
      j--;
    } else if (cost[i][j] == cost[i - 1][j] + alone) {
      i--;
    } else {
      j--;
    }
  }
  return _emptyParentheses(_correct(words, known));
}

/// Whether the first reading broke one word, [second], into [start] and [end].
///
/// Two real words that the second reading ran together, such as "var mı", are
/// told apart by the list: at least one part of a broken word is not a word.
bool _isSplit(String start, String end, ReadWord second, TurkishWords known) {
  final a = _Word(start), b = _Word(end), whole = _Word(second.text).core;
  return second.confidence >= 80 &&
      a.after.isEmpty &&
      b.before.isEmpty &&
      _letters.hasMatch(a.core) &&
      _letters.hasMatch(b.core) &&
      !_particles.contains(TurkishWords.lowercase(b.core)) &&
      !(known.contains(a.core) && known.contains(b.core)) &&
      known.contains(whole) &&
      // Letters can be lost at the break too, as in "tekrarluy nz".
      _difference(a.core + b.core, whole) <=
          (second.confidence >= 85 && !known.contains(a.core) ? .3 : .15);
}

/// Short words that are always written apart.
const _particles = {'mı', 'mi', 'mu', 'mü', 'de', 'da', 'ki', 've'};

/// Corrections that need no second reading.
String _correct(List<String> words, TurkishWords known) {
  final out = [
    for (final word in words) _splitM(_restoreA(word, known), known),
  ];
  for (var i = 0; i + 1 < out.length; i++) {
    out[i] = _comma(out[i], out[i + 1], known);
  }
  return out.join(' ');
}

/// In a smudged print "a" looks like "u". A Turkish word has no "u" after "a"
/// or "ı", so this changes only words that do not exist.
String _restoreA(String text, TurkishWords known) {
  final word = _Word(text);
  final core = word.core;
  if (core.length < 7 || !_lowercase.hasMatch(core) || known.contains(core)) {
    return text;
  }
  final fits = [
    for (final match in _misplacedU.allMatches(core))
      if ('${core.substring(0, match.end - 1)}a${core.substring(match.end)}'
          case final fixed when known.contains(fixed))
        fixed,
  ];
  return fits.length == 1 ? '${word.before}${fits.single}${word.after}' : text;
}

final _misplacedU = RegExp('[aı][^aıoueiöü]+u');

/// A comma whose tail faded looks like a full stop, but no sentence starts with
/// a small letter.
String _comma(String text, String next, TurkishWords known) {
  final word = _Word(text), following = _Word(next);
  final ends =
      word.after == '.' &&
      word.core.length >= 4 &&
      _lowercase.hasMatch(word.core) &&
      known.contains(word.core) &&
      !_abbreviations.contains(word.core);
  final goesOn =
      following.before.isEmpty &&
      _lowercase.hasMatch(following.core) &&
      known.contains(following.core);
  return ends && goesOn ? '${word.before}${word.core},' : text;
}

const _abbreviations = {'prof', 'yard', 'yakl', 'bknz', 'uzm'};

/// In small print "rn" looks like "m". Only a word that does not exist is
/// changed, and only when exactly one real word fits.
String _splitM(String text, TurkishWords known) {
  final word = _Word(text);
  final core = word.core;
  if (core.length < 5 || !_lowercase.hasMatch(core) || known.contains(core)) {
    return text;
  }
  final fits = [
    for (var i = 1; i < core.length; i++)
      if (core[i] == 'm')
        if ('${core.substring(0, i)}rn${core.substring(i + 1)}' case final fixed
            when known.contains(fixed))
          fixed,
  ];
  return fits.length == 1 ? '${word.before}${fits.single}${word.after}' : text;
}

/// Repairs the empty parentheses on a page of true or false questions.
///
/// "4 (0Çocuğun" could mean anything by itself. When at least three other
/// numbered lines of [text] have empty parentheses, this one has them too.
String repairQuestions(String text) {
  final lines = text.split('\n');
  if (lines.where(_cleanQuestion.hasMatch).length < 3) return text;
  return [
    for (final line in lines)
      line.replaceFirstMapped(
        _brokenQuestion,
        (match) => '${match[1]}${match[2]!.isEmpty ? '.' : match[2]} ( ) ',
      ),
  ].join('\n');
}

final _cleanQuestion = RegExp(r'^\d{1,3}[.)] \( \) ');
final _brokenQuestion = RegExp(
  r'^(\d{1,3})(?!\d)([.)]?) ?(?:\( ?0? ?\)|\( ?0? ?(?!.*\))|0 ?\)?) ?(?=\p{Lu}\p{L})',
  unicode: true,
);

/// Writes the empty parentheses of a true or false question the same way. They
/// are often read as "()" or "(0".
String _emptyParentheses(String line) {
  final match = _question.firstMatch(line);
  if (match == null) return line;
  final number = match[1], inside = match[2]!;
  final rest = line.substring(match.end);
  final closed = inside.contains(')');
  // Text in parentheses that goes on, perhaps in the next line.
  if (!closed && rest.contains(')')) return line;
  if (!closed && number == null && !inside.contains('0')) return line;
  return '${number ?? ''}( ) $rest';
}

/// A number, if it is on the same line, and the parentheses after it.
final _question = RegExp(
  r'^(\d{1,3}[.)] ?)?\(( ?\) ?|0? )(?=\p{Lu})',
  unicode: true,
);

/// Whether the second reading ran the word at [i] together with its neighbour.
bool _isJoined(List<String> first, int i, String second) {
  final core = _Word(first[i]).core, other = _Word(second).core;
  final difference = _difference(core, other);
  return (i > 0 &&
          _difference(_Word(first[i - 1]).core + core, other) < difference) ||
      (i + 1 < first.length &&
          _difference(core + _Word(first[i + 1]).core, other) < difference);
}

String _better(String first, ReadWord second, TurkishWords known) {
  final word = _Word(first);
  final other = _Word(second.text).core;
  // A closing quotation mark before a suffix, as in "Test"e.
  if (second.confidence >= 60 &&
      _innerQuote.hasMatch(other) &&
      other.replaceAll(_quote, '') == word.core) {
    return '${word.before}${other.replaceAll(_quote, '"')}${word.after}';
  }
  if (!_letters.hasMatch(word.core) || !_letters.hasMatch(other)) return first;
  final difference = _difference(word.core, other);
  final wasWord = known.contains(word.core), isWord = known.contains(other);
  if (wasWord && !isWord) return first;
  // Letters at the edge of a line are easily cut off.
  if (!isWord && word.core.contains(other)) return first;
  // The first reading often drops the marks of ş, ğ or ı.
  final addsMarks =
      _marks(other) > _marks(word.core) && _plain(other) == _plain(word.core);
  if (wasWord && second.confidence < (addsMarks ? 70 : 90)) return first;
  final accept =
      (second.confidence >= 40 && difference <= .35) ||
      (second.confidence >= 80 && difference <= .5);
  return accept ? '${word.before}$other${word.after}' : first;
}

final _quote = RegExp('["“”„]');
final _innerQuote = RegExp('^\\p{L}+["“”„]\\p{L}+\$', unicode: true);

const _marked = {'ç': 'c', 'ğ': 'g', 'ı': 'i', 'ö': 'o', 'ş': 's', 'ü': 'u'};

int _marks(String word) =>
    TurkishWords.lowercase(word).split('').where(_marked.containsKey).length;

String _plain(String word) =>
    TurkishWords.lowercase(word)
        .split('')
        .map((letter) => _marked[letter] ?? letter)
        .join();

final _letters = RegExp(r"^[\p{L}'’]+$", unicode: true);
final _lowercase = RegExp(r'^\p{Ll}+$', unicode: true);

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
