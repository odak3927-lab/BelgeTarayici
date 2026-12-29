import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import 'page_lines.dart';
import 'text_layout.dart';
import 'text_merge.dart';
import 'turkish_words.dart';

/// The text of a page, as a whole and line by line. [problem] tells why the
/// Turkish correction did not run.
typedef PageText = ({String text, List<PageLine> lines, String? problem});

/// Reads the text of one page image.
typedef ReadPageFunction = Future<PageText> Function(String imagePath);

const _tesseract = MethodChannel('belge_tarayici/ocr');

Future<TurkishWords>? _known;

/// Google's recogniser finds the lines, also in difficult layouts, but often
/// misreads faded Turkish letters. Tesseract, which knows Turkish words, then
/// reads every line again and corrects it. Both run on the phone.
Future<PageText> readPageOnPhone(String imagePath) {
  // One page at a time: they share the readers, and those the memory.
  final page = _last.then((_) => _readAlone(imagePath));
  _last = page.then<void>((_) {}, onError: (_) {});
  return page;
}

Future<void> _last = Future.value();

Future<PageText> _readAlone(String imagePath) async {
  // Tesseract gets ready while Google's recogniser is at work.
  unawaited(_tell('open', {'image': imagePath}));
  try {
    return await _readPage(imagePath);
  } finally {
    unawaited(_tell('close', null));
  }
}

/// For calls whose failure shows later, when the lines are read.
Future<void> _tell(String method, Object? arguments) async {
  try {
    await _tesseract.invokeMethod<void>(method, arguments);
  } catch (error) {
    debugPrint('Tesseract, $method: $error');
  }
}

Future<PageText> _readPage(String imagePath) async {
  final recognizer = TextRecognizer();
  final RecognizedText result;
  try {
    result = await recognizer.processImage(InputImage.fromFilePath(imagePath));
  } finally {
    await recognizer.close();
  }
  final lines = [for (final block in result.blocks) ...block.lines];
  final (words: second, :problem) = await _readAgain(imagePath, lines);
  final known = await (_known ??= TurkishWords.load());
  final texts = [
    for (final (index, line) in lines.indexed)
      mergeReadings(line.text, second[index], known),
  ];
  // The first and the last word of every line, as each reading saw it.
  final starts = [
    for (final line in lines) [line.text.split(' ').first],
  ];
  final ends = [
    for (final line in lines) [line.text.split(' ').last],
  ];
  void note(int index, List<ReadWord> words) {
    if (words.isEmpty) return;
    starts[index].add(words.first.text);
    ends[index].add(words.last.text);
  }

  for (final (index, words) in second.indexed) {
    note(index, words);
  }
  if (problem == null) {
    // Another look at the lines that still have words that do not exist.
    final unclear = [
      for (final (index, text) in texts.indexed)
        if (second[index].isEmpty ||
            hasUnknownWord(text, known) ||
            hasUnsureWord(lines[index].text, second[index], text))
          index,
    ];
    final (words: third, problem: _) = await _readAgain(imagePath, [
      for (final index in unclear) lines[index],
    ], tight: true);
    for (final (position, index) in unclear.indexed) {
      texts[index] = mergeThird(
        lines[index].text,
        second[index],
        texts[index],
        third[position],
        known,
      );
      note(index, third[position]);
    }
  }
  final lefts = [for (final line in lines) line.boundingBox.left];
  if (problem == null) {
    // The first reading passes over a short word now and then.
    final margins = [for (final line in lines) _marginOf(line, lines)];
    var late = [
      for (final (index, margin) in margins.indexed)
        if (margin != null) index,
    ];
    // Where one cut of a line gives nothing at all, the other often does.
    for (final tight in [false, true]) {
      final (words: whole, problem: _) = await _readAgain(
        imagePath,
        [for (final index in late) lines[index]],
        tight: tight,
        lefts: [for (final index in late) margins[index]!],
      );
      for (final (position, index) in late.indexed) {
        final missed = missedStart(texts[index], whole[position]);
        if (missed.isEmpty) continue;
        texts[index] = '${missed.join(' ')} ${texts[index]}';
        starts[index] = [missed.first];
        lefts[index] = margins[index]!;
      }
      late = [
        for (final (position, index) in late.indexed)
          if (whole[position].isEmpty) index,
      ];
    }
  }
  final rights = [for (final line in lines) line.boundingBox.right];
  if (problem == null) {
    // It passes over the end of a line as well.
    final margins = [for (final line in lines) _rightMarginOf(line, lines)];
    var early = [
      for (final (index, margin) in margins.indexed)
        if (margin != null) index,
    ];
    for (final tight in [false, true]) {
      final (words: whole, problem: _) = await _readAgain(
        imagePath,
        [for (final index in early) lines[index]],
        tight: tight,
        rights: [for (final index in early) margins[index]!],
      );
      for (final (position, index) in early.indexed) {
        final longer = withMissedEnd(texts[index], whole[position], known);
        if (longer == null) continue;
        texts[index] = longer;
        ends[index] = [longer.split(' ').last];
        rights[index] = margins[index]!;
      }
      early = [
        for (final (position, index) in early.indexed)
          if (whole[position].isEmpty) index,
      ];
    }
  }
  final text = layoutText([
    for (final (index, line) in lines.indexed)
      OcrLine(
        texts[index],
        lefts[index],
        line.boundingBox.top,
        rights[index],
        line.boundingBox.bottom,
        starts: starts[index],
        ends: ends[index],
      ),
  ], known: known);
  return (
    text: repairQuestions(text),
    lines: [
      for (final (index, line) in lines.indexed)
        if (texts[index].trim().isNotEmpty)
          PageLine(
            texts[index].trim(),
            lefts[index],
            line.boundingBox.top,
            rights[index],
            line.boundingBox.bottom,
            _wordPlaces(line, texts[index].trim(), lefts[index], rights[index]),
          ),
    ],
    problem: problem,
  );
}

/// Google's places of the words, if [text] still has the same words.
List<({double left, double right})> _wordPlaces(
  TextLine line,
  String text,
  double left,
  double right,
) {
  final box = line.boundingBox;
  if (text.split(' ').length != line.elements.length ||
      left != box.left ||
      right != box.right) {
    return const [];
  }
  return [
    for (final word in line.elements)
      (left: word.boundingBox.left, right: word.boundingBox.right),
  ];
}

/// Where the lines around [line] begin, or null when it begins there too. The
/// first line of a paragraph is indented as well; there nothing will be found.
double? _marginOf(TextLine line, List<TextLine> lines) {
  final box = line.boundingBox;
  final near = [for (final other in _around(line, lines)) other.left]..sort();
  if (near.length < 2) return null;
  final margin = near[near.length ~/ 3];
  final gap = box.left - margin;
  return gap > box.height * .5 && gap < box.height * 5 ? margin : null;
}

/// Where the lines around [line] end, or null when it ends there too. The last
/// line of a paragraph is often much shorter.
double? _rightMarginOf(TextLine line, List<TextLine> lines) {
  final box = line.boundingBox;
  final near = [for (final other in _around(line, lines)) other.right]..sort();
  if (near.length < 2) return null;
  final margin = near[near.length - 1 - near.length ~/ 3];
  final gap = margin - box.right;
  return gap > box.height * .5 && gap < box.height * 5 ? margin : null;
}

/// The lines close above and below [line] in the same column.
Iterable<Rect> _around(TextLine line, List<TextLine> lines) {
  final box = line.boundingBox;
  return [
    for (final other in lines)
      if (other != line &&
          (other.boundingBox.center.dy - box.center.dy).abs() <
              box.height * 4 &&
          other.boundingBox.left < box.right &&
          other.boundingBox.width > box.width * .6)
        other.boundingBox,
  ];
}

Future<({List<List<ReadWord>> words, String? problem})> _readAgain(
  String imagePath,
  List<TextLine> lines, {
  bool tight = false,
  List<double>? lefts,
  List<double>? rights,
}) async {
  final nothing = [for (final _ in lines) const <ReadWord>[]];
  if (lines.isEmpty) return (words: nothing, problem: null);
  try {
    final answer = await _tesseract.invokeListMethod<List<Object?>>(
      'readLines',
      {
        'image': imagePath,
        'tight': tight,
        'boxes': [
          for (final (index, line) in lines.indexed)
            [
              (lefts?[index] ?? line.boundingBox.left).round(),
              line.boundingBox.top.round(),
              (rights?[index] ?? line.boundingBox.right).round(),
              line.boundingBox.bottom.round(),
            ],
        ],
      },
    );
    final read = [
      for (final words in answer!)
        [
          for (final word in words.cast<Map<Object?, Object?>>())
            (
              text: word['text']! as String,
              confidence: word['confidence']! as double,
            ),
        ],
    ];
    return (
      words: read,
      problem: read.every((words) => words.isEmpty) ? 'boş sonuç' : null,
    );
  } catch (error) {
    // The first reading is still useful.
    debugPrint('Second reading failed: $error');
    return (
      words: nothing,
      problem: error is PlatformException ? '${error.message}' : '$error',
    );
  }
}
