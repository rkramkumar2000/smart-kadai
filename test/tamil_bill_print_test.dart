import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:smart_kadai/app_state.dart';
import 'package:smart_kadai/billing/bill.dart';
import 'package:smart_kadai/catalogue/product.dart';
import 'package:smart_kadai/core/units.dart';
import 'package:smart_kadai/printing/bill_printer.dart';
import 'package:smart_kadai/printing/escpos.dart';

SavedBill _bill(int lines) {
  Product product(int i) => Product(
    id: 'p$i',
    code: 'P$i',
    nameEn: 'Groundnut',
    nameTa: 'கடலை',
    nameTanglish: 'kadalai',
    stockUnit: Unit.kg,
    sellingPrice: 120,
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
  );
  final b = Bill();
  for (var i = 0; i < lines; i++) {
    b.add(
      BillLine(
        product: product(i),
        variant: null,
        count: 1,
        enteredBy: EntryMethod.tap,
      ),
    );
  }
  return SavedBill(
    number: 1,
    bill: b,
    mode: PaymentMode.cash,
    at: DateTime(2026, 12, 14),
    cashier: '',
  );
}

int _pages(List<int> pdf) =>
    RegExp(r'/Type\s*/Page\b').allMatches(String.fromCharCodes(pdf)).length;

Product _soap({int sizes = 1, Unit unit = Unit.piece}) => Product(
  id: 's',
  code: 'S',
  nameEn: 'Hamam',
  nameTa: 'ஹமாம்',
  nameTanglish: 'hamam',
  stockUnit: unit,
  sellingPrice: 40,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
  variants: [
    ProductVariant(
      id: 'v1',
      productId: 's',
      unit: Unit.piece,
      quantity: 1,
      stockFactor: 1,
      sellingPrice: 40,
      isDefault: true,
    ),
    if (sizes > 1)
      ProductVariant(
        id: 'v2',
        productId: 's',
        unit: Unit.box,
        quantity: 1,
        stockFactor: 12,
        sellingPrice: 450,
      ),
  ],
);

void main() {
  test('bill item: no "1 PIECE", qty x price', () {
    final one = _soap();
    final l = BillLine(
      product: one,
      variant: one.defaultVariant,
      count: 2,
      enteredBy: EntryMethod.tap,
    );
    expect(billItemName(l, BillNames.tamil), 'ஹமாம்');
    expect(billQty(l), '2 x ₹40');
    final two = _soap(sizes: 2);
    final box = BillLine(
      product: two,
      variant: two.variants.last,
      count: 1,
      enteredBy: EntryMethod.tap,
    );
    expect(billItemName(box, BillNames.english), 'Hamam 1 BOX');
    final pc = BillLine(
      product: two,
      variant: two.variants.first,
      count: 3,
      enteredBy: EntryMethod.tap,
    );
    expect(billItemName(pc, BillNames.english), 'Hamam');
    final loose = _soap(unit: Unit.kg);
    expect(
      billQty(
        BillLine(
          product: loose,
          variant: null,
          count: 0.5,
          enteredBy: EntryMethod.tap,
        ),
      ),
      '0.5 KG x ₹40',
    );
  });

  test('WhatsApp bill: no "1 PIECE", qty x price = total', () {
    final p = _soap();
    final b = Bill()
      ..add(
        BillLine(
          product: p,
          variant: p.defaultVariant,
          count: 2,
          enteredBy: EntryMethod.tap,
        ),
      );
    final t = billText(
      SavedBill(
        number: 1,
        bill: b,
        mode: PaymentMode.cash,
        at: DateTime(2026),
        cashier: '',
      ),
      'Saravana store',
      names: BillNames.tamil,
    );
    expect(t, contains('ஹமாம்: 2 x ₹40 = ₹80'));
    expect(t, isNot(contains('PIECE')));
  });

  test('item names: Tamil, English or both', () {
    expect(BillNames.fromCode('').pick('Groundnut', 'கடலை'), 'Groundnut கடலை');
    expect(BillNames.fromCode('ta').pick('Groundnut', 'கடலை'), 'கடலை');
    expect(BillNames.fromCode('en').pick('Groundnut', 'கடலை'), 'Groundnut');
    // No Tamil name yet: the English name still prints.
    expect(BillNames.tamil.pick('Groundnut', ''), 'Groundnut');
  });

  testWidgets('print window bill is a picture, so Tamil prints', (t) async {
    await t.runAsync(() async {
      final shop = ShopHeader(name: 'Ram Stores', names: BillNames.tamil);
      final pdf = await buildBillPicturePdf(_bill(3), shop, BillPaper.roll80);
      expect(String.fromCharCodes(pdf.take(4)), '%PDF');
      expect(String.fromCharCodes(pdf), contains('/Image'));
      expect(_pages(pdf), 1);
    });
  });

  testWidgets('a long bill on fixed-length paper goes onto more pages', (
    t,
  ) async {
    await t.runAsync(() async {
      final pdf = await buildBillPicturePdf(
        _bill(60),
        ShopHeader(name: 'Ram Stores'),
        BillPaper.roll80,
        printer: const PdfPageFormat(
          80 * PdfPageFormat.mm,
          150 * PdfPageFormat.mm,
        ),
      );
      expect(_pages(pdf), greaterThan(1));
    });
  });

  testWidgets('Tamil-only bill is not taller than both names', (t) async {
    await t.runAsync(() async {
      final both = await drawBill(_bill(5), ShopHeader(name: 'R'), 576);
      final ta = await drawBill(
        _bill(5),
        ShopHeader(name: 'R', names: BillNames.tamil),
        576,
      );
      expect(ta.width, 576);
      expect(ta.height, lessThanOrEqualTo(both.height));
    });
  });
}
