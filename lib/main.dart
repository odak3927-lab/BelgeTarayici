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
import 'night.dart';
import 'ocr.dart';
import 'pdf_import.dart';
import 'received_files.dart';
import 'scanner.dart';
import 'share.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final documents = await getApplicationDocumentsDirectory();
  final store = DocumentStore(Directory(p.join(documents.path, 'taramalar')));
  final night = await store.night();
  runApp(
    BelgeTarayiciApp(
      store: store,
      night: night,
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
const appVersion = '1.22.0';

class BelgeTarayiciApp extends StatefulWidget {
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
    this.night = false,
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

  /// Whether the night view was on the last time.
  final bool night;

  @override
  State<BelgeTarayiciApp> createState() => _BelgeTarayiciAppState();
}

class _BelgeTarayiciAppState extends State<BelgeTarayiciApp> {
  late final ValueNotifier<bool> _night = ValueNotifier(widget.night)
    ..addListener(() => widget.store.saveNight(_night.value).ignore());

  @override
  void dispose() {
    _night.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ThemeData theme(Brightness brightness) => ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF00796B),
        brightness: brightness,
      ),
    );
    return Night(
      notifier: _night,
      child: ValueListenableBuilder(
        valueListenable: _night,
        builder: (_, night, home) => MaterialApp(
          title: 'Nerox',
          debugShowCheckedModeBanner: false,
          theme: theme(Brightness.light),
          darkTheme: theme(Brightness.dark),
          // Otherwise as the phone is set.
          themeMode: night ? ThemeMode.dark : ThemeMode.system,
          locale: const Locale('tr'),
          supportedLocales: const [Locale('tr')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: home,
        ),
        child: HomePage(
          version: appVersion,
          store: widget.store,
          scan: widget.scan,
          captureCard: widget.captureCard,
          sharing: widget.sharing,
          readPage: widget.readPage,
          backup: widget.backup,
          gallery: widget.gallery,
          takePhotos: widget.takePhotos,
          importPdf: widget.importPdf,
          inbox: widget.inbox,
        ),
      ),
    );
  }
}
