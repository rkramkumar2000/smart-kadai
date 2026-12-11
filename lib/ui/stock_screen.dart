import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../catalogue/product.dart';
import '../core/units.dart';
import 'theme.dart';
import 'whatsapp.dart';

/// Stock levels, low-stock alerts, corrections with a reason, and history.
class StockScreen extends StatefulWidget {
  const StockScreen({super.key, required this.state});

  final AppState state;

  @override
  State<StockScreen> createState() => _StockScreenState();
}

class _StockScreenState extends State<StockScreen> {
  String _query = '';
  bool _lowOnly = false;

  AppState get s => widget.state;

  /// A plain order list the owner can send to a supplier.
  String _orderText(List<Product> items) {
    final b = StringBuffer('${s.shopName} order list:\n');
    for (final p in items) {
      final need = (p.minStock * 2 - p.stockQty).clamp(0, double.infinity);
      b.writeln(
        '- ${p.nameEn} (${p.nameTa}): ${formatQty(need.toDouble())} ${p.stockUnit.code}',
      );
    }
    return b.toString();
  }

  Future<void> _share(List<Product> items) =>
      sendOnWhatsApp(context, _orderText(items));

  Future<void> _correct(Product p) async {
    final countCtl = TextEditingController(text: formatQty(p.stockQty));
    var reason = 'Counted again';
    final result = await showDialog<double>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text('Correct stock: ${p.nameEn}'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Now: ${p.stockUnit.format(p.stockQty)}',
                  style: const TextStyle(color: KadaiColors.quiet),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: countCtl,
                  autofocus: true,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: 'Actual stock (${p.stockUnit.code})',
                  ),
                ),
                const SizedBox(height: 12),
                const Text('Reason · காரணம்'),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final r in const [
                      'Counted again',
                      'Spoiled',
                      'Returned',
                      'Own use',
                      'Opening stock',
                    ])
                      ChoiceChip(
                        label: Text(r),
                        selected: reason == r,
                        onSelected: (_) => setLocal(() => reason = r),
                      ),
                  ],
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
                final v = double.tryParse(countCtl.text.trim());
                if (v == null || v < 0) return;
                Navigator.pop(context, v);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    // The dialog still uses its text boxes while it closes, so they are
    // left for Dart to clean up instead of being disposed here.
    if (result == null) return;
    final delta = roundQty(result - p.stockQty);
    if (delta != 0) s.adjustStock(p, delta, reason);
  }

  /// Opening stock, or a monthly count: type what is on the shelf for
  /// each product. Products left empty are not changed.
  Future<void> _countAll() async {
    final changed = await Navigator.of(context).push<int>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => CountStockPage(state: s),
      ),
    );
    if (!mounted || changed == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          changed == 0
              ? 'No stock changed'
              : 'Stock saved for $changed products',
          style: const TextStyle(fontSize: 15),
        ),
      ),
    );
  }

  Future<void> _history(Product p) async {
    final rows = s.repo.stockHistory(p.id);
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Stock history: ${p.nameEn}'),
        content: SizedBox(
          width: 520,
          height: 420,
          child: rows.isEmpty
              ? const Center(child: Text('No changes yet'))
              : ListView(
                  children: [
                    for (final m in rows)
                      ListTile(
                        dense: true,
                        leading: Icon(
                          m.delta >= 0
                              ? Icons.arrow_upward
                              : Icons.arrow_downward,
                          color: m.delta >= 0
                              ? KadaiColors.green
                              : KadaiColors.danger,
                        ),
                        title: Text(
                          '${m.delta >= 0 ? '+' : ''}${p.stockUnit.format(m.delta)} · ${_type(m.type)}',
                        ),
                        subtitle: Text(
                          '${_when(m.at)}${m.note.isEmpty ? '' : ' · ${m.note}'}',
                        ),
                      ),
                  ],
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  static String _type(String t) => switch (t) {
    'SALE' => 'Sale',
    'PURCHASE' => 'Purchase',
    'CORRECTION' => 'Correction',
    'CANCEL' => 'Bill cancelled',
    _ => t,
  };

  static String _when(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')} '
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final low = s.lowStock;
        final out = low.where((p) => p.stockQty <= 0).length;
        final q = _query.trim().toLowerCase();
        final rows = (_lowOnly ? low : s.activeProducts).where((p) {
          if (q.isEmpty) return true;
          return p.nameEn.toLowerCase().contains(q) ||
              p.nameTanglish.toLowerCase().contains(q) ||
              p.nameTa.contains(_query.trim()) ||
              p.code.toLowerCase().contains(q);
        }).toList();
        final value = s.activeProducts.fold<double>(
          0,
          (sum, p) => sum + (p.stockQty > 0 ? p.stockQty * p.purchasePrice : 0),
        );
        final narrow = isNarrow(context);
        _narrow = narrow;
        final gap = SizedBox(width: narrow ? 8 : 14);
        return Padding(
          padding: screenPadding(context),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const TwoLang('Stock', 'இருப்பு', size: 24),
              const SizedBox(height: 14),
              Row(
                children: [
                  _tile(
                    'Running low · குறைவு',
                    '${low.length - out} items',
                    KadaiColors.warnTint,
                    KadaiColors.warnInk,
                    () => setState(() => _lowOnly = true),
                  ),
                  gap,
                  _tile(
                    'Out of stock · இல்லை',
                    '$out items',
                    const Color(0xFFFDECE7),
                    KadaiColors.danger,
                    () => setState(() => _lowOnly = true),
                  ),
                  gap,
                  _tile(
                    'Stock value at cost',
                    s.user?.canSeeProfit == true ? rupees(value) : '—',
                    Colors.white,
                    KadaiColors.quiet,
                    null,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              ScreenHeader(
                title: TextField(
                  style: const TextStyle(fontSize: 17),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Search product',
                  ),
                  onChanged: (v) => setState(() => _query = v),
                ),
                actions: [
                  FilterChip(
                    label: const Text('Only low stock'),
                    selected: _lowOnly,
                    onSelected: (v) => setState(() => _lowOnly = v),
                  ),
                  if (s.user?.canCorrectStock ?? false)
                    OutlinedButton.icon(
                      onPressed: _countAll,
                      icon: const Icon(Icons.fact_check_outlined),
                      label: const Text('Count stock · எண்ணு'),
                    ),
                  FilledButton.icon(
                    onPressed: low.isEmpty ? null : () => _share(low),
                    icon: const Icon(Icons.send),
                    label: Text(
                      narrow
                          ? 'Order list on WhatsApp'
                          : 'Send order list on WhatsApp',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: Card(
                  clipBehavior: Clip.antiAlias,
                  child: rows.isEmpty
                      ? const Center(
                          child: Text(
                            'Nothing here',
                            style: TextStyle(
                              fontSize: 17,
                              color: KadaiColors.quiet,
                            ),
                          ),
                        )
                      : ListView.separated(
                          itemCount: rows.length,
                          separatorBuilder: (_, _) => const Divider(
                            height: 1,
                            color: Color(0xFFE8EBE4),
                          ),
                          itemBuilder: (context, i) {
                            final p = rows[i];
                            final color = p.stockQty <= 0
                                ? KadaiColors.danger
                                : p.isLowStock
                                ? KadaiColors.warn
                                : KadaiColors.ink;
                            if (narrow) return _phoneRow(p, color);
                            return Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 8,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    flex: 4,
                                    child: TwoLang(p.nameEn, p.nameTa),
                                  ),
                                  Expanded(
                                    flex: 2,
                                    child: Text(
                                      p.stockUnit.format(p.stockQty),
                                      style: TextStyle(
                                        fontSize: 17,
                                        fontWeight: FontWeight.w700,
                                        color: color,
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    flex: 2,
                                    child: Text(
                                      'Alert below ${p.stockUnit.format(p.minStock)}',
                                      style: const TextStyle(
                                        color: KadaiColors.quiet,
                                      ),
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: () => _history(p),
                                    child: const Text('History'),
                                  ),
                                  if (s.user?.canCorrectStock ?? false)
                                    OutlinedButton(
                                      onPressed: () => _correct(p),
                                      child: const Text('Correct'),
                                    ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  bool _narrow = false;

  /// One product on a phone: name and stock, then the buttons.
  Widget _phoneRow(Product p, Color color) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 8, 8, 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: TwoLang(p.nameEn, p.nameTa)),
            Text(
              p.stockUnit.format(p.stockQty),
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ],
        ),
        Row(
          children: [
            Expanded(
              child: Text(
                'Alert below ${p.stockUnit.format(p.minStock)}',
                style: const TextStyle(color: KadaiColors.quiet),
              ),
            ),
            TextButton(
              onPressed: () => _history(p),
              child: const Text('History'),
            ),
            if (s.user?.canCorrectStock ?? false)
              TextButton(
                onPressed: () => _correct(p),
                child: const Text('Correct'),
              ),
          ],
        ),
      ],
    ),
  );

  Widget _tile(
    String label,
    String value,
    Color bg,
    Color ink,
    VoidCallback? onTap,
  ) => Expanded(
    child: Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: KadaiColors.line),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.all(_narrow ? 10 : 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: ink,
                  fontWeight: FontWeight.w600,
                  fontSize: _narrow ? 12.5 : null,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: _narrow ? 19 : 28,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// One page to type the stock of every product: for the first day
/// (opening stock) or a stock count. Products left empty are not changed.
class CountStockPage extends StatefulWidget {
  const CountStockPage({super.key, required this.state});

  final AppState state;

  @override
  State<CountStockPage> createState() => _CountStockPageState();
}

class _CountStockPageState extends State<CountStockPage> {
  late final List<Product> _products = widget.state.activeProducts;
  late final Map<String, TextEditingController> _boxes = {
    for (final p in _products) p.id: TextEditingController(),
  };
  String _reason = 'Opening stock';
  String _query = '';

  @override
  void dispose() {
    for (final c in _boxes.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() {
    final counted = <String, double>{};
    for (final e in _boxes.entries) {
      final v = double.tryParse(e.value.text.trim());
      if (v != null && v >= 0) counted[e.key] = v;
    }
    Navigator.of(context).pop(widget.state.countStock(counted, _reason));
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final rows = _products
        .where(
          (p) =>
              q.isEmpty ||
              p.nameEn.toLowerCase().contains(q) ||
              p.nameTanglish.toLowerCase().contains(q) ||
              p.nameTa.contains(_query.trim()),
        )
        .toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Count stock · இருப்பு எண்ணு'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.icon(
              onPressed: _save,
              icon: const Icon(Icons.check),
              label: const Text('Save · சேமி'),
            ),
          ),
        ],
      ),
      body: Padding(
        padding: screenPadding(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Type what is on the shelf now. Leave a box empty to keep '
              'that product as it is.',
              style: TextStyle(fontSize: 16, color: KadaiColors.quiet),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final r in const ['Opening stock', 'Counted again'])
                  ChoiceChip(
                    label: Text(r),
                    selected: _reason == r,
                    onSelected: (_) => setState(() => _reason = r),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              style: const TextStyle(fontSize: 17),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Search product',
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: Card(
                clipBehavior: Clip.antiAlias,
                child: ListView.separated(
                  itemCount: rows.length,
                  separatorBuilder: (_, _) =>
                      const Divider(height: 1, color: Color(0xFFE8EBE4)),
                  itemBuilder: (context, i) {
                    final p = rows[i];
                    return Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      child: Row(
                        children: [
                          Expanded(child: TwoLang(p.nameEn, p.nameTa)),
                          SizedBox(
                            width: 150,
                            child: TextField(
                              key: ValueKey('count-${p.id}'),
                              controller: _boxes[p.id],
                              textAlign: TextAlign.right,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              style: const TextStyle(fontSize: 18),
                              decoration: InputDecoration(
                                hintText: formatQty(p.stockQty),
                                suffixText: p.stockUnit.code,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
