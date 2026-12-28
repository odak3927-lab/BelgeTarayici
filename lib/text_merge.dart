import 'dart:math' as math;

import 'turkish_words.dart';

/// A word from the second reading; [confidence] runs from 0 to 100.
typedef ReadWord = ({String text, double confidence});

/// Corrects the words of [line] with a second reading of the same line.
///
/// The second reading knows Turkish and is usually the better one, but it can
/// fail on handwriting or a logo and it loses letters at the edges. So its words
/// are used only where they resemble the first reading, and a word that [known]
/// has is not given up for one that it does not have. Numbers and web addresses
/// stay as they were first read.
String mergeReadings(String line, List<ReadWord> second, TurkishWords known) {
  final first = joinSuffixes(_withoutPencil(line))
      .replaceAll('ș', 'ş')
      .replaceAll('Ș', 'Ş')
      .replaceAllMapped(_noSpace, (match) => '${match[1]} ${match[2]}')
      .replaceAllMapped(
        _glued,
        (match) => known.contains(match[1]!) && known.contains(match[2]!)
            ? '${match[1]} ${match[2]}'
            : match[0]!,
      )
      .replaceAllMapped(_gluedRange, (match) => '${match[1]} 1${match[2]}')
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .toList();
  if (first.isEmpty) return '';
  if (second.isEmpty) return _emptyParentheses(_correct(first, known));

  // Match the words in order, at the lowest total difference. Either reading
  // may have broken a word in pieces.
  const alone = .6;
  const sizes = [(1, 1), (2, 1), (3, 1), (1, 2), (2, 2)];
  final cost = List.generate(
    first.length + 1,
    (i) => List.generate(second.length + 1, (j) => (i + j) * alone),
  );
  final step = List.generate(
    first.length + 1,
    (_) =>
        List<(int, int, List<String>?)>.filled(second.length + 1, (0, 0, null)),
  );
  for (var i = 0; i <= first.length; i++) {
    for (var j = 0; j <= second.length; j++) {
      if (i + j == 0) continue;
      var best = double.infinity;
      void consider(double value, int a, int b, List<String>? words) {
        if (value >= best) return;
        best = value;
        step[i][j] = (a, b, words);
      }

      if (i > 0) consider(cost[i - 1][j] + alone, 1, 0, null);
      if (j > 0) consider(cost[i][j - 1] + alone, 0, 1, null);
      for (final (a, b) in sizes) {
        if (a > i || b > j) continue;
        final mine = first.sublist(i - a, i), other = second.sublist(j - b, j);
        final next = i < first.length ? first[i] : null;
        final words = a + b == 2 ? null : _regroup(mine, other, next, known);
        if (a + b > 2 && words == null) continue;
        consider(
          cost[i - a][j - b] +
              _difference(
                _plain(mine.map((w) => _Word(w).core).join()),
                _plain(other.map((w) => _Word(w.text).core).join()),
              ) +
              (a + b - 2) * .05,
          a,
          b,
          words,
        );
      }
      cost[i][j] = best;
    }
  }

  // A quotation that is closed on this line, but was not seen to begin.
  final marks = [for (final word in first) _Word(word)];
  final quoteOpen =
      marks.where((word) => _quote.hasMatch(word.after)).length >
      marks.where((word) => _quote.hasMatch(word.before)).length;
  final out = <String>[];
  var i = first.length, j = second.length;
  while (i > 0 || j > 0) {
    final (a, b, words) = step[i][j];
    if (words != null) {
      out.insertAll(0, words);
    } else if (a == 1 && b == 1) {
      out.insert(
        0,
        _isJoined(first, i - 1, second[j - 1].text)
            ? first[i - 1]
            : _better(
                first[i - 1],
                second[j - 1],
                out.firstOrNull,
                known,
                starts: i == 1,
                quoteOpen: quoteOpen,
              ),
      );
    } else if (a == 1) {
      out.insert(0, first[i - 1]);
    }
    i -= a;
    j -= b;
  }
  return _emptyParentheses(_correct(out, known));
}

/// Corrects [merged], which came from [line] and [second], with a [third]
/// reading. Where the first and one other reading agree, they win.
String mergeThird(
  String line,
  List<ReadWord> second,
  String merged,
  List<ReadWord> third,
  TurkishWords known,
) {
  final result = mergeReadings(merged, third, known);
  if (second.isEmpty || third.isEmpty) return result;
  final before = merged.split(' '), words = result.split(' ');
  final other = mergeReadings(line, third, known).split(' ');
  final first = {for (final word in line.split(' ')) _Word(word).core};
  final firstPlain = {for (final core in first) _plain(core)};
  final secondCores = {for (final word in second) _Word(word.text).core};
  final sure = {
    for (final word in third)
      if (word.confidence >= 90) _Word(word.text).core,
  };
  for (var i = 0; i < words.length; i++) {
    final core = _Word(words[i]).core;
    if (!_letters.hasMatch(core)) continue;
    if (before.length == words.length && !known.contains(core)) {
      // A name that two readings saw: "Kuder", not "Cuder".
      final agreed = _Word(before[i]).core;
      if (agreed != core &&
          first.contains(agreed) &&
          secondCores.contains(agreed)) {
        words[i] = before[i];
        continue;
      }
    }
    if (other.length == words.length) {
      // "tip" and "tıp" against "up".
      final option = _Word(other[i]).core;
      if (known.contains(option) &&
          sure.contains(option) &&
          firstPlain.contains(_plain(option)) &&
          !firstPlain.contains(_plain(core))) {
        words[i] = other[i];
      }
    }
  }
  return words.join(' ');
}

/// Removes what pencil lines under and beside the words are read as. A web or
/// file address keeps such marks, and so does a line to write on.
String _withoutPencil(String line) => line
    .split(' ')
    .map(
      (word) => _address.hasMatch(word) || _blank.hasMatch(word)
          ? word
          : word.replaceAll(_pencil, ''),
    )
    .where((word) => word.isNotEmpty)
    .join(' ');

final _pencil = RegExp(r'^[_\\|~¬]+|[_\\|~¬]+$');
final _blank = RegExp(r'__|\.\.\.');
final _address = RegExp(r'[@/:]|\w[_\\]\w');

/// Whether the second reading ran the word at [i] together with its neighbour.
bool _isJoined(List<String> first, int i, String second) {
  String core(String word) => _plain(_Word(word).core);
  final mine = core(first[i]), other = core(second);
  final difference = _difference(mine, other);
  return (i > 0 &&
          _difference(core(first[i - 1]) + mine, other) < difference) ||
      (i + 1 < first.length &&
          _difference(mine + core(first[i + 1]), other) < difference);
}

/// Whether [text] has a word that is probably misread.
bool hasUnknownWord(String text, TurkishWords known) => text.split(' ').any((
  part,
) {
  final core = _Word(part).core;
  return core.length >= 4 && _letters.hasMatch(core) && !known.contains(core);
});

/// Whether [merged] took a word from [second] that was read without certainty
/// and that is not what the first reading, [line], saw.
bool hasUnsureWord(String line, List<ReadWord> second, String merged) {
  final first = {for (final word in line.split(' ')) _plain(_Word(word).core)};
  final used = {for (final word in merged.split(' ')) _Word(word).core};
  return second.any((word) {
    final core = _Word(word.text).core;
    return word.confidence < 80 &&
        _letters.hasMatch(core) &&
        used.contains(core) &&
        !first.contains(_plain(core));
  });
}

/// The words to use where the readings divide the text differently, or null
/// when they do not belong together.
List<String>? _regroup(
  List<String> first,
  List<ReadWord> second,
  String? next,
  TurkishWords known,
) {
  final mine = [for (final word in first) _Word(word)];
  final other = [for (final word in second) _Word(word.text)];
  final confidence = second.map((word) => word.confidence).reduce(math.min);
  final whole = other.map((word) => word.core).join();
  final before = mine.first.before;
  // A dot in the middle of a sentence that only one reading saw.
  final speck =
      mine.last.after == '.' &&
      other.last.after.isEmpty &&
      confidence >= 90 &&
      next != null &&
      _startsLow.hasMatch(next);
  final after = speck ? '' : mine.last.after;
  // A name whose apostrophe the first reading took for a gap.
  if (mine.length == 2 &&
      second.length == 1 &&
      confidence >= 75 &&
      mine.first.after.isEmpty &&
      mine.last.before.isEmpty &&
      _lowercase.hasMatch(mine.last.core) &&
      _name.hasMatch(whole) &&
      whole.replaceAll(_anyQuote, '') ==
          '${mine.first.core}${mine.last.core}') {
    return ['$before$whole$after'];
  }
  if (mine.skip(1).any((word) => word.before.isNotEmpty) ||
      mine.take(mine.length - 1).any((word) => word.after.isNotEmpty) ||
      !mine.every((word) => _letters.hasMatch(word.core)) ||
      first.any(_brokenRange.hasMatch) ||
      // An empty pair of parentheses that was read as a letter.
      mine.first.core == 'O') {
    return null;
  }
  final joined = mine.map((word) => word.core).join();
  final difference = _difference(_plain(joined), _plain(whole));

  // One of the words is read the same, so the others would be lost, like the
  // initial in "olarak E. K. Strong".
  if (mine.length > 1 &&
      mine.any((word) => _plain(word.core) == _plain(whole))) {
    return null;
  }

  if (second.length == 1 && _innerQuote.hasMatch(whole)) {
    final plain = _plain(whole.replaceAll(_quote, ''));
    return confidence >= 60 && plain == _plain(joined)
        ? ['$before${whole.replaceAll(_quote, '"')}$after']
        : null;
  }
  if (!other.every((word) => _letters.hasMatch(word.core))) return null;

  // Often written as one word, which the list therefore has.
  if (second.length == 2 &&
      confidence >= 85 &&
      difference <= .25 &&
      other.last.core == 'şey') {
    return ['$before${other.first.core}', 'şey$after'];
  }

  // A letter that the second reading cut off: "yargıçlar ı". Of all words, only
  // "o" is that short.
  if (mine.length == 1 &&
      whole == joined &&
      other.any((word) => word.core.length == 1 && word.core != 'o')) {
    return [first.first];
  }

  // Pieces of a word that the first reading has whole.
  if (mine.length == 1 &&
      known.contains(joined) &&
      !_strangeCase.hasMatch(joined)) {
    return [first.first];
  }

  if (known.contains(whole)) {
    // "var mı" is two words, although the list also has "varmı".
    final last = TurkishWords.lowercase(mine.last.core);
    if (mine.length > 1 && _particles.contains(last)) return null;
    final near = confidence >= 85 || !known.contains(mine.first.core)
        ? .35
        : .15;
    return confidence >= 50 && difference <= near
        ? ['$before$whole$after']
        : null;
  }
  // The first reading ran words together, or cut them in the wrong place.
  if (second.length == 2 &&
      confidence >= 60 &&
      difference <= .3 &&
      other.every((word) => known.contains(word.core)) &&
      !mine.every((word) => known.contains(word.core))) {
    return ['$before${other[0].core}', '${other[1].core}$after'];
  }
  return null;
}

/// Short words that are always written apart.
const _particles = {'mı', 'mi', 'mu', 'mü', 'de', 'da', 'ki', 've'};

/// The better reading of one word; [next] is the word after it.
String _better(
  String first,
  ReadWord second,
  String? next,
  TurkishWords known, {
  required bool starts,
  required bool quoteOpen,
}) {
  // "1-7" is often read as "-7" or "l-7".
  if (second.confidence >= 80 &&
      _wholeRange.hasMatch(second.text) &&
      _brokenRange.hasMatch(first)) {
    return second.text.replaceAll('—', '-');
  }
  final word = _Word(first), other = _Word(second.text);
  // The second reading is unsure of the first letter of a line, which a pencil
  // line or the edge of its cut may touch.
  final edge =
      starts &&
      word.core.length >= 6 &&
      word.core.length == other.core.length &&
      word.core.substring(1) == other.core.substring(1) &&
      !known.contains(other.core);
  // A small "ö" can look like a large one.
  final small =
      second.confidence >= 90 &&
      _dotted.hasMatch(word.core) &&
      _startsLow.hasMatch(other.core) &&
      TurkishWords.lowercase(word.core) == other.core;
  // The first reading loses the dot above a large "İ" at the start of a line.
  final large =
      starts &&
      second.confidence >= 90 &&
      word.core.startsWith('i') &&
      other.core == 'İ${word.core.substring(1)}';
  final core = edge
      ? word.core
      : small || large
      ? other.core
      : _betterCore(word.core, other.core, second.confidence, known);
  final same = _difference(_plain(core), _plain(other.core)) <= .35;
  if (!same || !_hasLetter.hasMatch(core)) return first;
  final opens =
      second.confidence >= (quoteOpen ? 60 : 90) &&
      word.before.isEmpty &&
      _quote.hasMatch(other.before);
  final after =
      word.after.isEmpty &&
          other.after == ',' &&
          second.confidence >= 85 &&
          // Elsewhere, a pencil line under the word is more likely.
          next == null
      ? ','
      : second.confidence >= 80 &&
            !_quote.hasMatch(word.after) &&
            word.after.isNotEmpty &&
            word.after == other.after.replaceAll(_quote, '')
      ? other.after.replaceAll(_quote, '"')
      : _betterEnd(word.after, other.after, next);
  return '${opens ? '"' : word.before}$core$after';
}

final _name = RegExp(r"^\p{Lu}[\p{L}-]+['’]\p{Ll}{1,4}$", unicode: true);
final _dotted = RegExp(r'^[ÖÜ]\p{Ll}', unicode: true);
final _wholeRange = RegExp(r'^\d{1,2}[-–—]\d{1,2}$');
final _brokenRange = RegExp(r'^[lIıJ1]?[-–—][\dJlI]{0,2}$');

String _betterCore(
  String first,
  String second,
  double confidence,
  TurkishWords known,
) {
  // A closing quotation mark before a suffix, as in "Test"e.
  if (confidence >= 60 &&
      _innerQuote.hasMatch(second) &&
      second.replaceAll(_quote, '') == first.replaceAll(_anyQuote, '')) {
    return second.replaceAll(_quote, '"');
  }
  // The other way round: only the first reading saw the mark.
  if (_innerMark.hasMatch(first) && first.replaceAll(_anyQuote, '') == second) {
    return first.replaceAll('"\'', '"');
  }
  if (!_letters.hasMatch(second) || !_hasLetter.hasMatch(first)) return first;
  // Two words with some mark between them. The other reading has only one.
  if (!_letters.hasMatch(first) && first.length > second.length + 3) {
    return first;
  }
  if (_digit.hasMatch(first)) {
    // "1srar" and "olanakS1Z": digits that look like letters, inside a word.
    final spelled = _spelled(first);
    return confidence >= 80 &&
            _letters.hasMatch(spelled) &&
            RegExp(r'\p{L}{2}', unicode: true).hasMatch(first) &&
            _difference(_plain(spelled), _plain(second)) <= .15 &&
            known.contains(second)
        ? second
        : first;
  }
  if (first.contains('.')) return first;
  if (!known.contains(second)) {
    final name = _withForeign(first, second);
    if (name != null) return name;
  }
  // The second half of a broken word. No Turkish word begins with "ğ", so the
  // second reading takes it for a "g".
  if (first.startsWith('ğ') && second == 'g${first.substring(1)}') return first;
  if (TurkishWords.lowercase(first) == TurkishWords.lowercase(second)) {
    return _strangeCase.hasMatch(first) ? second : first;
  }

  final difference = _difference(_plain(first), _plain(second));
  final wasWord = known.contains(first), isWord = known.contains(second);
  if (isWord && !wasWord) {
    return difference <= (confidence >= 80 ? .5 : .35) ? second : first;
  }
  if (wasWord && !isWord) {
    // A thin last letter fades: "genelkurmay" for "genelkurmayı".
    return confidence >= 90 &&
            second.length == first.length + 1 &&
            second.startsWith(first) &&
            _vowelEnd.hasMatch(second) &&
            _isWord(second, known)
        ? second
        : first;
  }
  if (wasWord) {
    // Letters at the edge of a line are easily cut off.
    if (first.length > second.length && first.contains(second)) return first;
    // Small print turns "rn" into "m", hardly ever the other way round.
    if (first.replaceAll('rn', 'm') == second) return first;
    if (second.replaceAll('rn', 'm') == first) return second;
    // The first reading often drops the marks of ş, ğ or ı.
    final addsMarks = difference == 0 && _marks(second) > _marks(first);
    return difference <= .5 && confidence >= (addsMarks ? 70 : 90)
        ? second
        : first;
  }
  // Letters at the edge of a line are easily cut off.
  if (first.contains(second)) return first;
  // Of names, only the marks are often wrong: "Clam'in" for "Clam'ın".
  final enough = difference == 0 && _marks(second) > _marks(first) ? 60 : 80;
  return difference <= .35 && confidence >= enough ? second : first;
}

/// The [second] reading of a name with the letters that it does not know, but
/// the first one saw: "Picquart", "Morès". Null when there are none, or when
/// the readings differ elsewhere too.
String? _withForeign(String first, String second) {
  if (first.length != second.length || !_unknownLetter.hasMatch(first)) {
    return null;
  }
  final out = StringBuffer();
  for (var i = 0; i < first.length; i++) {
    if (_unknownLetter.hasMatch(first[i])) {
      out.write(first[i]);
    } else if (_plain(first[i]) == _plain(second[i])) {
      out.write(second[i]);
    } else {
      return null;
    }
  }
  return out.toString();
}

final _vowelEnd = RegExp(r'[ıiuü]$');

final _unknownLetter = RegExp('[qàáäèéêëîïôœùûßæøå]', caseSensitive: false);

final _digit = RegExp(r'\d');

/// [word] with letters for the digits that look like them.
String _spelled(String word) =>
    word.replaceAll('1', 'ı').replaceAll('0', 'o').replaceAll('5', 's');

/// Closes the gap that is sometimes seen in names, as in "Ankara' nın".
String joinSuffixes(String line) =>
    line.replaceAllMapped(_looseSuffix, (match) => '${match[1]}${match[2]}');

final _looseSuffix = RegExp(
  '(?<![\\p{L}"“”„\'’])(\\p{Lu}\\p{L}+[\'’]) '
  '(n?[ıiuü]n|[ny]?[ıiuüae]|[dt][ea]n?|n[dt][ea]n?|y?l[ea])'
  '(?![\\p{L}\'’])',
  unicode: true,
);

/// A word that a printed line broke in two, or null when [end] and [start] do
/// not belong together. Both hold what the readings saw, the preferred one
/// first: [end] the last words of one line, [start] the first words of the next.
///
/// Half a word says little by itself. Only together do they show which reading
/// was right, and whether a mark at the end of the line was a hyphen.
String? joinBroken(List<String> end, List<String> start, TurkishWords known) {
  if (end.isEmpty || start.isEmpty) return null;
  final goesOn = start.any(_startsLow.hasMatch);
  // No sentence ends before a small letter, so such a full stop is a hyphen or
  // a comma.
  final stop = end.first.endsWith('.') && _startsLow.hasMatch(start.first);
  final hyphen = end.any(_hyphen.hasMatch);
  final firsts = [for (final word in end) _Word(word)];
  final seconds = [for (final word in start) _Word(word)];
  if (!goesOn || (stop && _particles.contains(seconds.first.core))) return null;
  final before = firsts.first.before, after = seconds.first.after;
  bool like(_Word a, _Word b) =>
      identical(a, b) || _difference(_plain(a.core), _plain(b.core)) <= .5;
  final pairs = [
    for (final a in firsts)
      if (like(a, firsts.first) && _letters.hasMatch(a.core))
        for (final b in seconds)
          if (like(b, seconds.first) && _letters.hasMatch(b.core))
            (a.core, TurkishWords.lowercase(b.core)),
  ];
  for (final exists in [
    known.contains,
    (String word) => _isWord(word, known),
  ]) {
    for (final (a, b) in pairs) {
      if (!exists('$a$b')) continue;
      // Without a mark, two words that exist are more likely two words.
      if (hyphen ||
          stop ||
          ('$a$b'.length >= 6 && !(known.contains(a) && known.contains(b)))) {
        return '$before${_softG('$a$b', known)}$after';
      }
    }
  }
  if (!hyphen) return null;
  // At the start of a line, an "l" gets lost and "rı" is read as an "n".
  for (final (a, b) in pairs) {
    if (a.endsWith('yor') && b.startsWith('ar')) return '$before${a}l$b$after';
    if (!b.startsWith('n')) continue;
    final whole = '${a}rı${b.substring(1)}';
    if (known.contains(whole)) return '$before$whole$after';
  }
  final second = seconds.firstWhere(
    (word) => _startsLow.hasMatch(word.core) && like(word, seconds.first),
    orElse: () => seconds.first,
  );
  if (!_startsLow.hasMatch(second.core)) return null;
  final word = '${firsts.first.core}${second.core}';
  return '$before${_oneLetter(word, known) ?? word}$after';
}

/// "olduğunu" for "oldugunu", which the list has as well.
String _softG(String word, TurkishWords known) {
  final soft = word.replaceFirstMapped(
    _hardG,
    (match) => '${match[1]}ğ${match[2]}',
  );
  return known.contains(soft) ? soft : word;
}

final _hardG = RegExp('([dt][ıiuü])g([ıiuü])');

/// A suffix cannot be without a vowel: "Avrupa'y1".
final _oneAsVowel = RegExp(
  "(?<=\\p{Ll}['’][ynsdtl])1(?=[.,;:!?]?\$)",
  unicode: true,
);

/// An "n" right after a name that ends with a consonant.
final _bareGenitive = RegExp(
  "^(?!Rock)((?:\\p{Lu}\\p{Ll}*)([aıeiouöüâîû])[bcçdfgğhjklmnprsştvyz]{1,2})['’]n"
  r'([.,;:!?]*)$',
  unicode: true,
);

/// Whether the list has [word], or has it without its last suffix.
bool _isWord(String word, TurkishWords known) {
  final text = TurkishWords.lowercase(word);
  final suffix = _suffix.firstMatch(text);
  if (known.contains(text)) return true;
  if (suffix == null) return false;
  for (var cut = suffix.start; cut < text.length; cut++) {
    if (cut >= 5 &&
        _wholeSuffix.hasMatch(text.substring(cut)) &&
        known.contains(text.substring(0, cut))) {
      return true;
    }
  }
  return false;
}

const _endings =
    '(?:[ny]?[ıiuüae]|n?[ıiuü]n|n?[dt][ae]n?|y?l[ae]|[dt][ıiuü]r|l[ae]r)';
final _suffix = RegExp('$_endings\$');
final _wholeSuffix = RegExp('^$_endings\$');

/// The words before the first word of [line] that only [second], a reading of
/// the line from the margin on, has seen.
///
/// The first reading sometimes passes over a short word at the start.
List<String> missedStart(String line, List<ReadWord> second) {
  final first = _plain(_Word(line.split(' ').first).core);
  if (first.length < 3) return const [];
  for (var i = 0; i < math.min(3, second.length); i++) {
    if (_difference(_plain(_Word(second[i].text).core), first) > .35) continue;
    final missed = second.take(i);
    // A pencil line can cut a word in two, and its start was not missed.
    if (missed.any((word) {
      final part = _plain(_Word(word.text).core);
      return part.length > 2 && first.startsWith(part);
    })) {
      return const [];
    }
    return missed.every(
          (word) => word.confidence >= 50 && _missed.hasMatch(word.text),
        )
        ? [for (final word in missed) word.text]
        : const [];
  }
  return const [];
}

/// [line] with the words after its last one that only [second], a reading of
/// the line up to the margin, has seen; null when there are none.
///
/// The first reading sometimes passes over a short word or suffix at the end.
String? withMissedEnd(String line, List<ReadWord> second, TurkishWords known) {
  final words = line.split(' ');
  final last = _Word(words.last), core = _plain(last.core);
  if (core.length < 3 || second.isEmpty) return null;
  // "Gonse'" for "Gonse'un"
  final cut = _lostSuffix.firstMatch(words.last);
  if (cut != null) {
    final whole = second.last;
    final parts = _suffixed.firstMatch(whole.text);
    if (parts == null ||
        whole.confidence < 50 ||
        _plain(parts[1]!) != _plain(cut[1]!)) {
      return null;
    }
    words.last = '${words.last}${parts[2]}';
    return words.join(' ');
  }
  final from = math.max(0, second.length - 3);
  for (var i = second.length - 1; i >= from; i--) {
    if (_difference(_plain(_Word(second[i].text).core), core) > .35) continue;
    final missed = second.skip(i + 1);
    if (missed.isEmpty ||
        !missed.every((word) {
          if (word.confidence < 60) return false;
          if (_hyphen.hasMatch(word.text)) return _broken.hasMatch(word.text);
          return word.text.length > 1 &&
              _missed.hasMatch(word.text) &&
              _isWord(_Word(word.text).core, known);
        })) {
      return null;
    }
    return [line, for (final word in missed) word.text].join(' ');
  }
  return null;
}

final _lostSuffix = RegExp(r"^(\p{L}{3,})['’]$", unicode: true);
final _suffixed = RegExp(
  r"^(\p{L}{3,})['’](\p{Ll}{1,5}[-.,;:!?]?)$",
  unicode: true,
);

/// The start of a word that goes on in the next line.
final _broken = RegExp(r'^\p{L}{2,8}-$', unicode: true);

final _missed = RegExp(r'^\p{L}{1,8}[.,;:!?]?$', unicode: true);

final _hyphen = RegExp(r'\p{L}[-\u00AD\u2010]$', unicode: true);
final _startsLow = RegExp(r'^\p{Ll}', unicode: true);

/// The only word that [word] can be when one letter was misread as one that
/// looks like it, or null.
String? _oneLetter(String word, TurkishWords known) {
  if (word.length < 6 || !_letters.hasMatch(word) || known.contains(word)) {
    return null;
  }
  final fits = {
    for (var i = 1; i < word.length; i++)
      for (final other in _alike[word[i]]?.split('') ?? const <String>[])
        if ('${word.substring(0, i)}$other${word.substring(i + 1)}'
            case final fixed when known.contains(fixed))
          fixed,
  };
  return fits.length == 1 ? fits.single : null;
}

const _alike = {
  'c': 'ç', 'ç': 'c', 'g': 'ğ', 'ğ': 'g', 'i': 'ı', 'ı': 'i', 'n': 'm', //
  'm': 'n', 'o': 'ö', 'ö': 'o', 's': 'ş', 'ş': 's', 'u': 'ü', 'ü': 'u',
};

/// Changes the full stop at the end of a line to a comma when the next line,
/// which starts with [next], goes on with the sentence.
String endOfLine(String line, String next, TurkishWords known) {
  final last = line.split(' ').last;
  final fixed = _comma(last, next, known);
  return '${line.substring(0, line.length - last.length)}$fixed';
}

/// The punctuation after a word. The tail of a comma fades easily, so the
/// readings may disagree; then the next word decides.
String _betterEnd(String first, String second, String? next) {
  if (first == second || !_stop.hasMatch(first) || !_stop.hasMatch(second)) {
    return first;
  }
  final goesOn = next != null && _goesOn.hasMatch(next);
  final both = {first, second};
  if (both.contains(',') && both.contains('.')) {
    return goesOn ? ',' : (next == null ? first : '.');
  }
  if (both.contains(';') && both.contains(':')) return goesOn ? ';' : first;
  if (both.contains('.') && !goesOn) return '.';
  return first;
}

final _stop = RegExp(r'^[.,;:]$');
final _goesOn = RegExp(r'^[\p{Ll}\d]', unicode: true);
final _hasLetter = RegExp(r'\p{L}', unicode: true);
final _strangeCase = RegExp(r'\p{Ll}\p{Lu}|\p{Lu}I\p{Ll}', unicode: true);
final _innerMark = RegExp('\\p{L}["“”„\'’]+\\p{L}', unicode: true);
final _anyQuote = RegExp('["“”„\'’]');

/// Corrections that need no second reading.
String _correct(List<String> words, TurkishWords known) {
  final out = [
    for (final word in words)
      _splitM(_restoreA(_restoreLetters(word, known), known), known),
  ];
  // "gelsey diniz": a gap within a word. One half at least is no word itself.
  for (var i = 0; i + 1 < out.length; i++) {
    final start = _Word(out[i]), end = _Word(out[i + 1]);
    // "koy abilirdi": this suffix is never a word by itself.
    if (start.after.isEmpty &&
        end.before.isEmpty &&
        _able.hasMatch(end.core) &&
        !known.contains(end.core) &&
        (_isWord(start.core, known) ||
            _isWord('${start.core}${end.core}', known))) {
      out[i] = '${start.before}${start.core}${end.core}${end.after}';
      out.removeAt(i + 1);
      continue;
    }
    if (start.after.isNotEmpty ||
        end.before.isNotEmpty ||
        start.core.length < 4 ||
        end.core.length < 2 ||
        _particles.contains(end.core) ||
        !_letters.hasMatch(start.core) ||
        !_lowercase.hasMatch(end.core) ||
        _isWord(start.core, known) ||
        !(_isWord('${start.core}${end.core}', known) ||
            (_wished.hasMatch(start.core) && _ending.hasMatch(end.core)))) {
      continue;
    }
    out[i] = '${start.before}${start.core}${end.core}${end.after}';
    out.removeAt(i + 1);
  }
  for (var i = 0; i + 1 < out.length; i++) {
    out[i] = _comma(out[i], out[i + 1], known);
  }
  return out.join(' ');
}

final _able = RegExp(
  r'^[ae]bil(?:[ei]|di|se|me|sin|ir|ec)\p{Ll}*$',
  unicode: true,
);

/// Verb forms such as "gelseydiniz" are not in the list.
final _wished = RegExp(r's[ea]y$');
final _ending = RegExp(r'^d[ıi](?:n[ıi]z|[mnk]|l[ae]r)?$');

/// Where a sentence begins right after another one, perhaps with quotation
/// marks in between: `isterdiniz?","Tekrar`. Taken for one word, half of it
/// would be lost.
final _noSpace = RegExp(
  '(\\p{Ll}{2}[?!]["”]?[,.]?)(["“„]?\\p{Lu}\\p{L})',
  unicode: true,
);

/// A pencil line between two words: "ölçme_araçlarıdır".
final _glued = RegExp(
  r'(?<!\S)(\p{L}{3,})_(\p{L}{3,})(?=[.,;:]?(?:\s|$))',
  unicode: true,
);

/// "özelliğil-5" for "özelliği 1-5".
final _gluedRange = RegExp(
  r'(\p{Ll}{4})[lI1]([-–]\d{1,2})(?!\S)',
  unicode: true,
);

/// Corrects letters that cannot be right in Turkish. Every change must lead to
/// one single word that exists; everything else stays as it was read.
String _restoreLetters(String text, TurkishWords known) {
  if (text == 'Örneğin.') return 'Örneğin,';
  if (text.endsWith(',.')) text = text.substring(0, text.length - 1);
  text = text.replaceFirst(_oneAsVowel, 'ı');
  // "Clam'n" for "Clam'ın"
  final bare = _bareGenitive.firstMatch(text);
  if (bare != null) {
    final vowel = switch (TurkishWords.lowercase(bare[2]!)) {
      'a' || 'ı' || 'â' => 'ı',
      'o' || 'u' || 'û' => 'u',
      'ö' || 'ü' => 'ü',
      _ => 'i',
    };
    return "${bare[1]}'${vowel}n${bare[3]}";
  }
  // The list has it, but in Turkish it is a "yeni" with a faded tail.
  if (text == 'veni') return 'yeni';
  if (text == 'ye') return 've';
  if (_largeI.hasMatch(text)) {
    // "kIsımlara"
    final small = text.replaceAll(_largeI, 'ı');
    if (_isWord(_Word(small).core, known)) return small;
  }
  final range = _range.firstMatch(text);
  if (range != null) return '${range[1]}1${range[2]}';
  final word = _Word(text);
  final core = word.core;
  if (core.length < 4 || !_letters.hasMatch(core) || _isWord(core, known)) {
    return text;
  }
  String? only(Iterable<String> words) {
    final fits = words.where((word) => _isWord(word, known)).toSet();
    return fits.length == 1 ? fits.single : null;
  }

  final fixed =
      // Letters that Turkish does not have, as in "dežişen".
      (core.contains(_strange)
          ? only([
              for (final soft in ['ğ', 'z'])
                core
                    .replaceAll('ž', soft)
                    .split('')
                    .map((letter) => _foreign[letter] ?? letter)
                    .join(),
            ])
          : null) ??
      // The bar of an "e" fades, and then no vowel is left: "Tckrar".
      only([
        for (final match in _barelessE.allMatches(core))
          core.replaceRange(match.start, match.start + 1, 'e'),
      ]) ??
      // The tail of a "y" fades.
      (core.startsWith('v') ? only(['y${core.substring(1)}']) : null) ??
      // Marks that break the harmony of the vowels, as in "sörülabilir".
      (core.length >= 6 && _mixesVowels(core) ? only(_vowelMarks(core)) : null);
  return fixed == null ? text : '${word.before}$fixed${word.after}';
}

final _largeI = RegExp(r'(?<=\p{Ll})I(?=\p{Ll})', unicode: true);

/// A one that was read as a letter, as in "l-5".
final _range = RegExp(r'^([("]?)[lIı]([-–]\d{1,2}[).,;"]*)$');
final _strange = RegExp('[ž${_foreign.keys.join()}]');
final _barelessE = RegExp(
  '(?<=[bcçdfgğhjklmnprsştvyz])c(?=[bcçdfgğhjklmnprsştvyz])',
  caseSensitive: false,
);

/// Whether [word] has vowels of the front and of the back of the mouth.
bool _mixesVowels(String word) {
  final text = TurkishWords.lowercase(word);
  return text.contains(RegExp('[aıou]')) && text.contains(RegExp('[eiöü]'));
}

/// [word] with every possible choice of dots on its vowels.
Iterable<String> _vowelMarks(String word) {
  const other = {
    'ı': 'i', 'i': 'ı', 'o': 'ö', 'ö': 'o', 'u': 'ü', 'ü': 'u', //
  };
  var words = [''];
  for (final letter in word.split('')) {
    final twin = other[letter];
    if (words.length > 256) return const [];
    words = [
      for (final start in words) ...[
        '$start$letter',
        if (twin != null) '$start$twin',
      ],
    ];
  }
  return words;
}

/// In a smudged print "a" looks like "u". A Turkish word has no "u" after "a"
/// or "ı", so this changes only words that do not exist.
String _restoreA(String text, TurkishWords known) {
  final word = _Word(text);
  final core = word.core;
  if (core.length < 7 || !_lowercase.hasMatch(core) || known.contains(core)) {
    return text;
  }
  // "altındaki" can be read as "alundaki", and "alandaki" is a word as well, so
  // that one stays as it is.
  final fits = [
    for (final match in _misplacedU.allMatches(core))
      for (final letters in ['a', 'ı', 'tı', 'lı'])
        if ('${core.substring(0, match.end - 1)}$letters'
                '${core.substring(match.end)}'
            case final fixed when known.contains(fixed))
          fixed,
  ];
  return fits.length == 1 ? '${word.before}${fits.single}${word.after}' : text;
}

final _misplacedU = RegExp('[aı][^aıoueiöü]+u');

/// Words that no comma or full stop stands before.
const _clinging = {'da', 'de', 'mı', 'mi', 'mu', 'mü'};
final _specks = RegExp(r'^[.,]{1,2}$');

/// A comma whose tail faded looks like a full stop, but no sentence starts with
/// a small letter.
String _comma(String text, String next, TurkishWords known) {
  final word = _Word(text), following = _Word(next);
  if (_specks.hasMatch(word.after) &&
      following.before.isEmpty &&
      _clinging.contains(following.core) &&
      word.core.length >= 4 &&
      known.contains(word.core)) {
    return '${word.before}${word.core}';
  }
  final ends =
      word.after == '.' &&
      word.core.length >= 4 &&
      known.contains(word.core) &&
      !_abbreviations.contains(TurkishWords.lowercase(word.core));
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
  r'^(\d{1,3})(?!\d)([.)]?) ?(?:\( ?[0O]? ?\)|\( ?[0O]? ?(?!.*\))|[0O] ?\)?) ?(?=\p{Lu}\p{L})',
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

final _quote = RegExp('["“”„]');
final _innerQuote = RegExp('^\\p{L}+["“”„]\\p{L}+\$', unicode: true);

const _marked = {'ç': 'c', 'ğ': 'g', 'ı': 'i', 'ö': 'o', 'ş': 's', 'ü': 'u'};

/// Marks that Turkish does not have, but the first reading sometimes sees.
const _foreign = {'í': 'i', 'ì': 'i', 'ú': 'u', 'ũ': 'u', 'ã': 'a', 'ñ': 'n'};

int _marks(String word) =>
    TurkishWords.lowercase(word).split('').where(_marked.containsKey).length;

String _plain(String word) =>
    TurkishWords.lowercase(word)
        .split('')
        .map((letter) => _marked[letter] ?? _foreign[letter] ?? letter)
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
