import 'package:material_ui/material_ui.dart';

import 'name_dialog.dart';

/// The folder that the user picks. An empty name stands for no folder.
Future<String?> askForFolder(
  BuildContext context, {
  required List<String> folders,
  required bool offerNone,
}) async {
  const create = '\n';
  final picked = folders.isEmpty && !offerNone
      ? create
      : await showDialog<String>(
          context: context,
          builder: (context) => SimpleDialog(
            title: const Text('Klasöre taşı'),
            children: [
              for (final folder in folders)
                _Choice(Icons.folder_outlined, folder, folder),
              if (offerNone)
                const _Choice(Icons.folder_off_outlined, 'Klasörden çıkar', ''),
              const _Choice(
                Icons.create_new_folder_outlined,
                'Yeni klasör…',
                create,
              ),
            ],
          ),
        );
  if (picked != create || !context.mounted) return picked;
  return askForFolderName(context, folders: folders);
}

/// A name for a new folder; the existing one when only the letter size differs.
Future<String?> askForFolderName(
  BuildContext context, {
  required List<String> folders,
  String initialName = '',
}) async {
  final typed = await showDialog<String>(
    context: context,
    builder: (_) => NameDialog(
      title: initialName.isEmpty ? 'Yeni klasör' : 'Klasörü yeniden adlandır',
      initialName: initialName,
      maxLength: 40,
    ),
  );
  final name = typed?.trim() ?? '';
  if (name.isEmpty) return null;
  return folders
          .where((folder) => folder.toLowerCase() == name.toLowerCase())
          .firstOrNull ??
      name;
}

class _Choice extends StatelessWidget {
  const _Choice(this.icon, this.label, this.value);

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => SimpleDialogOption(
    onPressed: () => Navigator.pop(context, value),
    child: Row(
      children: [
        Icon(icon),
        const SizedBox(width: 16),
        Expanded(child: Text(label)),
      ],
    ),
  );
}
