import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens WhatsApp with [text] ready to send, to [phone] when given. The text
/// is also copied, so the owner can paste it if WhatsApp does not open.
Future<void> sendOnWhatsApp(
  BuildContext context,
  String text, {
  String phone = '',
}) async {
  await Clipboard.setData(ClipboardData(text: text));
  var digits = phone.replaceAll(RegExp(r'\D'), '');
  if (digits.length == 10) digits = '91$digits';
  final uri = Uri.parse(
    'https://wa.me/${digits.isEmpty ? '' : digits}?text=${Uri.encodeComponent(text)}',
  );
  var opened = false;
  try {
    opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {}
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        opened
            ? 'Opening WhatsApp. The message is also copied.'
            : 'Message copied. Paste it into WhatsApp.',
        style: const TextStyle(fontSize: 15),
      ),
    ),
  );
}

/// Sends a bill on WhatsApp. When the bill has no customer phone, asks for
/// the customer's number first; it can be left empty to pick the chat in
/// WhatsApp.
Future<void> sendBillOnWhatsApp(
  BuildContext context,
  String text, {
  String phone = '',
}) async {
  var to = phone;
  if (to.replaceAll(RegExp(r'\D'), '').isEmpty) {
    final typed = await showDialog<String>(
      context: context,
      builder: (context) => _NumberDialog(),
    );
    if (typed == null || !context.mounted) return;
    to = typed;
  }
  await sendOnWhatsApp(context, text, phone: to);
}

class _NumberDialog extends StatefulWidget {
  @override
  State<_NumberDialog> createState() => _NumberDialogState();
}

class _NumberDialogState extends State<_NumberDialog> {
  final _number = TextEditingController();

  @override
  void dispose() {
    _number.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('WhatsApp bill · வாட்ஸ்அப் பில்'),
    content: TextField(
      key: const ValueKey('wa-number'),
      controller: _number,
      autofocus: true,
      keyboardType: TextInputType.phone,
      style: const TextStyle(fontSize: 20),
      decoration: const InputDecoration(
        labelText: 'Customer mobile number · வாடிக்கையாளர் எண்',
        helperText: 'Leave empty to choose the chat in WhatsApp',
      ),
      onSubmitted: (v) => Navigator.pop(context, v.trim()),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _number.text.trim()),
        child: const Text('Send · அனுப்பு'),
      ),
    ],
  );
}
