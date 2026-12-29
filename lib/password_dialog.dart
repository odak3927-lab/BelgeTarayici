import 'package:material_ui/material_ui.dart';

/// Asks for the password of a PDF. Closes with it, or with null.
class PasswordDialog extends StatefulWidget {
  const PasswordDialog({super.key});

  @override
  State<PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<PasswordDialog> {
  final _controller = TextEditingController();
  String? _problem;
  bool _hidden = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _use() {
    final password = _controller.text;
    if (password.length < 4) {
      setState(() => _problem = 'En az 4 karakter yaz.');
    } else if (password != password.trim()) {
      setState(() => _problem = 'Başında ya da sonunda boşluk olmasın.');
    } else {
      Navigator.pop(context, password);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('PDF şifresi'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Paylaşılan PDF yalnızca bu şifreyle açılır. Şifre hiçbir yere '
            'kaydedilmez, unutulursa o PDF açılamaz. Uygulamadaki belgen '
            'şifresiz kalır.',
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _controller,
            autofocus: true,
            obscureText: _hidden,
            autocorrect: false,
            enableSuggestions: false,
            // Not longer than the 127 bytes that a PDF can take.
            maxLength: 40,
            onChanged: (_) {
              if (_problem != null) setState(() => _problem = null);
            },
            onSubmitted: (_) => _use(),
            decoration: InputDecoration(
              labelText: 'Şifre',
              errorText: _problem,
              suffixIcon: IconButton(
                onPressed: () => setState(() => _hidden = !_hidden),
                tooltip: _hidden ? 'Şifreyi göster' : 'Şifreyi gizle',
                icon: Icon(
                  _hidden
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
              ),
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Vazgeç'),
      ),
      FilledButton(onPressed: _use, child: const Text('Paylaş')),
    ],
  );
}
