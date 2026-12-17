import 'package:material_ui/material_ui.dart';
import 'package:printing/printing.dart';

import '../app_state.dart';
import '../auth/auth.dart';
import '../billing/bill.dart';
import '../billing/gst.dart';
import '../printing/bill_printer.dart';
import '../printing/pc_printer.dart';
import '../printing/escpos.dart';
import 'phones_section.dart';
import 'pin_reset.dart';
import 'save_file.dart';
import 'theme.dart';

/// Owner only: shop details on the bill, printer, logins, AI key and backup.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.state});

  final AppState state;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  AppState get s => widget.state;

  late final Map<String, TextEditingController> _shop = {
    'shop_name': TextEditingController(text: s.shopName),
    'shop_address': TextEditingController(text: s.repo.setting('shop_address')),
    'shop_phone': TextEditingController(text: s.repo.setting('shop_phone')),
    'shop_gstin': TextEditingController(text: s.repo.setting('shop_gstin')),
    'upi_id': TextEditingController(text: s.repo.setting('upi_id')),
    'bill_footer': TextEditingController(
      text: s.repo.setting('bill_footer', 'Thank you. Visit again!'),
    ),
  };
  late final _aiKey = TextEditingController(text: s.repo.setting('ai_key'));
  bool _showKey = false;

  @override
  void dispose() {
    for (final c in _shop.values) {
      c.dispose();
    }
    _aiKey.dispose();
    super.dispose();
  }

  void _snack(String t) => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(t, style: const TextStyle(fontSize: 15))),
  );

  void _saveShop() {
    for (final e in _shop.entries) {
      s.repo.setSetting(e.key, e.value.text.trim());
    }
    s.refresh();
    _snack('Shop details saved');
  }

  /// Printers on this PC, for the bill printer choice. Empty when the
  /// list cannot be read.
  late final Future<List<Printer>> _printers = Printing.listPrinters().then(
    (l) => l,
    onError: (Object _) => <Printer>[],
  );

  /// Phone: pick a paired Bluetooth thermal printer.
  Future<void> _pickBluetooth() async {
    List<({String name, String address})> list;
    try {
      list = await pairedBluetoothPrinters();
    } on PrinterException catch (e) {
      _snack(e.message);
      return;
    }
    if (!mounted) return;
    if (list.isEmpty) {
      _snack('No paired Bluetooth devices. Pair the printer first.');
      return;
    }
    final pick = await showDialog<({String name, String address})>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Bluetooth printer'),
        children: [
          for (final d in list)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, d),
              child: Text('${d.name}  ·  ${d.address}'),
            ),
        ],
      ),
    );
    if (pick == null) return;
    setState(() {
      s.repo.setSetting('phone_printer', 'bt');
      s.repo.setSetting('bt_printer', pick.address);
      s.repo.setSetting('bt_printer_name', pick.name);
    });
  }

  bool _findingPc = false;

  /// Phone: print on the shop PC's printer through the Smart Kadai
  /// Printer helper on the PC. Finds the PC on the Wi-Fi by itself; the
  /// address can be typed if it is not found.
  Future<void> _pickPc() async {
    setState(() => _findingPc = true);
    final found = await findShopPcs();
    if (!mounted) return;
    setState(() => _findingPc = false);
    ShopPc? pick;
    if (found.length == 1) {
      pick = found.single;
    } else if (found.length > 1) {
      pick = await showDialog<ShopPc>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('Which shop PC?'),
          children: [
            for (final pc in found)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, pc),
                child: Text('${pc.pc} · ${pc.printer}'),
              ),
          ],
        ),
      );
    } else {
      pick = await _typePcAddress();
    }
    if (pick == null || !mounted) return;
    final chosen = pick;
    setState(() {
      s.repo.setSetting('pc_printer_on', '1');
      s.repo.setSetting('pc_printer_url', chosen.url);
      s.repo.setSetting(
        'pc_printer_name',
        chosen.printer.isEmpty
            ? chosen.pc
            : '${chosen.printer} on ${chosen.pc}',
      );
    });
    _snack(
      chosen.printer.isEmpty
          ? 'Connected to ${chosen.pc}, but it has no printer. Connect the printer to the PC.'
          : 'Bills will print on ${chosen.printer} at ${chosen.pc}. Press "Print a test bill" to try it.',
    );
  }

  /// The PC was not found by itself: the owner types the address shown on
  /// the PC's Smart Kadai Printer page.
  Future<ShopPc?> _typePcAddress() async {
    final ctl = TextEditingController();
    String? error;
    final r = await showDialog<ShopPc>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialog) => AlertDialog(
          title: const Text('Shop PC not found'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Check that the PC is on and this phone is on the shop Wi-Fi.\n'
                'Or open "Smart Kadai Printer" on the PC and type the address it shows.\n'
                'கணினி ஆன் ஆக உள்ளதா, போன் கடை Wi-Fi-ல் உள்ளதா என்று பாருங்கள்.',
              ),
              const SizedBox(height: 10),
              TextField(
                controller: ctl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: 'PC address, like 192.168.1.5',
                  errorText: error,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final url = pcUrl(ctl.text);
                final pc = url.isEmpty ? null : await helloPc(url);
                if (!context.mounted) return;
                if (pc == null) {
                  setDialog(
                    () => error = 'No Smart Kadai Printer at this address.',
                  );
                } else {
                  Navigator.pop(context, pc);
                }
              },
              child: const Text('Connect'),
            ),
          ],
        ),
      ),
    );
    ctl.dispose();
    return r;
  }

  /// Phone: use the USB printer plugged in with an OTG cable.
  Future<void> _pickUsb() async {
    List<({String name, String id})> list;
    try {
      list = await usbPrinters();
    } on PrinterException catch (e) {
      _snack(e.message);
      return;
    }
    if (!mounted) return;
    if (list.isEmpty) {
      _snack(
        'No USB printer found. Plug the printer into the phone with an OTG '
        'cable and switch it on.',
      );
      return;
    }
    final pick = list.length == 1
        ? list.first
        : await showDialog<({String name, String id})>(
            context: context,
            builder: (context) => SimpleDialog(
              title: const Text('USB printer'),
              children: [
                for (final d in list)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(context, d),
                    child: Text(d.name),
                  ),
              ],
            ),
          );
    if (pick == null) return;
    setState(() {
      s.repo.setSetting('phone_printer', 'usb');
      s.repo.setSetting('usb_printer', pick.id);
      s.repo.setSetting('usb_printer_name', pick.name);
    });
    _snack('${pick.name} chosen. Press "Print a test bill" to try it.');
  }

  Future<void> _testPrint() async {
    final b = Bill();
    if (s.activeProducts.isEmpty) {
      _snack('Add a product first.');
      return;
    }
    final p = s.activeProducts.first;
    b.add(
      BillLine(
        product: p,
        variant: p.defaultVariant,
        count: 1,
        enteredBy: EntryMethod.tap,
      ),
    );
    await printBillShowingErrors(
      ScaffoldMessenger.of(context),
      s,
      SavedBill(
        number: 0,
        bill: b,
        mode: PaymentMode.cash,
        at: DateTime.now(),
        cashier: s.user?.name ?? '',
      ),
    );
  }

  Future<void> _backup() async {
    final d = DateTime.now();
    final path = await saveOrShare(
      context,
      name:
          'smart-kadai-backup-${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}.db',
      label: 'Backup',
      extensions: const ['db'],
      write: (path) async => s.repo.db.execute('VACUUM INTO ?', [path]),
    );
    if (path == null || isPhone) return;
    _snack('Backup saved to $path. Keep a copy on a pen drive.');
  }

  /// Add a login, or change one's PIN. Returns true when saved.
  Future<void> _userDialog([AppUser? u]) async {
    final name = TextEditingController(text: u?.name ?? '');
    final pin = TextEditingController();
    var role = u?.role ?? Role.staff;
    String? error;
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text(u == null ? 'Add a login' : 'Change ${u.name}'),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: name,
                  autofocus: u == null,
                  decoration: const InputDecoration(labelText: 'Name · பெயர்'),
                ),
                const SizedBox(height: 12),
                if (u == null)
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final r in Role.values)
                        ChoiceChip(
                          label: Text(r.label),
                          selected: role == r,
                          onSelected: (_) => setLocal(() => role = r),
                        ),
                    ],
                  ),
                if (u == null)
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text(
                      'Staff can bill and see stock. They cannot see profit, '
                      'change prices, purchases or settings.',
                      style: TextStyle(color: KadaiColors.quiet),
                    ),
                  ),
                const SizedBox(height: 12),
                TextField(
                  controller: pin,
                  maxLength: 4,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: u == null
                        ? '4-digit PIN'
                        : 'New 4-digit PIN (leave empty to keep)',
                  ),
                ),
                if (error != null)
                  Text(
                    error!,
                    style: const TextStyle(color: KadaiColors.danger),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final n = name.text.trim();
                final p = pin.text.trim();
                if (n.isEmpty) {
                  setLocal(() => error = 'Type a name');
                  return;
                }
                if ((u == null || p.isNotEmpty) &&
                    !AuthRepository.isValidPin(p)) {
                  setLocal(() => error = 'PIN must be 4 digits');
                  return;
                }
                if (u == null) {
                  s.auth.createUser(n, role, p);
                } else {
                  if (n != u.name) s.auth.rename(u.id, n);
                  if (p.isNotEmpty) s.auth.changePin(u.id, p);
                }
                Navigator.pop(context);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    // The dialog still uses its text boxes while it closes, so they are
    // left for Dart to clean up instead of being disposed here.
    setState(() {});
  }

  void _remove(AppUser u) {
    try {
      s.auth.setActive(u.id, false);
      setState(() {});
      _snack('${u.name} can no longer log in');
    } on StateError {
      _snack('The shop needs at least one owner login.');
    }
  }

  Widget _section(String title, List<Widget> children) => Card(
    margin: const EdgeInsets.only(bottom: 16),
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 14),
          ...children,
        ],
      ),
    ),
  );

  Widget _field(String key, String label) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: TextField(
      controller: _shop[key],
      decoration: InputDecoration(labelText: label),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final paper = BillPaper.fromCode(s.repo.setting('bill_paper', '80mm'));
    final autoPrint = s.repo.setting('auto_print') == '1';
    final direct = s.repo.setting('print_direct') == '1';
    final pcOn = s.repo.setting('pc_printer_on') == '1';
    final users = s.auth.users();
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const TwoLang('Settings', 'அமைப்பு', size: 24),
              const SizedBox(height: 14),
              _section(tt('Screen and voice', 'திரை மற்றும் குரல்'), [
                Text(t('Language on the screen', 'திரையில் மொழி')),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final l in UiLang.values)
                      ChoiceChip(
                        label: Text(l.label),
                        selected: UiPrefs.lang.value == l,
                        onSelected: (_) => setState(() => setUiLang(s, l)),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${t('Text size', 'எழுத்து அளவு')} ${(UiPrefs.textScale.value * 100).round()}%',
                      ),
                    ),
                    OutlinedButton(
                      onPressed: UiPrefs.textScale.value <= UiPrefs.minScale
                          ? null
                          : () => setState(() => stepTextSize(s, -1)),
                      child: const Text('A−'),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: UiPrefs.textScale.value >= UiPrefs.maxScale
                          ? null
                          : () => setState(() => stepTextSize(s, 1)),
                      child: const Text('A+'),
                    ),
                  ],
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    t('Speak back what was added', 'சேர்த்ததை சொல்லும்'),
                  ),
                  subtitle: Text(
                    t(
                      'After each order the app says the items and the total.',
                      'ஒவ்வொரு முறையும் பொருட்களையும் மொத்தத்தையும் சொல்லும்.',
                    ),
                  ),
                  value: s.voiceReplies,
                  onChanged: (v) => setState(
                    () => s.repo.setSetting('voice_reply', v ? '1' : '0'),
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    t('Hold the mic to speak', 'மைக்கை பிடித்து பேசு'),
                  ),
                  subtitle: Text(
                    t(
                      'Good for a noisy shop. The mic listens only while you '
                          'hold it down (or hold F2 on the computer). Off: tap '
                          'once to start and again to stop.',
                      'சத்தமான கடைக்கு நல்லது. மைக்கை அழுத்திப் பிடித்திருக்கும் '
                          'வரை மட்டும் கேட்கும் (கணினியில் F2 பிடியுங்கள்).',
                    ),
                  ),
                  value: s.holdToSpeak,
                  onChanged: (v) => setState(() => s.holdToSpeak = v),
                ),
                Text(
                  t(
                    'Say "பில் போடு" or "cash" to save, "UPI" or "கடன்" for '
                        'other payments, "கடைசி வேண்டாம்" to remove the last '
                        'item, "கேன்சல்" to clear and "மொத்தம்" to hear the total.',
                    '"பில் போடு" அல்லது "cash" சொன்னால் பில் சேமிக்கும். '
                        '"UPI", "கடன்", "கடைசி வேண்டாம்", "கேன்சல்", '
                        '"மொத்தம்" என்றும் சொல்லலாம்.',
                  ),
                  style: const TextStyle(color: KadaiColors.quiet),
                ),
              ]),
              if (s.isLinkedPhone)
                _section(tt('Shop PC', 'கடை கணினி'), [ShopPcSection(state: s)])
              else ...[
                if (s.canJoinPc)
                  _section(
                    tt('Bill through the shop PC', 'கடை கணினி வழியாக பில்'),
                    [
                      Text(
                        t(
                          'Staff phones can send every bill to the shop PC, so there is one stock and one set of reports.',
                          'போன்களின் பில்கள் கடை கணினிக்கு போகும். ஒரே இருப்பு, ஒரே அறிக்கை.',
                        ),
                        style: const TextStyle(color: KadaiColors.quiet),
                      ),
                      const SizedBox(height: 10),
                      ConnectToPcButtons(state: s),
                    ],
                  )
                else if (!isPhone)
                  _section(tt('Staff phones', 'பணியாளர் போன்கள்'), [
                    PcPhonesSection(state: s),
                  ]),
                _section('Shop details on the bill', [
                  _field('shop_name', 'Shop name · கடை பெயர்'),
                  _field('shop_address', 'Address'),
                  Row(
                    children: [
                      Expanded(child: _field('shop_phone', 'Phone')),
                      const SizedBox(width: 12),
                      Expanded(child: _field('shop_gstin', 'GSTIN (if any)')),
                    ],
                  ),
                  _field(
                    'upi_id',
                    'Shop UPI ID, like ramstores@okaxis (for the pay QR code)',
                  ),
                  _field('bill_footer', 'Line at the bottom of the bill'),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      onPressed: _saveShop,
                      child: const Text('Save shop details'),
                    ),
                  ),
                ]),
                _section('GST · ஜிஎஸ்டி', [
                  SegmentedButton<GstMode>(
                    showSelectedIcon: false,
                    segments: [
                      for (final m in GstMode.values)
                        ButtonSegment(value: m, label: Text(m.label)),
                    ],
                    selected: {s.repo.gstMode},
                    onSelectionChanged: (v) => setState(() {
                      s.repo.setSetting('gst_mode', v.first.code);
                      s.refresh();
                    }),
                  ),
                  const SizedBox(height: 10),
                  Text(switch (s.repo.gstMode) {
                    GstMode.off =>
                      'Not registered for GST. Bills stay as they are.',
                    GstMode.regular =>
                      'Selling prices include GST. Set each product\'s GST % '
                          'and HSN in Products (or the Excel sheet). GST is '
                          'counted on every bill for Reports. Press "GST bill" '
                          'on the billing screen to print a tax invoice with '
                          'CGST and SGST for a customer who asks.',
                    GstMode.composition =>
                      'Every bill says "Bill of supply" and that the shop '
                          'cannot collect tax. Reports show the sales total '
                          'for the quarterly return.',
                  }, style: const TextStyle(color: KadaiColors.quiet)),
                  if (s.repo.gstMode != GstMode.off &&
                      s.repo.setting('shop_gstin').isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text(
                        'Add the shop\'s GSTIN in Shop details above.',
                        style: TextStyle(
                          color: KadaiColors.danger,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ]),
                _section('Bill printing', [
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final p in BillPaper.values)
                        ChoiceChip(
                          label: Text(p.label),
                          selected: paper == p,
                          onSelected: (_) => setState(
                            () => s.repo.setSetting('bill_paper', p.code),
                          ),
                        ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const Text('Item names on bill:'),
                        for (final n in BillNames.values)
                          ChoiceChip(
                            label: Text(n.label),
                            selected:
                                BillNames.fromCode(
                                  s.repo.setting('bill_names'),
                                ) ==
                                n,
                            onSelected: (_) => setState(
                              () => s.repo.setSetting('bill_names', n.code),
                            ),
                          ),
                      ],
                    ),
                  ),
                  FutureBuilder<List<Printer>>(
                    future: _printers,
                    builder: (context, snap) {
                      final list = snap.data ?? const <Printer>[];
                      final chosen = s.repo.setting('bill_printer');
                      final names = {
                        for (final p in list) p.name,
                        if (chosen.isNotEmpty) chosen,
                      }.toList();
                      return Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: DropdownButtonFormField<String>(
                          isExpanded: true,
                          initialValue: chosen,
                          decoration: const InputDecoration(
                            labelText: 'Bill printer',
                            helperText:
                                'Pick the thermal printer (for example TVS RP 3200 Plus) '
                                'to print with one touch. "Ask every time" opens '
                                'the print window.',
                            helperMaxLines: 3,
                          ),
                          items: [
                            const DropdownMenuItem(
                              value: '',
                              child: Text('Ask every time'),
                            ),
                            for (final n in names)
                              DropdownMenuItem(
                                value: n,
                                child: Text(
                                  list.any((p) => p.name == n)
                                      ? n
                                      : '$n (not connected)',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (v) => setState(
                            () => s.repo.setSetting('bill_printer', v ?? ''),
                          ),
                        ),
                      );
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Direct printing (thermal printer)'),
                    subtitle: const Text(
                      'Faster, no print window, cuts the paper after each '
                      'bill and prints Tamil names. For TVS, Epson and other '
                      'receipt printers. Turn off for a normal printer.',
                    ),
                    value: direct,
                    onChanged: (v) => setState(
                      () => s.repo.setSetting('print_direct', v ? '1' : '0'),
                    ),
                  ),
                  if (direct && isPhone) ...[
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.computer),
                      title: Text(
                        pcOn
                            ? '${s.repo.setting('pc_printer_name')} (shop PC) ✓'
                            : 'Shop PC printer (Wi-Fi)',
                      ),
                      subtitle: Text(
                        pcOn
                            ? 'Bills print on the shop PC. If the PC cannot be '
                                  'reached, they print on this phone\'s USB or '
                                  'Bluetooth printer below, if one is set.'
                            : 'All phones print on the printer connected to the '
                                  'shop PC. Install "Smart Kadai Printer" on the '
                                  'PC first.',
                      ),
                      trailing: _findingPc
                          ? const SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(strokeWidth: 3),
                            )
                          : pcOn
                          ? TextButton(
                              onPressed: () => setState(
                                () => s.repo.setSetting('pc_printer_on', '0'),
                              ),
                              child: const Text('Stop'),
                            )
                          : OutlinedButton(
                              onPressed: _pickPc,
                              child: const Text('Find PC'),
                            ),
                    ),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.usb),
                      title: Text(
                        s.repo.setting('phone_printer') == 'usb'
                            ? '${s.repo.setting('usb_printer_name')} (USB cable) ✓'
                            : 'USB cable printer',
                      ),
                      subtitle: const Text(
                        'For a printer with a USB cable, like TVS RP 3200 Plus. '
                        'Plug it into the phone with an OTG adapter.',
                      ),
                      trailing: OutlinedButton(
                        onPressed: _pickUsb,
                        child: const Text('Use USB'),
                      ),
                    ),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.bluetooth),
                      title: Text(
                        s.repo.setting('phone_printer') == 'usb' ||
                                s.repo.setting('bt_printer_name').isEmpty
                            ? 'Bluetooth printer'
                            : '${s.repo.setting('bt_printer_name')} (Bluetooth) ✓',
                      ),
                      subtitle: const Text(
                        'Pair the printer in the phone\'s Bluetooth settings first.',
                      ),
                      trailing: OutlinedButton(
                        onPressed: _pickBluetooth,
                        child: const Text('Choose'),
                      ),
                    ),
                  ],
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Print every bill when it is saved'),
                    subtitle: const Text(
                      'Otherwise press "Print bill" after saving.',
                    ),
                    value: autoPrint,
                    onChanged: (v) => setState(
                      () => s.repo.setSetting('auto_print', v ? '1' : '0'),
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: OutlinedButton.icon(
                      onPressed: _testPrint,
                      icon: const Icon(Icons.print_outlined),
                      label: const Text('Print a test bill'),
                    ),
                  ),
                ]),
                _section('Logins · உள்நுழைவு', [
                  for (final u in users)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        u.isOwner ? Icons.verified_user_outlined : Icons.person,
                      ),
                      title: Text(u.name, style: const TextStyle(fontSize: 16)),
                      subtitle: Text(u.role.label),
                      trailing: Wrap(
                        spacing: 8,
                        children: [
                          OutlinedButton(
                            onPressed: () => _userDialog(u),
                            child: const Text('Change PIN'),
                          ),
                          if (u.id != s.user?.id)
                            TextButton(
                              onPressed: () => _remove(u),
                              style: TextButton.styleFrom(
                                foregroundColor: KadaiColors.danger,
                              ),
                              child: const Text('Remove'),
                            ),
                        ],
                      ),
                    ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton.icon(
                      onPressed: () => _userDialog(),
                      icon: const Icon(Icons.person_add_alt),
                      label: const Text('Add a login'),
                    ),
                  ),
                  const Divider(height: 28),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      Icons.key_outlined,
                      color: s.auth.hasResetKey
                          ? KadaiColors.green
                          : KadaiColors.danger,
                    ),
                    title: const Text(
                      'PIN reset key',
                      style: TextStyle(fontSize: 16),
                    ),
                    subtitle: Text(
                      s.auth.hasResetKey
                          ? 'Made. If the owner forgets the PIN, press "Forgot PIN?" '
                                'on the login screen and type this key.'
                          : 'Not made yet. Make one now, or a forgotten owner PIN '
                                'cannot be reset.',
                    ),
                    trailing: OutlinedButton(
                      onPressed: () async {
                        await showResetKey(context, s.auth.newResetKey());
                        if (mounted) setState(() {});
                      },
                      child: Text(
                        s.auth.hasResetKey ? 'Make a new key' : 'Make a key',
                      ),
                    ),
                  ),
                ]),
                _section('Reading supplier bill photos', [
                  const Text(
                    'Bill photos are read by Claude, an AI service from '
                    'Anthropic. It needs an API key from console.anthropic.com '
                    'and an internet connection. Each bill costs a few rupees. '
                    'Everything else in Smart Kadai works without internet.',
                    style: TextStyle(color: KadaiColors.quiet),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _aiKey,
                          obscureText: !_showKey,
                          decoration: InputDecoration(
                            labelText: 'API key',
                            suffixIcon: IconButton(
                              onPressed: () =>
                                  setState(() => _showKey = !_showKey),
                              icon: Icon(
                                _showKey
                                    ? Icons.visibility_off
                                    : Icons.visibility,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      FilledButton(
                        onPressed: () {
                          s.repo.setSetting('ai_key', _aiKey.text.trim());
                          _snack('AI key saved');
                        },
                        child: const Text('Save key'),
                      ),
                    ],
                  ),
                ]),
                _section('Backup', [
                  const Text(
                    'Save a copy of all products, bills and purchases. '
                    'Do this every week and keep it on a pen drive.',
                    style: TextStyle(color: KadaiColors.quiet),
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton.icon(
                      onPressed: _backup,
                      icon: const Icon(Icons.save_alt),
                      label: const Text('Back up now'),
                    ),
                  ),
                ]),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
