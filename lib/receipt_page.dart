import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'document_store.dart';
import 'excel_file.dart';
import 'page_lines.dart';
import 'page_viewer.dart';
import 'receipt.dart';
import 'share.dart';

/// Shows what was read on receipts, to be checked before it goes into a table.
/// Every page is one receipt.
class ReceiptPage extends StatefulWidget {
  const ReceiptPage({
    super.key,
    required this.documents,
    required this.lines,
    required this.store,
    required this.sharing,
  });

  final List<ScannedDocument> documents;

  /// The lines of every page of every document.
  final List<List<List<PageLine>>> lines;
  final DocumentStore store;
  final Sharing sharing;

  @override
  State<ReceiptPage> createState() => _ReceiptPageState();
}

/// The fields of a receipt while the user checks them.
class _Draft {
  _Draft(this.source, this.read)
    : shop = read.shop,
      date = read.date == null ? '' : formatDay(read.date!),
      number = read.number,
      vat = read.vat == null ? '' : formatMoney(read.vat!),
      total = read.total == null ? '' : formatMoney(read.total!);

  final PageRef source;
  final Receipt read;
  String shop, date, number, vat, total;
  bool changed = false;

  bool get dateFits => date.trim().isEmpty || parseDay(date) != null;
  bool get vatFits => vat.trim().isEmpty || parseMoney(vat) != null;
  bool get totalFits => total.trim().isEmpty || parseMoney(total) != null;

  Receipt get result => Receipt(
    shop: shop.trim(),
    date: parseDay(date),
    number: number.trim(),
    vat: parseMoney(vat),
    total: parseMoney(total),
    items: read.items,
    sure: read.sure,
  );
}

class _ReceiptPageState extends State<ReceiptPage> {
  List<_Draft>? _drafts;
  bool _sharing = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final drafts = <_Draft>[];
    for (final (index, document) in widget.documents.indexed) {
      final checked = await widget.store.savedReceipts(document);
      for (final (page, lines) in widget.lines[index].indexed) {
        drafts.add(
          _Draft((
            document: document,
            page: page,
          ), checked[page] ?? readReceipt(lines)),
        );
      }
    }
    if (mounted) setState(() => _drafts = drafts);
  }

  /// Keeps what the user has corrected for the next table.
  Future<void> _keep() async {
    for (final document in widget.documents) {
      final changed = {
        for (final draft in _drafts ?? const <_Draft>[])
          if (draft.changed && draft.source.document == document)
            draft.source.page: draft.result,
      };
      if (changed.isEmpty) continue;
      try {
        await widget.store.saveReceipts(document, changed);
      } catch (error) {
        debugPrint('Saving the receipts failed: $error');
      }
    }
  }

  Future<void> _share() async {
    final drafts = _drafts!;
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    if (drafts.any((d) => !d.dateFits || !d.vatFits || !d.totalFits)) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Önce kırmızı alanları düzelt.')),
      );
      return;
    }
    setState(() => _sharing = true);
    try {
      await _keep();
      await widget.sharing.table(
        receiptTable([for (final draft in drafts) draft.result]),
        'Fişler ${formatDay(DateTime.now())}',
      );
    } catch (error, stack) {
      debugPrint('Sharing the table failed: $error\n$stack');
      messenger.showSnackBar(
        const SnackBar(content: Text('Tablo paylaşılamadı.')),
      );
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final drafts = _drafts;
    final sum = drafts?.fold(0, (sum, d) => sum + (parseMoney(d.total) ?? 0));
    return PopScope(
      onPopInvokedWithResult: (popped, _) {
        if (popped) unawaited(_keep());
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Fiş tablosu')),
        // Messages appear above it and leave the button free.
        bottomNavigationBar: drafts == null
            ? null
            : Material(
                color: Theme.of(context).colorScheme.surfaceContainerHigh,
                child: SafeArea(
                  top: false,
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
                    // One under the other where the letters are large.
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 12,
                      children: [
                        Text(
                          '${drafts.length} fiş\n'
                          '${formatMoney(sum!)} TL',
                        ),
                        FilledButton.icon(
                          onPressed: _sharing ? null : _share,
                          icon: const Icon(Icons.table_chart_outlined),
                          label: const Text('Excel olarak paylaş'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
        body: drafts == null
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(4, 4, 4, 12),
                    child: Text(
                      'Her sayfa bir fiş sayılır. Rakamlar yanlış '
                      'okunmuş olabilir, paylaşmadan önce fişle '
                      'karşılaştır.',
                    ),
                  ),
                  for (final draft in drafts)
                    _DraftCard(
                      key: ObjectKey(draft),
                      draft: draft,
                      onChanged: () => setState(() => draft.changed = true),
                      onRemove: drafts.length == 1
                          ? null
                          : () => setState(() => drafts.remove(draft)),
                    ),
                ],
              ),
      ),
    );
  }
}

class _DraftCard extends StatelessWidget {
  const _DraftCard({
    super.key,
    required this.draft,
    required this.onChanged,
    required this.onRemove,
  });

  final _Draft draft;
  final VoidCallback onChanged;
  final VoidCallback? onRemove;

  void _showPicture(BuildContext context) {
    final (:document, :page) = draft.source;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text(document.name)),
          body: PageViewer(pages: [document.pagePaths[page]]),
        ),
      ),
    );
  }

  Widget _field(
    String label,
    String value,
    void Function(String text) set, {
    String? hint,
    String? error,
    TextInputType? keyboard,
  }) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: TextFormField(
      initialValue: value,
      onChanged: (text) {
        set(text);
        onChanged();
      },
      keyboardType: keyboard,
      decoration: InputDecoration(
        labelText: label,
        helperText: hint,
        errorText: error,
        border: const OutlineInputBorder(),
        isDense: true,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    const money = TextInputType.numberWithOptions(decimal: true);
    final (:document, :page) = draft.source;
    final items = draft.read.items.length;
    String? look(String text, {bool sure = true}) => text.trim().isEmpty
        ? 'Bulunamadı'
        : sure || draft.changed
        ? null
        : 'Fişle karşılaştır';
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Semantics(
                  button: true,
                  label: 'Fişi göster',
                  child: InkWell(
                    onTap: () => _showPicture(context),
                    child: SizedBox(
                      width: 56,
                      height: 72,
                      child: Image.file(
                        File(document.pagePaths[page]),
                        cacheWidth: 200,
                        excludeFromSemantics: true,
                        errorBuilder: (_, _, _) =>
                            const Icon(Icons.receipt_long_outlined),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    [
                      document.name,
                      if (document.pagePaths.length > 1) 'Sayfa ${page + 1}',
                      if (items > 0) '$items ürün okundu',
                    ].join('\n'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                if (onRemove != null)
                  IconButton(
                    onPressed: onRemove,
                    tooltip: 'Tablodan çıkar',
                    icon: const Icon(Icons.remove_circle_outline),
                  ),
              ],
            ),
            _field(
              'İşyeri',
              draft.shop,
              (text) => draft.shop = text,
              hint: look(draft.shop),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _field(
                    'Tarih',
                    draft.date,
                    (text) => draft.date = text,
                    hint: look(draft.date),
                    error: draft.dateFits ? null : 'Gün.ay.yıl olarak yaz',
                    keyboard: TextInputType.datetime,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _field(
                    'Fiş no',
                    draft.number,
                    (text) => draft.number = text,
                  ),
                ),
              ],
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _field(
                    'Toplam (TL)',
                    draft.total,
                    (text) => draft.total = text,
                    hint: look(draft.total, sure: draft.read.sure),
                    error: draft.totalFits ? null : 'Örnek: 1.234,56',
                    keyboard: money,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _field(
                    'KDV (TL)',
                    draft.vat,
                    (text) => draft.vat = text,
                    hint: look(draft.vat),
                    error: draft.vatFits ? null : 'Örnek: 34,12',
                    keyboard: money,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
