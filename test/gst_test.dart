import 'package:flutter_test/flutter_test.dart';
import 'package:smart_kadai/app_state.dart';
import 'package:smart_kadai/auth/auth.dart';
import 'package:smart_kadai/billing/bill.dart';
import 'package:smart_kadai/billing/gst.dart';
import 'package:smart_kadai/catalogue/product_import.dart';
import 'package:smart_kadai/data/database.dart';
import 'package:smart_kadai/data/shop_repository.dart';
import 'package:smart_kadai/printing/bill_printer.dart';
import 'package:smart_kadai/printing/escpos.dart';
import 'package:smart_kadai/reports/reports.dart';

void main() {
  late AppDatabase db;
  late AppState s;

  void setRate(String name, double rate, String hsn) {
    final p = s.products.firstWhere((p) => p.nameEn == name);
    s.saveProduct(p.copyWith(gstRate: rate, hsn: hsn));
  }

  setUp(() {
    db = AppDatabase.inMemory();
    s = AppState(ShopRepository(db)..seedIfEmpty());
    setRate('Hamam Soap', 18, '3401');
    setRate('Groundnut', 5, '1202');
  });
  tearDown(() => db.close());

  (DateTime, DateTime) today() => ReportPeriod.today.range(DateTime.now());

  test('GST is worked out inside prices', () {
    expect(gstInside(118, 18), (taxable: 100.0, tax: 18.0));
    expect(gstInside(105, 5), (taxable: 100.0, tax: 5.0));
    expect(gstInside(50, 0), (taxable: 50.0, tax: 0.0));
    final row = GstRow(18, 100, 18);
    expect(row.cgst + row.sgst, 18);
    expect(row.cgst, 9);
  });

  test('off: no GST anywhere', () {
    s.handleTyped('hamam soap');
    s.completeBill(PaymentMode.cash);
    final (f, t) = today();
    expect(s.reports.gstCollected(f, t), isEmpty);
    expect(s.savedBill(s.lastBill!.saleId!)!.bill.lines.single.gstRate, 18);
  });

  group('regular', () {
    setUp(() => s.repo.setSetting('gst_mode', 'REGULAR'));

    test('every bill counts for GST, plain or tax invoice', () {
      // Plain bill: 2 soaps at 42 = 84, 1 kg groundnut 140, ₹4 discount.
      s.handleTyped('2 hamam soap 1 kg kadalai');
      s.setDiscount(4);
      s.completeBill(PaymentMode.cash);
      // Tax invoice for a customer who asks.
      s.handleTyped('hamam soap');
      s.setGstBill(true, name: 'Kumar Traders', gstin: '33abcde1234f1z5');
      s.completeBill(PaymentMode.upi);

      final (f, t) = today();
      final rows = s.reports.gstCollected(f, t);
      expect(rows.map((r) => r.rate), [5, 18]);
      final taxable = rows.fold(0.0, (a, r) => a + r.taxable);
      final tax = rows.fold(0.0, (a, r) => a + r.tax);
      // Taxable plus tax adds up to what customers paid.
      expect(taxable + tax, closeTo(220 + 42, 0.011));
      expect(s.reports.gstBills(f, t), 1);

      final csv = s.reports.gstCsv(f, t).trim().split('\n');
      expect(csv, hasLength(4));
      expect(
        csv.last,
        contains('Yes,Kumar Traders,33ABCDE1234F1Z5,Hamam Soap,3401,18,'),
      );
      expect(
        s.reports.daySummaryText('Ram Stores', DateTime.now()),
        contains('GST in sales'),
      );
    });

    test('a reprint keeps the rate the bill was taxed at', () {
      s.handleTyped('hamam soap');
      s.setGstBill(true, name: 'Kumar');
      s.completeBill(PaymentMode.cash);
      final id = s.lastBill!.saleId!;
      setRate('Hamam Soap', 5, '3401');
      final b = s.savedBill(id)!;
      expect(b.bill.gstBill, isTrue);
      expect(b.bill.customerName, 'Kumar');
      expect(b.bill.lines.single.gstRate, 18);
      expect(billGst(b.bill).single.tax, 6.41);
    });

    test('cancelled bills leave GST', () {
      s.handleTyped('hamam soap');
      s.completeBill(PaymentMode.cash);
      s.user = s.auth.createUser('Ram', Role.owner, '1234');
      s.cancelSale(s.lastBill!.saleId!);
      final (f, t) = today();
      expect(s.reports.gstCollected(f, t), isEmpty);
    });

    test('the bill shows GST only when it is a tax invoice', () async {
      s.handleTyped('hamam soap');
      s.setGstBill(true, name: 'Kumar', gstin: '33ABCDE1234F1Z5');
      s.completeBill(PaymentMode.cash);
      final shop = shopHeader(s);
      expect(shop.taxInvoice(s.lastBill!), isTrue);
      expect(
        billText(s.lastBill!, 'Ram', gstMode: GstMode.regular),
        contains('CGST ₹3.21 + SGST ₹3.20'),
      );
      final pdf = await buildBillPdf(s.lastBill!, shop, BillPaper.roll80);
      expect(pdf.length, greaterThan(1000));
      s.handleTyped('hamam soap');
      s.completeBill(PaymentMode.cash);
      expect(shop.taxInvoice(s.lastBill!), isFalse);
    });

    testWidgets('direct print draws the tax invoice', (t) async {
      await t.runAsync(() async {
        s.handleTyped('hamam soap 1 kg kadalai');
        s.setGstBill(true, name: 'Kumar');
        s.completeBill(PaymentMode.cash);
        final plain = await drawBill(
          s.savedBill(s.lastBill!.saleId!)!..bill.gstBill = false,
          shopHeader(s),
          576,
        );
        final tax = await drawBill(s.lastBill!, shopHeader(s), 576);
        expect(tax.height, greaterThan(plain.height));
      });
    });
  });

  test('composition: no tax, no GST bill', () {
    s.repo.setSetting('gst_mode', 'COMPOSITION');
    s.handleTyped('hamam soap');
    s.setGstBill(true, name: 'Kumar');
    s.completeBill(PaymentMode.cash);
    final (f, t) = today();
    expect(s.reports.gstCollected(f, t), isEmpty);
    expect(s.reports.gstBills(f, t), 0);
    expect(shopHeader(s).taxInvoice(s.lastBill!), isFalse);
    expect(shopHeader(s).gstMode, GstMode.composition);
  });

  test('GST % and HSN come in from the Excel sheet', () {
    final r = s.readProductSheet([
      importColumns,
      [
        'Dove Soap', '', '', '', '', 'PIECE', '1', 'PIECE', '55', '47', '', //
        '', '', '', '18%', '3401',
      ],
    ]);
    expect(r.products.single.gstRate, 18);
    expect(r.products.single.hsn, '3401');
  });

  test('GSTIN check', () {
    expect(isValidGstin('33ABCDE1234F1Z5'), isTrue);
    expect(isValidGstin('33abcde1234f1z5'), isTrue);
    expect(isValidGstin('33ABCDE1234F1Z'), isFalse);
  });

  test('last month covers the whole month before this one', () {
    final (f, t) = ReportPeriod.lastMonth.range(DateTime(2027, 1, 15));
    expect(f, DateTime(2026, 12, 1));
    expect(t, DateTime(2027, 1, 1));
  });
}
