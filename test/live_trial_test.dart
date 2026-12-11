import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:smart_kadai/app_state.dart';
import 'package:smart_kadai/billing/bill.dart';
import 'package:smart_kadai/customers/customers.dart';
import 'package:smart_kadai/data/database.dart';
import 'package:smart_kadai/data/shop_repository.dart';
import 'package:smart_kadai/printing/bill_printer.dart';
import 'package:smart_kadai/purchases/purchases.dart';
import 'package:smart_kadai/reports/reports.dart';
import 'package:smart_kadai/voice/utterance_parser.dart';

/// Checks found while preparing for the first day at a real counter.
void main() {
  late AppDatabase db;
  late AppState s;
  setUp(() {
    db = AppDatabase.inMemory();
    s = AppState(ShopRepository(db)..seedIfEmpty());
  });
  tearDown(() => db.close());

  String billOf(String said) {
    s.clearBill();
    s.handleTyped(said);
    return s.bill.lines
        .map(
          (l) => '${l.product.nameEn} ${l.unitLabel} x${l.count} = ${l.total}',
        )
        .join('; ');
  }

  group('quantities with a decimal point', () {
    test('1.5 kg is one and a half kilos, not 15', () {
      expect(UtteranceParser().parse('1.5 kg kadalai').single.quantity, 1.5);
      expect(billOf('1.5 kg kadalai'), 'Groundnut 500 GRAM x3.0 = 210.0');
      expect(billOf('0.5 kg sugar'), 'Sugar 500 GRAM x1.0 = 23.0');
      expect(billOf('1.5kg kadalai'), 'Groundnut 500 GRAM x3.0 = 210.0');
    });

    test('a full stop at the end of a sentence is not a decimal', () {
      expect(UtteranceParser().parse('sugar 2.').single.quantity, 2);
    });
  });

  group('rupees worth', () {
    test('"20 ரூபாய்க்கு கடலை" is 20 rupees of groundnut, loose', () {
      for (final said in [
        '20 ரூபாய்க்கு கடலை',
        'இருபது ரூபாய் கடலை',
        '20 rupees kadalai',
        '20 rs kadalai',
        '₹20 kadalai',
        'kadalai 20 rupees',
      ]) {
        s.clearBill();
        s.handleTyped(said);
        expect(s.bill.lines, hasLength(1), reason: said);
        final l = s.bill.lines.single;
        expect(l.product.nameEn, 'Groundnut', reason: said);
        expect(l.variant, isNull, reason: said);
        expect(l.total, 20, reason: said);
        expect(l.stockDelta, closeTo(20 / 140, 0.0001), reason: said);
      }
    });

    test('rupees then the next item', () {
      s.handleTyped('kadalai 20 rupees sugar 1 kg');
      expect(s.bill.lines.map((l) => l.product.nameEn), ['Groundnut', 'Sugar']);
      expect(s.bill.lines.first.total, 20);
      expect(s.bill.lines.last.total, 44);
    });
  });

  test('a purchase updates the cost of every size, so profit is right', () {
    final g = s.products.firstWhere((p) => p.nameEn == 'Groundnut');
    final sup = s.purchases.saveSupplier(Supplier(id: 's1', name: 'Murugan'));
    s.purchases.savePurchase(
      supplier: sup,
      lines: [
        PurchaseLine(
          product: g,
          variant: null,
          count: 25,
          unitCost: 100,
          gstPercent: 5,
        ),
      ],
      invoiceDate: DateTime.now(),
    );
    s.refresh();
    final g2 = s.products.firstWhere((p) => p.id == g.id);
    expect(g2.purchasePrice, 105);
    expect(
      {for (final v in g2.variants) v.label: v.purchasePrice},
      {
        '1 KG': 105,
        '5 KG': 525,
        '10 KG': 1050,
        '250 GRAM': 26.25,
        '500 GRAM': 52.5,
      },
    );
  });

  test('a day at the counter adds up in Reports', () {
    s.handleTyped('2 kg kadalai');
    s.setDiscount(10);
    s.completeBill(PaymentMode.cash);
    s.handleTyped('1 kg sugar');
    s.completeBill(PaymentMode.upi);
    final c = s.customers.save(Customer(id: 'c1', name: 'Selvi'));
    s.setCustomer(c);
    s.handleTyped('hamam soap');
    s.completeBill(PaymentMode.credit);
    expect(s.customers.byId('c1')!.balance, 42);

    final (f, t) = ReportPeriod.today.range(DateTime.now());
    final r = s.reports.build(f, t);
    expect(r.bills, 3);
    expect(r.sales, 270 + 44 + 42);
    expect(r.discounts, 10);
    expect(r.byMode, {'CASH': 270.0, 'UPI': 44.0, 'CREDIT': 42.0});
    final csv = s.reports.salesCsv(f, t).split('\n');
    expect(csv[1], contains(',1 KG,2,140.0,280.0,'));
  });

  group('thermal bill width', () {
    const mm = PdfPageFormat.mm;
    test('without a driver page the bill keeps to the printable width', () {
      final (f80, m80) = billPage(BillPaper.roll80, null);
      expect(f80.width - m80.left - m80.right, closeTo(72 * mm, 0.01));
      final (f58, m58) = billPage(BillPaper.roll58, null);
      expect(f58.width - m58.left - m58.right, closeTo(48 * mm, 0.01));
      expect(f80.height, double.infinity);
    });

    test('a roll driver page sets the width, margins and page length', () {
      final (f, m) = billPage(
        BillPaper.roll80,
        const PdfPageFormat(72 * mm, 297 * mm, marginLeft: 0, marginRight: 0),
      );
      expect(f.width, 72 * mm);
      expect(m.left, 1.5 * mm);
      expect(f.height, 297 * mm);
    });

    test('an A4 driver page is ignored for a roll bill', () {
      final (f, _) = billPage(BillPaper.roll80, PdfPageFormat.a4);
      expect(f.width, 80 * mm);
    });

    test('a long bill on a fixed driver page goes onto more pages', () async {
      final b = Bill();
      for (final p in s.products) {
        for (final v in p.variants) {
          b.add(
            BillLine(
              product: p,
              variant: v,
              count: 1,
              enteredBy: EntryMethod.tap,
            ),
          );
        }
      }
      final pdf = await buildBillPdf(
        SavedBill(
          number: 1,
          bill: b,
          mode: PaymentMode.cash,
          at: DateTime.now(),
          cashier: '',
        ),
        ShopHeader(name: 'Ram Stores'),
        BillPaper.roll80,
        printer: const PdfPageFormat(80 * mm, 150 * mm),
      );
      final pages = RegExp(r'/Type\s*/Page\b')
          .allMatches(String.fromCharCodes(pdf))
          .length;
      expect(pages, greaterThan(1));
    });
  });
}
