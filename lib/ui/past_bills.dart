import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../data/shop_repository.dart';
import '../printing/bill_printer.dart';
import '../printing/escpos.dart';
import 'theme.dart';
import 'whatsapp.dart';

/// Recent bills. Tap one to print it again, send it on WhatsApp, or (owner
/// only) cancel it, which puts the stock back.
Future<void> showPastBills(BuildContext context, AppState s) =>
    showDialog<void>(
      context: context,
      builder: (context) => _PastBills(state: s),
    );

class _PastBills extends StatefulWidget {
  const _PastBills({required this.state});
  final AppState state;

  @override
  State<_PastBills> createState() => _PastBillsState();
}

class _PastBillsState extends State<_PastBills> {
  AppState get s => widget.state;

  static String _when(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')} '
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  bool get _canCancel => (s.user?.isOwner ?? false) && !s.isLinkedPhone;

  Future<void> _open(SaleSummary sale) async {
    final saved = s.savedBill(sale.id);
    if (saved == null) return;
    final cancel = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          '${t('Bill', 'பில்')} ${sale.billNo}'
          '${sale.cancelled ? ' · ${t('Cancelled', 'ரத்து')}' : ''}',
        ),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '${_when(sale.at)} · ${sale.mode}'
                  '${sale.customer.isEmpty ? '' : ' · ${sale.customer}'}',
                  style: const TextStyle(color: KadaiColors.quiet),
                ),
                const SizedBox(height: 8),
                for (final l in saved.bill.lines)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${billItemName(l, BillNames.fromCode(s.repo.setting('bill_names')))}  ${billQty(l)}',
                            style: const TextStyle(fontSize: 16),
                          ),
                        ),
                        Text(
                          rupees(l.total),
                          style: const TextStyle(fontSize: 16),
                        ),
                      ],
                    ),
                  ),
                if (saved.bill.discount > 0)
                  Text(
                    '${t('Discount', 'தள்ளுபடி')} - ${rupees(saved.bill.discount)}',
                    textAlign: TextAlign.right,
                  ),
                const Divider(),
                Text(
                  '${t('Total', 'மொத்தம்')} ${rupees(sale.total)}',
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          if (_canCancel && !sale.cancelled)
            TextButton(
              style: TextButton.styleFrom(foregroundColor: KadaiColors.danger),
              onPressed: () => Navigator.pop(context, true),
              child: Text(t('Cancel bill', 'பில் ரத்து')),
            ),
          if (!sale.cancelled) ...[
            TextButton(
              onPressed: () => sendBillOnWhatsApp(
                context,
                billText(
                  saved,
                  s.shopName,
                  gstMode: s.repo.gstMode,
                  names: BillNames.fromCode(s.repo.setting('bill_names')),
                ),
                phone: saved.bill.customerPhone,
              ),
              child: Text(t('WhatsApp', 'வாட்ஸ்அப்')),
            ),
            FilledButton.icon(
              onPressed: () => printBillShowingErrors(
                ScaffoldMessenger.of(context),
                s,
                saved,
              ),
              icon: const Icon(Icons.print_outlined),
              label: Text(t('Print again', 'மீண்டும் அச்சிடு')),
            ),
          ],
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('Close', 'மூடு')),
          ),
        ],
      ),
    );
    if (cancel != true || !mounted) return;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          t('Cancel bill ${sale.billNo}?', 'பில் ${sale.billNo} ரத்து?'),
        ),
        content: Text(
          t(
            'The items go back into stock'
                '${sale.mode == 'CREDIT' ? ' and ${rupees(sale.total)} comes off ${sale.customer}\'s credit' : ''}. '
                'Give back the money if it was paid.',
            'பொருட்கள் இருப்புக்கு திரும்பும். பணம் வாங்கியிருந்தால் திருப்பி கொடுக்கவும்.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(t('No', 'வேண்டாம்')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: KadaiColors.danger),
            onPressed: () => Navigator.pop(context, true),
            child: Text(t('Yes, cancel', 'ஆம், ரத்து')),
          ),
        ],
      ),
    );
    if (sure == true) {
      s.cancelSale(sale.id);
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final sales = s.repo.recentSales();
    return AlertDialog(
      title: Text(t('Past bills', 'பழைய பில்கள்')),
      content: SizedBox(
        width: 520,
        height: 480,
        child: sales.isEmpty
            ? Center(child: Text(t('No bills yet', 'பில் இல்லை')))
            : ListView.separated(
                itemCount: sales.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, i) {
                  final x = sales[i];
                  final style = TextStyle(
                    fontSize: 16,
                    decoration: x.cancelled ? TextDecoration.lineThrough : null,
                    color: x.cancelled ? KadaiColors.quiet : null,
                  );
                  return ListTile(
                    onTap: () => _open(x),
                    title: Text(
                      '${t('Bill', 'பில்')} ${x.billNo} · ${rupees(x.total)}',
                      style: style.copyWith(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      '${_when(x.at)} · ${x.mode} · ${x.items} ${t('items', 'பொருள்')}'
                      '${x.customer.isEmpty ? '' : ' · ${x.customer}'}'
                      '${x.cancelled ? ' · ${t('Cancelled', 'ரத்து')}' : ''}',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                  );
                },
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('Close', 'மூடு')),
        ),
      ],
    );
  }
}
