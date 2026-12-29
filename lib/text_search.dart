import 'document_store.dart';

/// Where a search found something in the text of a document.
///
/// [page] counts from zero and is null when it is not known. [marks] are the
/// places of the found words in [snippet].
typedef TextHit = ({
  int? page,
  String snippet,
  List<({int start, int end})> marks,
});

/// The words of a search. A document fits when it has all of them, wherever.
List<String> searchWords(String query) => [
  for (final word in searchKey(query).split(RegExp(r'\s+')))
    if (word.isNotEmpty) word,
];

/// Whether [name] and [pages] together have all [words].
bool hasWords(List<String> words, String name, List<String> pages) {
  final texts = [searchKey(name), for (final page in pages) searchKey(page)];
  return words.every((word) => texts.any((text) => text.contains(word)));
}

/// The page that has most of [words], with some of the text around them. Null
/// when none of them is in the text.
TextHit? findInText(List<String> words, List<String> pages) {
  var best = -1, bestCount = 0;
  for (final (index, page) in pages.indexed) {
    final text = searchKey(page);
    final count = words.where(text.contains).length;
    if (count > bestCount) {
      best = index;
      bestCount = count;
    }
  }
  if (best < 0) return null;

  const before = 24, length = 110;
  final page = pages[best], key = searchKey(page);
  final first = words
      .map(key.indexOf)
      .where((place) => place >= 0)
      .reduce((a, b) => a < b ? a : b);
  var start = 0;
  if (first > before) {
    // From the start of a word.
    final space = page.indexOf(RegExp(r'\s'), first - before);
    start = space >= 0 && space < first ? space + 1 : first;
  }
  final end = start + length < page.length ? start + length : page.length;
  final cutBefore = start > 0 ? '…' : '';
  final snippet =
      cutBefore +
      page.substring(start, end).replaceAll(RegExp(r'\s'), ' ') +
      (end < page.length ? '…' : '');
  final shown = searchKey(snippet);
  final marks = <({int start, int end})>[];
  for (final word in words) {
    for (
      var at = shown.indexOf(word);
      at >= 0;
      at = shown.indexOf(word, at + word.length)
    ) {
      marks.add((start: at, end: at + word.length));
    }
  }
  marks.sort((a, b) => a.start.compareTo(b.start));
  final apart = <({int start, int end})>[];
  for (final mark in marks) {
    if (apart.isEmpty || mark.start >= apart.last.end) apart.add(mark);
  }
  return (page: best, snippet: snippet, marks: apart);
}
