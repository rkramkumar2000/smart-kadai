import 'bill.dart';

/// How the shop deals with GST, chosen in Settings.
enum GstMode {
  /// Not registered: bills as before, no GST anywhere.
  off('OFF', 'Off'),

  /// Regular GST: tax worked out on every sale; tax invoice on request.
  regular('REGULAR', 'Regular GST'),

  /// Composition scheme: no tax on the bill, a line saying so, and the
  /// turnover for the quarterly return.
  composition('COMPOSITION', 'Composition');

  const GstMode(this.code, this.label);
  final String code;
  final String label;

  static GstMode fromCode(String c) =>
      values.firstWhere((m) => m.code == c, orElse: () => GstMode.off);
}

/// GST rates offered for products (percent). 0, 5 and 18 cover most
/// groceries since 22 September 2025; 40 is for tobacco and similar.
const gstRates = [0.0, 5.0, 18.0, 40.0];

/// The printed line for composition shops.
const compositionNote =
    'Composition taxable person, not eligible to collect tax on supplies';

double _r2(double v) => (v * 100).roundToDouble() / 100;

/// Tax inside an amount that includes GST at [rate] percent.
({double taxable, double tax}) gstInside(double amount, double rate) {
  if (rate <= 0) return (taxable: _r2(amount), tax: 0);
  final taxable = _r2(amount * 100 / (100 + rate));
  return (taxable: taxable, tax: _r2(amount - taxable));
}

/// One rate's totals on a bill or in a report. CGST and SGST are half each.
class GstRow {
  GstRow(this.rate, this.taxable, this.tax);
  final double rate;
  final double taxable;
  final double tax;
  double get cgst => _r2(tax / 2);
  double get sgst => _r2(tax - cgst);
}

/// What each line is worth after its share of the bill discount, which is
/// the amount GST is worked out on.
List<double> netLineAmounts(Bill b) {
  final sub = b.subtotal;
  final disc = b.subtotal - b.total;
  if (sub <= 0 || disc <= 0) return [for (final l in b.lines) l.total];
  final out = <double>[];
  var left = disc;
  for (final (i, l) in b.lines.indexed) {
    final share = i == b.lines.length - 1 ? left : _r2(disc * l.total / sub);
    left = _r2(left - share);
    out.add(_r2(l.total - share));
  }
  return out;
}

/// GST on a bill, one row per rate, lowest rate first.
List<GstRow> billGst(Bill b) {
  final net = netLineAmounts(b);
  final byRate = <double, (double, double)>{};
  for (final (i, l) in b.lines.indexed) {
    final g = gstInside(net[i], l.gstRate);
    final t = byRate[l.gstRate] ?? (0, 0);
    byRate[l.gstRate] = (_r2(t.$1 + g.taxable), _r2(t.$2 + g.tax));
  }
  final rates = byRate.keys.toList()..sort();
  return [for (final r in rates) GstRow(r, byRate[r]!.$1, byRate[r]!.$2)];
}

/// A GSTIN is 15 letters and digits: 2-digit state code, PAN, then 3 more.
bool isValidGstin(String g) =>
    RegExp(r'^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][0-9A-Z]Z[0-9A-Z]$')
        .hasMatch(g.trim().toUpperCase());
