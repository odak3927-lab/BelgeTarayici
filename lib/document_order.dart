import 'document_store.dart';

/// The orders in which the user can have the documents listed.
enum DocumentOrder {
  newest('En yeni önce'),
  oldest('En eski önce'),
  name('Ada göre (A-Z)'),
  nameReversed('Ada göre (Z-A)');

  const DocumentOrder(this.label);

  final String label;
}

/// How the list of documents looks. The app remembers it.
typedef ListLook = ({DocumentOrder order, bool grid});

const defaultLook = (order: DocumentOrder.newest, grid: false);

/// Sorts [documents] in place.
void sortDocuments(List<ScannedDocument> documents, DocumentOrder order) {
  int newestFirst(ScannedDocument a, ScannedDocument b) {
    final byTime = b.createdAt.compareTo(a.createdAt);
    return byTime != 0 ? byTime : a.directory.path.compareTo(b.directory.path);
  }

  final keys = {
    if (order == DocumentOrder.name || order == DocumentOrder.nameReversed)
      for (final document in documents) document: nameKey(document.name),
  };
  int byName(ScannedDocument a, ScannedDocument b) =>
      keys[a]!.compareTo(keys[b]!);

  documents.sort((a, b) {
    final first = switch (order) {
      DocumentOrder.newest => 0,
      DocumentOrder.oldest => a.createdAt.compareTo(b.createdAt),
      DocumentOrder.name => byName(a, b),
      DocumentOrder.nameReversed => byName(b, a),
    };
    return first != 0 ? first : newestFirst(a, b);
  });
}

const _alphabet = 'abcçdefgğhıijklmnoöpqrsştuüvwxyz';
const _variants = {
  'I': 'ı', 'İ': 'i', 'Â': 'a', 'â': 'a', //
  'Î': 'i', 'î': 'i', 'Û': 'u', 'û': 'u',
};
final _date = RegExp(r'(\d\d)\.(\d\d)\.(\d{4})');
final _number = RegExp(r'\d+');

/// Text that compares as people expect of names: in the order of the Turkish
/// alphabet, "Ders 2" before "Ders 10", and dates by year, month and day.
String nameKey(String name) {
  final text = name
      .trim()
      .replaceAllMapped(_date, (date) => '${date[3]}.${date[2]}.${date[1]}')
      .replaceAllMapped(_number, (number) => number[0]!.padLeft(20, '0'));
  final key = StringBuffer();
  for (final unit in text.codeUnits) {
    final char = String.fromCharCode(unit);
    final letter = _variants[char] ?? char.toLowerCase();
    final place = _alphabet.indexOf(letter);
    // Letters come after digits and signs.
    key.write(place < 0 ? letter : String.fromCharCode(0xE000 + place));
  }
  return key.toString();
}
