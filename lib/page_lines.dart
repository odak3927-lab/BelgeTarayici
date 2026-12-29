/// One read line and where it stands on the page image, in pixels.
class PageLine {
  const PageLine(
    this.text,
    this.left,
    this.top,
    this.right,
    this.bottom, [
    this.words = const [],
  ]);

  /// Reads what [toJson] made.
  factory PageLine.fromJson(List<Object?> json) {
    final numbers = [for (final n in json.skip(1)) (n! as num).toDouble()];
    return PageLine(
      json.first! as String,
      numbers[0],
      numbers[1],
      numbers[2],
      numbers[3],
      [
        for (var i = 4; i + 1 < numbers.length; i += 2)
          (left: numbers[i], right: numbers[i + 1]),
      ],
    );
  }

  final String text;
  final double left;
  final double top;
  final double right;
  final double bottom;

  /// Where each word stands, or nothing when only the line's place is known.
  final List<({double left, double right})> words;

  List<Object> toJson() => [
    text,
    left.round(),
    top.round(),
    right.round(),
    bottom.round(),
    for (final word in words) ...[word.left.round(), word.right.round()],
  ];
}
