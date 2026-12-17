import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../app_state.dart';
import '../billing/bill.dart';
import '../billing/gst.dart';
import '../core/units.dart';
import 'bill_printer.dart';
import 'pc_printer.dart';

/// Direct printing for thermal printers (TVS, Epson, Retsol and most
/// others) in their own ESC/POS language: no print window, the paper is
/// cut after each bill, and Tamil names print because the bill is drawn
/// as a picture with the PC's or phone's own fonts.

/// Printable dots across the roll at 203 dpi: 576 for 80 mm, 384 for 58 mm.
int rollDots(BillPaper paper) => paper == BillPaper.roll58 ? 384 : 576;

String _money(double v) =>
    '₹${v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2)}';

const _windowsFonts = ['Segoe UI', 'Nirmala UI', 'Latha', 'Arial Unicode MS'];

/// Draws the bill [dots] wide, black on white, with Tamil and English names.
Future<ui.Image> drawBill(
  SavedBill b,
  ShopHeader shop,
  int dots, {
  double? balanceDue,
  List<String>? fonts,
}) async {
  // Text size: 1 on an 80 mm roll; a little larger than in proportion on
  // a 58 mm roll, so it stays easy to read.
  final k = dots >= 576 ? dots / 576 : (dots / 576) * 1.2;
  final pad = 4 * k;
  final width = dots - 2 * pad;
  // Windows: Segoe UI for English, Nirmala UI (or the older Latha) for
  // Tamil. Phones pick their own Tamil font.
  fonts ??= Platform.isWindows ? _windowsFonts : null;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, dots.toDouble(), 20000),
    Paint()..color = const Color(0xFFFFFFFF),
  );
  var y = 6 * k;

  TextPainter text(
    String s,
    double size, {
    bool bold = false,
    TextAlign align = TextAlign.left,
    double? max,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: s,
        style: TextStyle(
          color: const Color(0xFF000000),
          fontSize: size * k,
          height: 1.15,
          fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
          // Normally the PC's or phone's own fonts, which include Tamil.
          fontFamily: fonts?.first,
          fontFamilyFallback: fonts,
        ),
      ),
      textAlign: align,
      textDirection: TextDirection.ltr,
    )..layout(minWidth: max ?? width, maxWidth: max ?? width);
    return tp;
  }

  void line(
    String s,
    double size, {
    bool bold = false,
    TextAlign align = TextAlign.left,
  }) {
    final tp = text(s, size, bold: bold, align: align);
    tp.paint(canvas, Offset(pad, y));
    y += tp.height;
  }

  /// [s] laid out on one line at its natural width.
  TextPainter measure(String s, double size, {bool bold = false}) {
    final tp = text(s, size, bold: bold, max: width * 4);
    return TextPainter(text: tp.text, textDirection: TextDirection.ltr)
      ..layout();
  }

  /// Left text and right text on one row, both from the top of the row;
  /// the left side wraps.
  void row(String left, String right, double size, {bool bold = false}) {
    final r = measure(right, size, bold: bold);
    final l = text(left, size, bold: bold, max: width - r.width - 10 * k);
    l.paint(canvas, Offset(pad, y));
    r.paint(canvas, Offset(pad + width - r.width, y));
    y += l.height > r.height ? l.height : r.height;
  }

  void rule() {
    y += 5 * k;
    canvas.drawRect(
      Rect.fromLTWH(pad, y, width, 2 * k < 1 ? 1 : 2 * k),
      Paint()..color = const Color(0xFF000000),
    );
    y += 8 * k;
  }

  line(shop.name, 34, bold: true, align: TextAlign.center);
  if (shop.address.isNotEmpty) line(shop.address, 22, align: TextAlign.center);
  if (shop.phone.isNotEmpty) {
    line('Ph: ${shop.phone}', 22, align: TextAlign.center);
  }
  if (shop.gstin.isNotEmpty) {
    line('GSTIN: ${shop.gstin}', 22, align: TextAlign.center);
  }
  final tax = shop.taxInvoice(b);
  if (tax) line('TAX INVOICE', 26, bold: true, align: TextAlign.center);
  if (shop.gstMode == GstMode.composition) {
    line('BILL OF SUPPLY', 26, bold: true, align: TextAlign.center);
    line(compositionNote, 20, align: TextAlign.center);
  }
  rule();
  final d = b.at;
  final when =
      '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year} '
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  row('Bill ${b.label}', when, 24, bold: true);
  if (b.cashier.isNotEmpty) line('By ${b.cashier}', 20);
  if (b.bill.customerName.isNotEmpty) {
    line('Customer: ${b.bill.customerName}', 24);
  }
  if (tax && b.bill.customerGstin.isNotEmpty) {
    line('Customer GSTIN: ${b.bill.customerGstin}', 22);
  }
  rule();
  // One row per item: name, then "2 x ₹40", then the line total, in
  // columns so every total sits beside its own item.
  final qtys = [for (final l in b.bill.lines) billQty(l)];
  final totals = [for (final l in b.bill.lines) _money(l.total)];
  double widest(List<String> list) => list.fold(
    0.0,
    (m, t) => measure(t, 24).width > m ? measure(t, 24).width : m,
  );
  final qw = widest(qtys), tw = widest(totals);
  final gap = 14 * k;
  for (var i = 0; i < b.bill.lines.length; i++) {
    final l = b.bill.lines[i];
    final n = text(
      billItemName(l, shop.names),
      24,
      max: width - qw - tw - 2 * gap,
    );
    final q = measure(qtys[i], 24);
    final t = measure(totals[i], 24);
    n.paint(canvas, Offset(pad, y));
    q.paint(canvas, Offset(pad + width - tw - gap - q.width, y));
    t.paint(canvas, Offset(pad + width - t.width, y));
    y += n.height > q.height ? n.height : q.height;
    if (tax) {
      line(
        '   ${l.product.hsn.isEmpty ? '' : 'HSN ${l.product.hsn} · '}GST ${formatQty(l.gstRate)}%',
        20,
      );
    }
    y += 4 * k;
  }
  rule();
  if (b.bill.discount > 0) {
    row('Subtotal', _money(b.bill.subtotal), 24);
    row('Discount', '- ${_money(b.bill.discount)}', 24);
  }
  row('TOTAL', _money(b.bill.total), 34, bold: true);
  line('${b.bill.lines.length} items · ${b.mode.label}', 20);
  if (tax) {
    rule();
    final rows = billGst(b.bill);
    for (final g in rows) {
      row('GST ${formatQty(g.rate)}% on ${_money(g.taxable)}', '', 20);
      row('   CGST ${formatQty(g.rate / 2)}%', _money(g.cgst), 20);
      row('   SGST ${formatQty(g.rate / 2)}%', _money(g.sgst), 20);
    }
    row(
      'Total GST (included)',
      _money(rows.fold(0.0, (t, g) => t + g.tax)),
      22,
      bold: true,
    );
  }
  if (balanceDue != null && balanceDue > 0) {
    line('Total due now: ${_money(balanceDue)}', 24, bold: true);
  }
  if (shop.upiId.isNotEmpty && b.mode == PaymentMode.credit) {
    y += 8 * k;
    final side = 200 * k;
    canvas.save();
    canvas.translate((dots - side) / 2, y);
    QrPainter(
      data:
          'upi://pay?pa=${Uri.encodeComponent(shop.upiId)}'
          '&pn=${Uri.encodeComponent(shop.name)}&cu=INR',
      version: QrVersions.auto,
      gapless: true,
    ).paint(canvas, Size(side, side));
    canvas.restore();
    y += side + 4 * k;
    line('Pay by UPI: ${shop.upiId}', 20, align: TextAlign.center);
  }
  y += 10 * k;
  line(shop.footer, 22, align: TextAlign.center);
  y += 10 * k;
  final picture = recorder.endRecording();
  return picture.toImage(dots, y.ceil());
}

/// The item's name on the bill. A size is added only when the product is
/// sold in more than one size (500 GRAM, 1 KG), never "1 PIECE".
String billItemName(BillLine l, BillNames names) {
  final name = names.pick(l.product.nameEn, l.product.nameTa);
  final v = l.variant;
  if (v == null || l.product.variants.length < 2) return name;
  final size = v.label;
  if (size == '1 PIECE') return name;
  return '$name $size';
}

/// "2 x ₹40" for counted items, "0.75 KG x ₹120" for weighed ones.
String billQty(BillLine l) {
  final loose = l.variant == null && l.product.stockUnit != Unit.piece;
  final qty = loose ? l.product.stockUnit.format(l.count) : formatQty(l.count);
  return '$qty x ${_money(l.unitPrice)}';
}

/// ESC/POS bytes for a picture: reset, the picture in bands, feed and cut.
/// [rgba] is the picture's raw RGBA bytes, [width] x [height] pixels.
Uint8List escposFromPixels(
  Uint8List rgba,
  int width,
  int height, {
  bool cut = true,
}) {
  final out = BytesBuilder();
  out.add([0x1B, 0x40]); // reset
  final bytesPerRow = (width + 7) ~/ 8;
  const band = 128; // rows per command: small enough for every printer
  for (var top = 0; top < height; top += band) {
    final rows = (height - top) < band ? height - top : band;
    out.add([
      0x1D, 0x76, 0x30, 0x00, // GS v 0, normal size
      bytesPerRow & 0xFF, bytesPerRow >> 8,
      rows & 0xFF, rows >> 8,
    ]);
    final data = Uint8List(bytesPerRow * rows);
    for (var y = 0; y < rows; y++) {
      for (var x = 0; x < width; x++) {
        final i = ((top + y) * width + x) * 4;
        final lum = 0.299 * rgba[i] + 0.587 * rgba[i + 1] + 0.114 * rgba[i + 2];
        final a = rgba[i + 3];
        if (a > 127 && lum < 140) {
          data[y * bytesPerRow + (x >> 3)] |= 0x80 >> (x & 7);
        }
      }
    }
    out.add(data);
  }
  out.add([0x1B, 0x64, 0x04]); // feed 4 lines
  // Cut (a partial cut on most printers).
  if (cut) out.add([0x1D, 0x56, 0x42, 0x00]);
  return out.toBytes();
}

/// The whole bill as ESC/POS bytes.
Future<Uint8List> billEscpos(
  SavedBill b,
  ShopHeader shop,
  BillPaper paper, {
  double? balanceDue,
}) async {
  final img = await drawBill(b, shop, rollDots(paper), balanceDue: balanceDue);
  final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  return escposFromPixels(data!.buffer.asUint8List(), img.width, img.height);
}

class PrinterException implements Exception {
  PrinterException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Bluetooth thermal printers paired with this phone (Android).
const _bt = MethodChannel('smart_kadai/bt_printer');

Future<List<({String name, String address})>> pairedBluetoothPrinters() async {
  try {
    final list = await _bt.invokeListMethod<Map<Object?, Object?>>('paired');
    return [
      for (final m in list ?? const <Map<Object?, Object?>>[])
        (name: '${m['name']}', address: '${m['address']}'),
    ];
  } on PlatformException catch (e) {
    throw PrinterException(e.message ?? 'Bluetooth is not available.');
  }
}

/// USB thermal printers plugged into this phone with an OTG cable
/// (Android), such as the TVS RP 3200 Plus.
const _usb = MethodChannel('smart_kadai/usb_printer');

/// Target prefix for a USB printer on a phone; the rest is its
/// vendor:product id.
const usbTarget = 'usb:';

Future<List<({String name, String id})>> usbPrinters() async {
  try {
    final list = await _usb.invokeListMethod<Map<Object?, Object?>>('list');
    return [
      for (final m in list ?? const <Map<Object?, Object?>>[])
        (name: '${m['name']}', id: '${m['id']}'),
    ];
  } on PlatformException catch (e) {
    throw PrinterException(e.message ?? 'USB is not available.');
  } on MissingPluginException {
    throw PrinterException('USB printing is not available here.');
  }
}

/// Sends [bytes] to the printer: a Windows printer name on the PC, or on
/// a phone the shop PC's printer ("pc:http://..."), a USB printer
/// ("usb:...") or a Bluetooth address. [from] and [bill] show on the PC.
Future<void> sendToPrinter(
  String target,
  Uint8List bytes, {
  String from = '',
  String bill = '',
  bool? windows,
}) async {
  if (target.startsWith(pcTarget)) {
    await sendToPc(
      target.substring(pcTarget.length),
      bytes,
      from: from,
      bill: bill,
    );
    return;
  }
  if (windows ?? Platform.isWindows) {
    _windowsRaw(target, bytes);
    return;
  }
  if (target.startsWith(usbTarget)) {
    try {
      await _usb.invokeMethod<bool>('print', {
        'id': target.substring(usbTarget.length),
        'bytes': bytes,
      });
    } on PlatformException catch (e) {
      throw PrinterException(e.message ?? 'Could not print.');
    } on MissingPluginException {
      throw PrinterException('USB printing is not available here.');
    }
    return;
  }
  try {
    await _bt.invokeMethod<bool>('print', {'address': target, 'bytes': bytes});
  } on PlatformException catch (e) {
    throw PrinterException(e.message ?? 'Could not print.');
  } on MissingPluginException {
    throw PrinterException('Direct printing is not available here.');
  }
}

/// Prints a saved bill in ESC/POS on the printer chosen in Settings.
///
/// A phone set to the shop PC prints there. If the PC cannot print it
/// (switched off, off the Wi-Fi, printer problem) the bill prints on the
/// phone's own USB or Bluetooth printer instead, when one is set up, and
/// [notice] says so.
Future<void> printBillEscpos(
  AppState s,
  SavedBill b, {
  void Function(String)? notice,
  bool? windows,
}) async {
  final onPc = windows ?? Platform.isWindows;
  final own = phonePrinterTarget(
    windows: onPc,
    pcPrinter: s.repo.setting('bill_printer'),
    kind: s.repo.setting('phone_printer'),
    usbId: s.repo.setting('usb_printer'),
    btAddress: s.repo.setting('bt_printer'),
  );
  final shopPc = !onPc && s.repo.setting('pc_printer_on') == '1'
      ? s.repo.setting('pc_printer_url')
      : '';
  final target = shopPc.isEmpty ? own : '$pcTarget$shopPc';
  if (target.isEmpty) {
    throw PrinterException('Choose the bill printer in Settings first.');
  }
  final paper = BillPaper.fromCode(s.repo.setting('bill_paper', '80mm'));
  final cid = b.bill.customerId;
  final bytes = await billEscpos(
    b,
    shopHeader(s),
    paper == BillPaper.a5 ? BillPaper.roll80 : paper,
    balanceDue: cid == null ? null : s.customers.byId(cid)?.balance,
  );
  await printWithFallback(
    target,
    shopPc.isEmpty ? '' : own,
    bytes,
    from: b.cashier,
    bill: b.label,
    notice: notice,
    windows: onPc,
  );
}

/// Sends [bytes] to [target]; if that fails and there is a [fallback]
/// printer (the phone's own, when the shop PC cannot print), prints there.
Future<void> printWithFallback(
  String target,
  String fallback,
  Uint8List bytes, {
  String from = '',
  String bill = '',
  void Function(String)? notice,
  Future<void> Function(String target, Uint8List bytes)? send,
  bool? windows,
}) async {
  final go =
      send ??
      (String t, Uint8List b) =>
          sendToPrinter(t, b, from: from, bill: bill, windows: windows);
  try {
    await go(target, bytes);
  } on PrinterException catch (e) {
    if (fallback.isEmpty) rethrow;
    try {
      await go(fallback, bytes);
    } on PrinterException catch (e2) {
      throw PrinterException(
        '${e.message}\nThis phone\'s printer: ${e2.message}',
      );
    }
    notice?.call(
      'Shop PC printer not reached, so the bill printed on this phone\'s printer. '
      'கடை கணினி கிடைக்கவில்லை, இந்த போனின் அச்சுப்பொறியில் அச்சானது.',
    );
  }
}

/// Where a direct-printed bill goes on its own (not the shop PC): the
/// chosen Windows printer on the PC; on a phone the USB printer when
/// "USB cable" is chosen, otherwise the paired Bluetooth printer. Empty
/// when none is chosen.
String phonePrinterTarget({
  required bool windows,
  required String pcPrinter,
  required String kind,
  required String usbId,
  required String btAddress,
}) {
  if (windows) return pcPrinter;
  if (kind == 'usb') return usbId.isEmpty ? '' : '$usbTarget$usbId';
  return btAddress;
}

// ------------------------------------------------- Windows raw print spool

final class _DocInfo1 extends Struct {
  external Pointer<Utf16> docName;
  external Pointer<Utf16> outputFile;
  external Pointer<Utf16> datatype;
}

typedef _OpenC = Int32 Function(Pointer<Utf16>, Pointer<IntPtr>, Pointer<Void>);
typedef _OpenD = int Function(Pointer<Utf16>, Pointer<IntPtr>, Pointer<Void>);
typedef _StartDocC = Uint32 Function(IntPtr, Uint32, Pointer<_DocInfo1>);
typedef _StartDocD = int Function(int, int, Pointer<_DocInfo1>);
typedef _HandleC = Int32 Function(IntPtr);
typedef _HandleD = int Function(int);
typedef _WriteC = Int32 Function(
  IntPtr,
  Pointer<Uint8>,
  Uint32,
  Pointer<Uint32>,
);
typedef _WriteD = int Function(int, Pointer<Uint8>, int, Pointer<Uint32>);

/// Sends bytes to a Windows printer as they are ("RAW"), skipping the
/// driver's page drawing. Works with the printer's own driver or the
/// "Generic / Text Only" driver.
void _windowsRaw(String printer, Uint8List bytes) {
  final lib = DynamicLibrary.open('winspool.drv');
  final open = lib.lookupFunction<_OpenC, _OpenD>('OpenPrinterW');
  final startDoc = lib.lookupFunction<_StartDocC, _StartDocD>(
    'StartDocPrinterW',
  );
  final startPage = lib.lookupFunction<_HandleC, _HandleD>('StartPagePrinter');
  final write = lib.lookupFunction<_WriteC, _WriteD>('WritePrinter');
  final endPage = lib.lookupFunction<_HandleC, _HandleD>('EndPagePrinter');
  final endDoc = lib.lookupFunction<_HandleC, _HandleD>('EndDocPrinter');
  final close = lib.lookupFunction<_HandleC, _HandleD>('ClosePrinter');

  using((arena) {
    final name = printer.toNativeUtf16(allocator: arena);
    final handle = arena<IntPtr>();
    if (open(name, handle, nullptr) == 0) {
      throw PrinterException('Printer "$printer" was not found.');
    }
    final h = handle.value;
    try {
      final doc = arena<_DocInfo1>();
      doc.ref
        ..docName = 'Smart Kadai bill'.toNativeUtf16(allocator: arena)
        ..outputFile = nullptr
        ..datatype = 'RAW'.toNativeUtf16(allocator: arena);
      if (startDoc(h, 1, doc) == 0) {
        throw PrinterException('The printer did not accept the bill.');
      }
      startPage(h);
      final buf = arena<Uint8>(bytes.length);
      buf.asTypedList(bytes.length).setAll(0, bytes);
      final written = arena<Uint32>();
      final ok = write(h, buf, bytes.length, written);
      endPage(h);
      endDoc(h);
      if (ok == 0 || written.value != bytes.length) {
        throw PrinterException('The bill did not reach the printer.');
      }
    } finally {
      close(h);
    }
  });
}
