import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../auth/auth.dart';
import 'theme.dart';

/// Shows a new PIN reset key once, big, for the owner to write down.
Future<void> showResetKey(BuildContext context, String key) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (context) => AlertDialog(
    title: Text(
      t('Write down your PIN reset key', 'PIN மீட்பு எண்ணை எழுதி வையுங்கள்'),
    ),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            t(
              'If you forget your PIN, this key lets you set a new one. '
                  'Write it on paper and keep it at home, not near the counter.',
              'PIN மறந்தால், இந்த எண் மூலம் புதிய PIN அமைக்கலாம். '
                  'காகிதத்தில் எழுதி வீட்டில் வையுங்கள்.',
            ),
            style: const TextStyle(fontSize: 16),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(vertical: 14),
            decoration: BoxDecoration(
              color: KadaiColors.warnTint,
              borderRadius: BorderRadius.circular(10),
            ),
            child: SelectableText(
              '${key.substring(0, 4)} ${key.substring(4)}',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 34,
                fontWeight: FontWeight.w800,
                letterSpacing: 4,
              ),
            ),
          ),
        ],
      ),
    ),
    actions: [
      FilledButton(
        onPressed: () => Navigator.pop(context),
        child: Text(t('I have written it down', 'எழுதி வைத்தேன்')),
      ),
    ],
  ),
);

/// "Forgot PIN?" on the login screen. An owner types the reset key and a
/// new PIN; staff are told to ask the owner. Returns the owner when the
/// PIN was reset.
Future<AppUser?> forgotPin(
  BuildContext context,
  AppState s,
  AppUser? selected,
) async {
  if (selected != null && !selected.isOwner) {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t('Forgot PIN', 'PIN மறந்துவிட்டதா')),
        content: Text(
          t(
            'Ask the owner to set a new PIN for you in Settings > Logins.',
            'உரிமையாளரிடம் Settings-ல் புதிய PIN அமைக்கச் சொல்லுங்கள்.',
          ),
          style: const TextStyle(fontSize: 16),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('OK', 'சரி')),
          ),
        ],
      ),
    );
    return null;
  }
  final owner = selected ?? s.auth.users().where((u) => u.isOwner).firstOrNull;
  if (owner == null) return null;
  if (!s.auth.hasResetKey) {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t('Forgot PIN', 'PIN மறந்துவிட்டதா')),
        content: Text(
          t(
            'No PIN reset key was made on this PC. If another owner login '
                'exists, log in with it and change the PIN in Settings. '
                'Otherwise call the person who set up the app.',
            'இந்த கணினியில் மீட்பு எண் இல்லை. வேறு உரிமையாளர் இருந்தால் '
                'அவர் Settings-ல் PIN மாற்றலாம்.',
          ),
          style: const TextStyle(fontSize: 16),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('OK', 'சரி')),
          ),
        ],
      ),
    );
    return null;
  }
  if (!context.mounted) return null;
  return showDialog<AppUser>(
    context: context,
    builder: (context) => _ResetDialog(state: s, owner: owner),
  );
}

class _ResetDialog extends StatefulWidget {
  const _ResetDialog({required this.state, required this.owner});
  final AppState state;
  final AppUser owner;

  @override
  State<_ResetDialog> createState() => _ResetDialogState();
}

class _ResetDialogState extends State<_ResetDialog> {
  final _key = TextEditingController();
  final _pin = TextEditingController();
  final _again = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _key.dispose();
    _pin.dispose();
    _again.dispose();
    super.dispose();
  }

  void _save() {
    final pin = _pin.text.trim();
    if (!AuthRepository.isValidPin(pin)) {
      setState(
        () =>
            _error = t('The new PIN must be 4 digits.', 'புதிய PIN 4 இலக்கம்.'),
      );
      return;
    }
    if (pin != _again.text.trim()) {
      setState(
        () => _error = t(
          'The two PINs are not the same.',
          'இரண்டு PIN-உம் ஒன்றாக இல்லை.',
        ),
      );
      return;
    }
    try {
      final u = widget.state.auth.resetOwnerPin(
        widget.owner.id,
        _key.text,
        pin,
      );
      if (u == null) {
        setState(
          () => _error = t('That reset key is not right.', 'மீட்பு எண் தவறு.'),
        );
        return;
      }
      Navigator.pop(context, u);
    } on PinLockedException catch (e) {
      setState(
        () => _error = t(
          'Too many wrong keys. Wait ${e.waitSeconds} seconds.',
          'பல முறை தவறு. ${e.waitSeconds} விநாடி காத்திருங்கள்.',
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget box(
      TextEditingController c,
      String label, {
      int max = 4,
      bool hide = true,
    }) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: c,
        obscureText: hide,
        keyboardType: TextInputType.number,
        maxLength: max,
        style: const TextStyle(fontSize: 20),
        decoration: InputDecoration(labelText: label, counterText: ''),
        onSubmitted: (_) => _save(),
      ),
    );
    return AlertDialog(
      title: Text('${t('New PIN for', 'புதிய PIN:')} ${widget.owner.name}'),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            box(
              _key,
              t('PIN reset key (8 digits)', 'மீட்பு எண் (8 இலக்கம்)'),
              max: 9,
              hide: false,
            ),
            box(_pin, t('New 4-digit PIN', 'புதிய 4 இலக்க PIN')),
            box(_again, t('New PIN again', 'புதிய PIN மீண்டும்')),
            if (_error != null)
              Text(
                _error!,
                style: const TextStyle(
                  color: KadaiColors.danger,
                  fontWeight: FontWeight.w600,
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('Cancel', 'ரத்து')),
        ),
        FilledButton(
          onPressed: _save,
          child: Text(t('Set new PIN', 'PIN அமை')),
        ),
      ],
    );
  }
}
