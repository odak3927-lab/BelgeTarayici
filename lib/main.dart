import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'document_store.dart';
import 'home_page.dart';
import 'scanner.dart';
import 'share.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final documents = await getApplicationDocumentsDirectory();
  runApp(
    BelgeTarayiciApp(
      store: DocumentStore(Directory(p.join(documents.path, 'taramalar'))),
      scan: scanWithMlKit,
      share: sharePdf,
    ),
  );
}

class BelgeTarayiciApp extends StatelessWidget {
  const BelgeTarayiciApp({
    super.key,
    required this.store,
    required this.scan,
    required this.share,
  });

  final DocumentStore store;
  final ScanFunction scan;
  final ShareFunction share;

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
      home: HomePage(store: store, scan: scan, share: share),
    );
  }
}
