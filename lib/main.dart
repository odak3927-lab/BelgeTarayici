import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'album_page.dart';
import 'backup.dart';
import 'card_page.dart';
import 'document_store.dart';
import 'gallery.dart';
import 'home_page.dart';
import 'ocr.dart';
import 'pdf_import.dart';
import 'received_files.dart';
import 'scanner.dart';
import 'share.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final documents = await getApplicationDocumentsDirectory();
  runApp(
    BelgeTarayiciApp(
      store: DocumentStore(Directory(p.join(documents.path, 'taramalar'))),
      scan: scanOnPhone,
      captureCard: captureCardOnPhone,
      sharing: const Sharing(),
      readPage: readPageOnPhone,
      backup: const Backup(),
    ),
  );
}

/// Shown on the home screen, so that it is clear which version is installed.
/// Must match pubspec.yaml; a test checks it.
const appVersion = '1.21.0';

class BelgeTarayiciApp extends StatelessWidget {
  const BelgeTarayiciApp({
    super.key,
    required this.store,
    required this.scan,
    required this.captureCard,
    required this.sharing,
    required this.readPage,
    required this.backup,
    this.gallery = const Gallery(),
    this.takePhotos = takePhotosOnPhone,
    this.importPdf = importPdfOnPhone,
    this.inbox = const Inbox(),
  });

  final DocumentStore store;
  final ScanFunction scan;
  final CaptureCardFunction captureCard;
  final Sharing sharing;
  final ReadPageFunction readPage;
  final Backup backup;
  final Gallery gallery;
  final TakePhotosFunction takePhotos;
  final ImportPdfFunction importPdf;
  final Inbox inbox;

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
        captureCard: captureCard,
        sharing: sharing,
        readPage: readPage,
        backup: backup,
        gallery: gallery,
        takePhotos: takePhotos,
        importPdf: importPdf,
        inbox: inbox,
      ),
    );
  }
}
