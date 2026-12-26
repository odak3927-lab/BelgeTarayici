import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'document_store.dart';
import 'home_page.dart';
import 'ocr.dart';
import 'scanner.dart';
import 'share.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final documents = await getApplicationDocumentsDirectory();
  runApp(
    BelgeTarayiciApp(
      store: DocumentStore(Directory(p.join(documents.path, 'taramalar'))),
      scan: scanWithMlKit,
      sharing: const Sharing(),
      readPage: readPageWithMlKit,
    ),
  );
}

/// Shown on the home screen, so that it is clear which version is installed.
/// Must match pubspec.yaml; a test checks it.
const appVersion = '1.3.0';

class BelgeTarayiciApp extends StatelessWidget {
  const BelgeTarayiciApp({
    super.key,
    required this.store,
    required this.scan,
    required this.sharing,
    required this.readPage,
  });

  final DocumentStore store;
  final ScanFunction scan;
  final Sharing sharing;
  final ReadPageFunction readPage;

  @override
  Widget build(BuildContext context) {
    ThemeData theme(Brightness brightness) => ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF00796B),
        brightness: brightness,
      ),
    );
    return MaterialApp(
      title: 'Belge Tarayıcı',
      debugShowCheckedModeBanner: false,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      locale: const Locale('tr'),
      supportedLocales: const [Locale('tr')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: HomePage(
        version: appVersion,
        store: store,
        scan: scan,
        sharing: sharing,
        readPage: readPage,
      ),
    );
  }
}
