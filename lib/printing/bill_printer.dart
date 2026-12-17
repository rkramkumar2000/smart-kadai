import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart'
    show ScaffoldMessengerState, SnackBar, Text, TextStyle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../app_state.dart';
import '../billing/bill.dart';
import '../billing/gst.dart';
import '../core/units.dart';
import 'escpos.dart';

/// Paper sizes for the bill: thermal rolls or a normal A5 sheet.
enum BillPaper {
  roll58('58mm', '58 mm roll'),
  roll80('80mm', '80 mm roll'),
  a5('A5', 'A5 sheet');

  const BillPaper(this.code, this.label);
  final String code;
  final String label;

  static BillPaper fromCode(String c) =>
      values.firstWhere((p) => p.code == c, orElse: () => BillPaper.roll80);

  PdfPageFormat get format => switch (this) {
    BillPaper.roll58 => PdfPageFormat.roll57,
    BillPaper.roll80 => PdfPageFormat.roll80,
    BillPaper.a5 => PdfPageFormat.a5,
  };
}

/// Which product names the printed bill shows.
enum BillNames {
  both('both', 'Tamil + English'),
  tamil('ta', 'Tamil · தமிழ்'),
  english('en', 'English');

  const BillNames(this.code, this.label);
  final String code;
  final String label;

  static BillNames fromCode(String c) =>
      values.firstWhere((n) => n.code == c, orElse: () => BillNames.both);

  /// The name to print for a product.
  String pick(String en, String ta) {
    if (ta.trim().isEmpty) return en;
    return switch (this) {
      BillNames.both => '$en $ta',
      BillNames.tamil => ta,
      BillNames.english => en,
    };
  }
}

/// Shop details printed at the top of every bill.
class ShopHeader {
  ShopHeader({
    required this.name,
    this.address = '',
    this.phone = '',
    this.gstin = '',
    this.footer = 'Thank you. Visit again!',
    this.upiId = '',
    this.gstMode = GstMode.off,
    this.names = BillNames.both,
  });

  final String name;
  final String address;
  final String phone;
  final String gstin;
  final String footer;

  /// Printed as a QR code on credit bills so the customer can pay later.
  final String upiId;

  /// Regular GST prints tax invoices when asked; composition prints its
  /// line on every bill.
  final GstMode gstMode;

  /// Product names on the bill: Tamil, English or both.
  final BillNames names;

  /// This bill prints as a GST tax invoice.
  bool taxInvoice(SavedBill b) => gstMode == GstMode.regular && b.bill.gstBill;
}

/// Builds the customer bill as a PDF. Product names are printed in English,
/// which every thermal printer driver renders correctly.
///
/// [printer] is the page the printer driver reports, when known. On a
/// thermal roll the bill takes the driver's paper width and printable
/// margins, so nothing is cut off at the edges (an 80 mm TVS, Epson or
/// similar printer prints only 72 mm of its 80 mm roll, a 58 mm one 48 mm).
Future<Uint8List> buildBillPdf(
  SavedBill b,
  ShopHeader shop,
  BillPaper paper, {
  double? balanceDue,
  PdfPageFormat? printer,
}) async {
  final doc = pw.Document();
  final narrow = paper == BillPaper.roll58;
  final small = pw.TextStyle(fontSize: narrow ? 7 : 8);
  final body = pw.TextStyle(fontSize: narrow ? 8 : 9);
  final bold = pw.TextStyle(
    fontSize: narrow ? 8 : 9,
    fontWeight: pw.FontWeight.bold,
  );
  String money(double v) =>
      'Rs.${v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2)}';
  final d = b.at;
  final when =
      '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year} '
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  final (format, margin) = billPage(paper, printer);
  final tax = shop.taxInvoice(b);

  final children = <pw.Widget>[
    pw.Text(
      shop.name,
      textAlign: pw.TextAlign.center,
      style: pw.TextStyle(
        fontSize: narrow ? 11 : 13,
        fontWeight: pw.FontWeight.bold,
      ),
    ),
    if (shop.address.isNotEmpty)
      pw.Text(shop.address, textAlign: pw.TextAlign.center, style: small),
    if (shop.phone.isNotEmpty)
      pw.Text(
        'Ph: ${shop.phone}',
        textAlign: pw.TextAlign.center,
        style: small,
      ),
    if (shop.gstin.isNotEmpty)
      pw.Text(
        'GSTIN: ${shop.gstin}',
        textAlign: pw.TextAlign.center,
        style: small,
      ),
    if (tax)
      pw.Text('TAX INVOICE', textAlign: pw.TextAlign.center, style: bold),
    if (shop.gstMode == GstMode.composition) ...[
      pw.Text('BILL OF SUPPLY', textAlign: pw.TextAlign.center, style: bold),
      pw.Text(compositionNote, textAlign: pw.TextAlign.center, style: small),
    ],
    pw.Divider(thickness: 0.5),
    pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        pw.Text('Bill ${b.label}', style: bold),
        pw.Text(when, style: small),
      ],
    ),
    if (b.cashier.isNotEmpty) pw.Text('By ${b.cashier}', style: small),
    if (b.bill.customerName.isNotEmpty)
      pw.Text('Customer: ${_latin(b.bill.customerName)}', style: body),
    if (tax && b.bill.customerGstin.isNotEmpty)
      pw.Text('Customer GSTIN: ${b.bill.customerGstin}', style: body),
    pw.Divider(thickness: 0.5),
    for (final l in b.bill.lines)
      pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 2),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Text(billItemName(l, BillNames.english), style: body),
            if (tax)
              pw.Text(
                '  ${l.product.hsn.isEmpty ? '' : 'HSN ${l.product.hsn} - '}GST ${formatQty(l.gstRate)}%',
                style: small,
              ),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  '  ${l.variant == null ? l.product.stockUnit.format(l.count) : formatQty(l.count)}'
                  ' x ${money(l.unitPrice)}',
                  style: small,
                ),
                pw.Text(money(l.total), style: body),
              ],
            ),
          ],
        ),
      ),
    pw.Divider(thickness: 0.5),
    if (b.bill.discount > 0) ...[
      pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text('Subtotal', style: body),
          pw.Text(money(b.bill.subtotal), style: body),
        ],
      ),
      pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text('Discount', style: body),
          pw.Text('- ${money(b.bill.discount)}', style: body),
        ],
      ),
    ],
    pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        pw.Text(
          'TOTAL',
          style: pw.TextStyle(
            fontSize: narrow ? 10 : 12,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
        pw.Text(
          money(b.bill.total),
          style: pw.TextStyle(
            fontSize: narrow ? 10 : 12,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
      ],
    ),
    pw.Text(
      '${b.bill.lines.length} items - Paid by ${b.mode.label}',
      style: small,
    ),
    if (tax) ...[
      pw.Divider(thickness: 0.5),
      for (final g in billGst(b.bill))
        pw.Text(
          'GST ${formatQty(g.rate)}%: taxable ${money(g.taxable)}, '
          'CGST ${money(g.cgst)}, SGST ${money(g.sgst)}',
          style: small,
        ),
      pw.Text(
        'Total GST ${money(billGst(b.bill).fold(0.0, (t, g) => t + g.tax))} (included in prices)',
        style: small,
      ),
    ],
    if (balanceDue != null && balanceDue > 0)
      pw.Text('Total due now: ${money(balanceDue)}', style: bold),
    if (shop.upiId.isNotEmpty && b.mode == PaymentMode.credit) ...[
      pw.SizedBox(height: 6),
      pw.Center(
        child: pw.BarcodeWidget(
          barcode: pw.Barcode.qrCode(),
          data:
              'upi://pay?pa=${Uri.encodeComponent(shop.upiId)}'
              '&pn=${Uri.encodeComponent(shop.name)}&cu=INR',
          width: narrow ? 70 : 90,
          height: narrow ? 70 : 90,
        ),
      ),
      pw.Text(
        'Pay by UPI: ${shop.upiId}',
        textAlign: pw.TextAlign.center,
        style: small,
      ),
    ],
    pw.SizedBox(height: 6),
    pw.Text(shop.footer, textAlign: pw.TextAlign.center, style: small),
  ];

  if (format.height.isFinite) {
    // A long bill flows onto the next page instead of being cut off at the
    // end of the paper length set in the printer driver.
    doc.addPage(
      pw.MultiPage(
        pageFormat: format,
        margin: margin,
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        build: (_) => children,
      ),
    );
  } else {
    // Page as long as the bill.
    doc.addPage(
      pw.Page(
        pageFormat: format,
        margin: margin,
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }
  return doc.save();
}

/// Builds the bill for a thermal roll as a PDF that holds a picture of the
/// bill, drawn with the PC's or phone's own fonts. Printer drivers then
/// print Tamil names correctly, which they do not do with PDF text.
/// A long bill is split across pages when the driver's paper has a fixed
/// length.
Future<Uint8List> buildBillPicturePdf(
  SavedBill b,
  ShopHeader shop,
  BillPaper paper, {
  double? balanceDue,
  PdfPageFormat? printer,
}) async {
  final roll = paper == BillPaper.a5 ? BillPaper.roll80 : paper;
  final img = await drawBill(b, shop, rollDots(roll), balanceDue: balanceDue);
  final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  final rgba = data!.buffer.asUint8List();
  final (format, margin) = billPage(roll, printer);
  final inner = format.width - margin.horizontal;
  final scale = inner / img.width; // points per dot
  var rowsPerPage = img.height;
  if (format.height.isFinite) {
    final usable = format.height - margin.vertical;
    rowsPerPage = (usable / scale).floor().clamp(1, img.height);
  }
  final doc = pw.Document();
  for (var top = 0; top < img.height; top += rowsPerPage) {
    final rows = (img.height - top).clamp(0, rowsPerPage);
    final slice = Uint8List.sublistView(
      rgba,
      top * img.width * 4,
      (top + rows) * img.width * 4,
    );
    final page = format.height.isFinite
        ? format
        : PdfPageFormat(format.width, rows * scale + margin.vertical);
    doc.addPage(
      pw.Page(
        pageFormat: page,
        margin: margin,
        build: (_) => pw.Align(
          alignment: pw.Alignment.topLeft,
          child: pw.Image(
            pw.RawImage(bytes: slice, width: img.width, height: rows),
            width: inner,
            height: rows * scale,
            dpi: 203,
          ),
        ),
      ),
    );
  }
  return doc.save();
}

/// Page size and margins for the bill.
///
/// Thermal printers print only the middle of the roll: 72 mm of an 80 mm
/// roll and 48 mm of a 58 mm roll. Without a driver page the bill keeps
/// to that width. With one, it uses the driver's width and margins.
(PdfPageFormat, pw.EdgeInsets) billPage(
  BillPaper paper,
  PdfPageFormat? printer,
) {
  const mm = PdfPageFormat.mm;
  if (paper == BillPaper.a5) {
    return (
      PdfPageFormat.a5.copyWith(
        marginLeft: 0,
        marginRight: 0,
        marginTop: 0,
        marginBottom: 0,
      ),
      const pw.EdgeInsets.all(24),
    );
  }
  final rollWidth = paper == BillPaper.roll58 ? 58 * mm : 80 * mm;
  final printable = paper == BillPaper.roll58 ? 48 * mm : 72 * mm;
  var width = rollWidth;
  var left = (rollWidth - printable) / 2;
  var right = left;
  var height = double.infinity;
  // Use the driver's page when it is a roll of about this size, not an A4
  // sheet from a normal printer or a driver left on its default paper.
  if (printer != null &&
      printer.width.isFinite &&
      printer.width >= 40 * mm &&
      printer.width <= 90 * mm) {
    width = printer.width;
    left = printer.marginLeft > 1 * mm ? printer.marginLeft : 1.5 * mm;
    right = printer.marginRight > 1 * mm ? printer.marginRight : 1.5 * mm;
    if (printer.height.isFinite && printer.height >= 100 * mm) {
      height = printer.height;
    }
  }
  return (
    PdfPageFormat(width, height),
    pw.EdgeInsets.fromLTRB(left, 3 * mm, right, 3 * mm),
  );
}

/// Prints the bill. When a bill printer is chosen in Settings it prints
/// straight away with no window; otherwise the Windows print dialog opens
/// (pick the thermal printer, or "Microsoft Print to PDF" to save it).
Future<bool> printBill(
  AppState s,
  SavedBill b, {
  void Function(String)? notice,
}) async {
  if (s.repo.setting('print_direct') == '1') {
    await printBillEscpos(s, b, notice: notice);
    return true;
  }
  final name = s.repo.setting('bill_printer');
  if (name.isNotEmpty) {
    try {
      final printer = (await Printing.listPrinters())
          .where((p) => p.name == name || p.url == name)
          .firstOrNull;
      if (printer != null) return await _print(s, b, printer);
    } on Object {
      // Printer gone or driver error: let the owner pick one.
    }
  }
  return _print(s, b, null);
}

/// Prints straight to the chosen bill printer, or the PC's default
/// printer, with no dialog. For bills sent by staff phones.
Future<bool> printBillDirect(AppState s, SavedBill b) async {
  if (s.repo.setting('print_direct') == '1' ||
      s.repo.setting('bill_printer').isNotEmpty) {
    return printBill(s, b);
  }
  try {
    final printers = await Printing.listPrinters();
    final def = printers.where((p) => p.isDefault).firstOrNull;
    if (def != null) return await _print(s, b, def);
  } on Object {
    // Fall back to the dialog.
  }
  return _print(s, b, null);
}

Future<bool> _print(AppState s, SavedBill b, Printer? printer) {
  final paper = BillPaper.fromCode(s.repo.setting('bill_paper', '80mm'));
  final roll = paper != BillPaper.a5;
  final cid = b.bill.customerId;
  final due = cid == null ? null : s.customers.byId(cid)?.balance;
  // Thermal printers: keep the paper set in the printer driver. Asking the
  // driver for a roll of no fixed length makes some drivers fall back to
  // A4 or print nothing.
  final format = roll
      ? PdfPageFormat(
          paper == BillPaper.roll58
              ? 58 * PdfPageFormat.mm
              : 80 * PdfPageFormat.mm,
          297 * PdfPageFormat.mm,
        )
      : paper.format;
  Future<Uint8List> layout(PdfPageFormat f) async {
    if (roll) {
      try {
        // A picture of the bill, so Tamil names print.
        return await buildBillPicturePdf(
          b,
          shopHeader(s),
          paper,
          balanceDue: due,
          printer: f,
        );
      } on Object {
        // Fall back to the English text bill below.
      }
    }
    return buildBillPdf(
      b,
      shopHeader(s),
      paper,
      balanceDue: due,
      printer: roll ? f : null,
    );
  }

  if (printer != null) {
    return Future.value(
      Printing.directPrintPdf(
        printer: printer,
        name: 'Bill ${b.label}',
        format: format,
        usePrinterSettings: roll,
        onLayout: layout,
      ),
    );
  }
  return Printing.layoutPdf(
    name: 'Bill ${b.label}',
    format: format,
    usePrinterSettings: roll,
    onLayout: layout,
  );
}

/// The shop details from Settings, for the top of the bill.
ShopHeader shopHeader(AppState s) => ShopHeader(
  name: s.shopName,
  address: s.repo.setting('shop_address'),
  phone: s.repo.setting('shop_phone'),
  gstin: s.repo.setting('shop_gstin'),
  footer: s.repo.setting('bill_footer', 'Thank you. Visit again!'),
  upiId: s.repo.setting('upi_id'),
  gstMode: s.repo.gstMode,
  names: BillNames.fromCode(s.repo.setting('bill_names')),
);

/// Printer fonts have only English letters; other letters become "?".
String _latin(String t) => t.replaceAll(RegExp(r'[^\x20-\x7E]'), '?');

/// The bill as a WhatsApp message, in English and Tamil.
String billText(
  SavedBill b,
  String shopName, {
  GstMode gstMode = GstMode.off,
  BillNames names = BillNames.both,
}) {
  String money(double v) => v == v.roundToDouble()
      ? '₹${v.toStringAsFixed(0)}'
      : '₹${v.toStringAsFixed(2)}';
  final d = b.at;
  final out = StringBuffer()
    ..writeln('*$shopName*')
    ..writeln(
      'Bill ${b.label} · ${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}',
    )
    ..writeln();
  for (final l in b.bill.lines) {
    out.writeln('${billItemName(l, names)}: ${billQty(l)} = ${money(l.total)}');
  }
  out.writeln();
  if (b.bill.discount > 0) {
    out.writeln('Discount: -${money(b.bill.discount)}');
  }
  if (gstMode == GstMode.regular && b.bill.gstBill) {
    for (final g in billGst(b.bill)) {
      out.writeln(
        'GST ${formatQty(g.rate)}%: CGST ${money(g.cgst)} + SGST ${money(g.sgst)}',
      );
    }
    if (b.bill.customerGstin.isNotEmpty) {
      out.writeln('Customer GSTIN: ${b.bill.customerGstin}');
    }
  }
  out
    ..writeln('*Total · மொத்தம்: ${money(b.bill.total)}* (${b.mode.label})')
    ..write('நன்றி · Thank you');
  return out.toString();
}

/// Prints the bill and shows any printer problem at the bottom of the
/// screen instead of failing silently.
Future<void> printBillShowingErrors(
  ScaffoldMessengerState messenger,
  AppState s,
  SavedBill b,
) async {
  try {
    await printBill(
      s,
      b,
      notice: (m) => messenger.showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 8),
          content: Text(m, style: const TextStyle(fontSize: 15)),
        ),
      ),
    );
  } on Object catch (e) {
    messenger.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 8),
        content: Text(
          'Bill not printed: $e',
          style: const TextStyle(fontSize: 15),
        ),
      ),
    );
  }
}
