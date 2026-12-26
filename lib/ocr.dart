import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import 'text_layout.dart';
import 'text_merge.dart';
import 'turkish_words.dart';

/// The text of a page. [problem] tells why the Turkish correction did not run.
typedef PageText = ({String text, String? problem});

/// Reads the text of one page image.
typedef ReadPageFunction = Future<PageText> Function(String imagePath);

const _tesseract = MethodChannel('belge_tarayici/ocr');

Future<TurkishWords>? _known;

/// Google's recogniser finds the lines, also in difficult layouts, but often
/// misreads faded Turkish letters. Tesseract, which knows Turkish words, then
/// reads every line again and corrects it. Both run on the phone.
Future<PageText> readPageOnPhone(String imagePath) async {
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
  if (problem == null) {
    // Another look at the lines that still have words that do not exist.
    final unclear = [
      for (final (index, text) in texts.indexed)
        if (second[index].isEmpty || hasUnknownWord(text, known)) index,
    ];
    final (words: third, problem: _) = await _readAgain(imagePath, [
      for (final index in unclear) lines[index],
    ], tight: true);
    for (final (position, index) in unclear.indexed) {
      texts[index] = mergeReadings(texts[index], third[position], known);
    }
  }
  final text = layoutText([
    for (final (index, line) in lines.indexed)
      OcrLine(
        texts[index],
        line.boundingBox.left,
        line.boundingBox.top,
        line.boundingBox.right,
        line.boundingBox.bottom,
      ),
  ]);
  return (text: repairQuestions(text), problem: problem);
}

Future<({List<List<ReadWord>> words, String? problem})> _readAgain(
  String imagePath,
  List<TextLine> lines, {
  bool tight = false,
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
          for (final line in lines)
            [
              line.boundingBox.left.round(),
              line.boundingBox.top.round(),
              line.boundingBox.right.round(),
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
