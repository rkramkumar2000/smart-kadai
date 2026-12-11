import '../catalogue/product.dart';
import '../core/units.dart';

enum EntryMethod { voice, scan, typed, tap }

enum PaymentMode {
  cash('CASH', 'Cash'),
  upi('UPI', 'UPI'),
  credit('CREDIT', 'Credit');

  const PaymentMode(this.code, this.label);
  final String code;
  final String label;
}

/// One line on the bill.
class BillLine {
  BillLine({
    required this.product,
    required this.variant,
    required this.count,
    required this.enteredBy,
    this.spokenText,
    this.wholesale = false,
    this.price,
    this.gst,
  });

  final Product product;

  /// Null for a loose sale counted in the product's stock unit.
  final ProductVariant? variant;

  /// Number of [variant]s, or amount of the stock unit when loose.
  final double count;
  final EntryMethod enteredBy;
  final String? spokenText;

  /// Priced at the wholesale rate.
  final bool wholesale;

  /// A price the owner typed for this bill only. Null uses the list price.
  final double? price;

  /// The GST rate saved with a past bill. Null uses the product's rate.
  final double? gst;

  /// GST rate in percent for this line. The price includes it.
  double get gstRate => gst ?? product.gstRate;

  /// The list price for this line (retail or wholesale).
  double get listPrice =>
      variant?.priceFor(wholesale: wholesale) ??
      product.priceFor(wholesale: wholesale);

  double get unitPrice => price ?? listPrice;

  /// Same line at a price typed by the owner. Null goes back to the list.
  BillLine withPrice(double? p) => BillLine(
    product: product,
    variant: variant,
    count: count,
    enteredBy: enteredBy,
    spokenText: spokenText,
    wholesale: wholesale,
    price: p,
    gst: gst,
  );

  double get total => (unitPrice * count * 100).roundToDouble() / 100;

  /// What this line cost the shop, for profit reports.
  double get costTotal =>
      ((variant?.purchasePrice ?? product.purchasePrice) * count * 100)
          .roundToDouble() /
      100;

  /// How much the product's stock goes down, in its stock unit.
  /// 1 x Groundnut 250 GRAM with stock in KG reduces stock by 0.25.
  double get stockDelta => roundQty(count * (variant?.stockFactor ?? 1));

  /// "1 KG", "250 GRAM" or "0.75 KG (loose)".
  String get unitLabel => variant?.label ?? '${product.stockUnit.code} (loose)';

  /// "× 2" for counted lines, "0.75 KG" for loose lines.
  String get quantityLabel => variant == null
      ? product.stockUnit.format(count)
      : '× ${formatQty(count)}';

  BillLine withCount(double c) => BillLine(
    product: product,
    variant: variant,
    count: c,
    enteredBy: enteredBy,
    spokenText: spokenText,
    wholesale: wholesale,
    price: price,
    gst: gst,
  );

  BillLine withWholesale(bool w) => BillLine(
    product: product,
    variant: variant,
    count: count,
    enteredBy: enteredBy,
    spokenText: spokenText,
    wholesale: w,
    gst: gst,
  );

  BillLine withVariant(ProductVariant? v) => BillLine(
    product: product,
    variant: v,
    count: count,
    enteredBy: enteredBy,
    spokenText: spokenText,
    wholesale: wholesale,
    gst: gst,
  );
}

class Bill {
  final List<BillLine> lines = [];

  /// Wholesale bill: every line uses the wholesale price.
  bool wholesale = false;

  /// Switches the bill between retail and wholesale prices.
  void setWholesale(bool w) {
    wholesale = w;
    for (var i = 0; i < lines.length; i++) {
      lines[i] = lines[i].withWholesale(w);
    }
  }

  /// Rupees taken off the whole bill.
  double discount = 0;

  /// Print this bill as a GST tax invoice (regular GST shops, when the
  /// customer asks). GST is counted on every bill either way.
  bool gstBill = false;

  /// The customer's GSTIN on a tax invoice, if they gave one.
  String customerGstin = '';

  /// The customer the bill is for. Needed for credit (kadan) bills.
  String? customerId;
  String customerName = '';
  String customerPhone = '';

  /// Sum of the lines before discount.
  double get subtotal =>
      (lines.fold<double>(0, (s, l) => s + l.total) * 100).roundToDouble() /
      100;

  /// What the customer pays.
  double get total {
    final t = subtotal - discount;
    return t <= 0 ? 0 : (t * 100).roundToDouble() / 100;
  }

  /// Adds [line], merging with an identical product and variant already on
  /// the bill so repeated scans increase the count.
  void add(BillLine line) {
    if (line.wholesale != wholesale) line = line.withWholesale(wholesale);
    final i = lines.indexWhere(
      (l) =>
          l.product.id == line.product.id && l.variant?.id == line.variant?.id,
    );
    if (i >= 0) {
      lines[i] = lines[i].withCount(roundQty(lines[i].count + line.count));
    } else {
      lines.add(line);
    }
  }
}

/// A bill in progress as JSON, for held bills kept across restarts.
Map<String, Object?> billToJson(Bill b) => {
  'wholesale': b.wholesale,
  'discount': b.discount,
  'customerId': b.customerId,
  'customerName': b.customerName,
  'customerPhone': b.customerPhone,
  'gstBill': b.gstBill,
  'customerGstin': b.customerGstin,
  'lines': [
    for (final l in b.lines)
      {
        'product': l.product.id,
        'variant': l.variant?.id,
        'count': l.count,
        'by': l.enteredBy.name,
        'spoken': l.spokenText,
        'price': l.price,
      },
  ],
};

/// Reads [billToJson] back. Lines whose product is gone are left out.
Bill billFromJson(Map<String, dynamic> j, Map<String, Product> products) {
  final b = Bill()
    ..wholesale = j['wholesale'] == true
    ..discount = (j['discount'] as num? ?? 0).toDouble()
    ..customerId = j['customerId'] as String?
    ..customerName = j['customerName'] as String? ?? ''
    ..customerPhone = j['customerPhone'] as String? ?? ''
    ..gstBill = j['gstBill'] == true
    ..customerGstin = j['customerGstin'] as String? ?? '';
  for (final l in (j['lines'] as List? ?? const [])) {
    final m = l as Map<String, dynamic>;
    final p = products[m['product']];
    if (p == null) continue;
    final vid = m['variant'] as String?;
    final v = vid == null
        ? null
        : p.variants.where((v) => v.id == vid).firstOrNull;
    if (vid != null && v == null) continue;
    b.lines.add(
      BillLine(
        product: p,
        variant: v,
        count: (m['count'] as num).toDouble(),
        enteredBy: EntryMethod.values.firstWhere(
          (e) => e.name == m['by'],
          orElse: () => EntryMethod.tap,
        ),
        spokenText: m['spoken'] as String?,
        wholesale: b.wholesale,
        price: (m['price'] as num?)?.toDouble(),
      ),
    );
  }
  return b;
}
