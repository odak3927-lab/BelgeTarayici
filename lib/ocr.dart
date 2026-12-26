import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import 'text_layout.dart';
import 'text_merge.dart';
import 'turkish_words.dart';

/// Reads the text of one page image.
typedef ReadPageFunction = Future<String> Function(String imagePath);

const _tesseract = MethodChannel('belge_tarayici/ocr');

Future<TurkishWords>? _known;

/// Google's recogniser finds the lines, also in difficult layouts, but often
/// misreads faded Turkish letters. Tesseract, which knows Turkish words, then
/// reads every line again and corrects it. Both run on the phone.
Future<String> readPageOnPhone(String imagePath) async {
  final recognizer = TextRecognizer();
  final RecognizedText result;
  try {
    result = await recognizer.processImage(InputImage.fromFilePath(imagePath));
  } finally {
    await recognizer.close();
  }
  final lines = [for (final block in result.blocks) ...block.lines];
  final second = await _readAgain(imagePath, lines);
  final known = await (_known ??= TurkishWords.load());
  return layoutText([
    for (final (index, line) in lines.indexed)
      OcrLine(
        mergeReadings(line.text, second[index], known),
        line.boundingBox.left,
        line.boundingBox.top,
        line.boundingBox.right,
        line.boundingBox.bottom,
      ),
  ]);
}

Future<List<List<ReadWord>>> _readAgain(
  String imagePath,
  List<TextLine> lines,
) async {
  final nothing = [for (final _ in lines) const <ReadWord>[]];
  if (lines.isEmpty) return nothing;
  try {
    final answer = await _tesseract.invokeListMethod<List<Object?>>(
      'readLines',
      {
        'image': imagePath,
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
    return [
      for (final words in answer!)
        [
          for (final word in words.cast<Map<Object?, Object?>>())
            (
              text: word['text']! as String,
              confidence: word['confidence']! as double,
            ),
        ],
    ];
  } on PlatformException catch (error) {
    // The first reading is still useful.
    debugPrint('Second reading failed: $error');
    return nothing;
  }
}
