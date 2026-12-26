import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import 'text_layout.dart';

/// Reads the text of one page image.
typedef ReadPageFunction = Future<String> Function(String imagePath);

/// Google's recogniser runs on the phone; the page is not sent anywhere.
Future<String> readPageWithMlKit(String imagePath) async {
  final recognizer = TextRecognizer();
  try {
    final result = await recognizer.processImage(
      InputImage.fromFilePath(imagePath),
    );
    return layoutText([
      for (final block in result.blocks)
        for (final line in block.lines)
          OcrLine(
            line.text,
            line.boundingBox.left,
            line.boundingBox.top,
            line.boundingBox.right,
            line.boundingBox.bottom,
          ),
    ]);
  } finally {
    await recognizer.close();
  }
}
