import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_kadai/app_state.dart';
import 'package:smart_kadai/auth/auth.dart';
import 'package:smart_kadai/billing/bill.dart';
import 'package:smart_kadai/customers/customers.dart';
import 'package:smart_kadai/data/database.dart';
import 'package:smart_kadai/data/shop_repository.dart';
import 'package:smart_kadai/printing/bill_printer.dart';
import 'package:smart_kadai/printing/escpos.dart';
import 'package:smart_kadai/reports/reports.dart';

void main() {
  late AppDatabase db;
  late AppState s;
  setUp(() {
    db = AppDatabase.inMemory();
    s = AppState(ShopRepository(db)..seedIfEmpty());
    s.user = s.auth.createUser('Ram', Role.owner, '1234');
  });
  tearDown(() => db.close());

  double stockOf(String name) =>
      s.products.firstWhere((p) => p.nameEn == name).stockQty;

  test('held bills come back after the app is closed', () {
    s.handleTyped('2 kg kadalai');
    s.setDiscount(5);
    s.holdBill();
    s.handleTyped('hamam soap');
    s.holdBill();
    final again = AppState(s.repo);
    expect(again.held, hasLength(2));
    expect(again.held.first.lines.single.product.nameEn, 'Groundnut');
    expect(again.held.first.total, 275);
    again.resumeBill(again.held.first);
    expect(AppState(s.repo).held, hasLength(1));
  });

  test('a bill needing more than the stock is flagged', () {
    final g = s.products.firstWhere((p) => p.nameEn == 'Groundnut');
    s.countStock({g.id: 3}, 'Opening stock');
    s.handleTyped('2 kg kadalai');
    expect(s.stockShort(g), isNull);
    s.handleTyped('2 kg kadalai');
    expect(s.stockShort(g), 3);
  });

  test('count stock saves only what changed', () {
    final g = s.products.firstWhere((p) => p.nameEn == 'Groundnut');
    final sugar = s.products.firstWhere((p) => p.nameEn == 'Sugar');
    final n = s.countStock({
      g.id: 12.5,
      sugar.id: sugar.stockQty,
    }, 'Counted again');
    expect(n, 1);
    expect(stockOf('Groundnut'), 12.5);
    expect(s.repo.stockHistory(g.id).first.note, 'Counted again');
  });

  test('cancelling a bill puts stock and credit back and leaves Reports', () {
    final before = stockOf('Groundnut');
    final c = s.customers.save(Customer(id: 'c1', name: 'Selvi'));
    s.setCustomer(c);
    s.handleTyped('2 kg kadalai');
    s.completeBill(PaymentMode.credit);
    s.handleTyped('1 kg sugar');
    s.completeBill(PaymentMode.cash);
    expect(s.customers.byId('c1')!.balance, 280);
    final sale = s.repo.recentSales().last;
    expect(sale.billNo, 1);
    expect(s.cancelSale(sale.id), isTrue);
    expect(s.cancelSale(sale.id), isFalse);
    expect(stockOf('Groundnut'), before);
    expect(s.customers.byId('c1')!.balance, 0);
    expect(s.repo.recentSales().last.cancelled, isTrue);
    final (f, t) = ReportPeriod.today.range(DateTime.now());
    final r = s.reports.build(f, t);
    expect(r.bills, 1);
    expect(r.sales, 44);
    expect(s.today.bills, 1);
    final text = s.reports.daySummaryText(
      'Ram Stores',
      DateTime.now(),
      withProfit: true,
    );
    expect(text, contains('Bills · பில்கள்: 1'));
    expect(text, contains('₹44'));
    expect(text, contains('Cancelled bills · ரத்து: 1'));
    expect(text, contains('Profit'));
    expect(
      s.reports.daySummaryText('Ram Stores', DateTime.now()),
      isNot(contains('Profit')),
    );
  });

  test('staff cannot cancel bills', () {
    s.handleTyped('1 kg sugar');
    s.completeBill(PaymentMode.cash);
    s.user = s.auth.createUser('Kumar', Role.staff, '5678');
    expect(s.cancelSale(s.repo.recentSales().first.id), isFalse);
  });

  group('PIN reset', () {
    test('the reset key sets a new owner PIN', () {
      final owner = s.user!;
      expect(s.auth.hasResetKey, isFalse);
      final key = s.auth.newResetKey();
      expect(key, matches(RegExp(r'^\d{8}$')));
      expect(s.auth.resetOwnerPin(owner.id, '00000000', '9999'), isNull);
      expect(
        s.auth
            .resetOwnerPin(
              owner.id,
              '${key.substring(0, 4)} ${key.substring(4)}',
              '9999',
            )
            ?.id,
        owner.id,
      );
      expect(s.auth.verify(owner.id, '9999'), isNotNull);
      expect(s.auth.verify(owner.id, '1234'), isNull);
      // A new key replaces the old one.
      final key2 = s.auth.newResetKey();
      expect(
        s.auth.resetOwnerPin(owner.id, key, '1111'),
        key == key2 ? isNotNull : isNull,
      );
      // The key is not stored in the clear.
      final rows = db.db.select(
        "SELECT value FROM settings WHERE key LIKE 'pin_reset%'",
      );
      expect(rows.map((r) => r['value']), isNot(contains(key2)));
    });

    test('staff logins cannot be reset with the key', () {
      final key = s.auth.newResetKey();
      final staff = s.auth.createUser('Kumar', Role.staff, '5678');
      expect(s.auth.resetOwnerPin(staff.id, key, '0000'), isNull);
    });

    test('five wrong keys lock the reset for a while', () {
      s.auth.newResetKey();
      for (var i = 0; i < 4; i++) {
        expect(s.auth.resetOwnerPin(s.user!.id, '12345678', '0000'), isNull);
      }
      expect(
        () => s.auth.resetOwnerPin(s.user!.id, '12345678', '0000'),
        throwsA(isA<PinLockedException>()),
      );
    });
  });

  group('direct thermal printing', () {
    test('ESC/POS bytes: reset, picture rows, feed and cut', () {
      // 16 x 2 pixels: first row black, second white.
      final rgba = Uint8List(16 * 2 * 4);
      for (var x = 0; x < 16; x++) {
        rgba.setAll(x * 4, [0, 0, 0, 255]);
        rgba.setAll((16 + x) * 4, [255, 255, 255, 255]);
      }
      final b = escposFromPixels(rgba, 16, 2);
      expect(b.sublist(0, 2), [0x1B, 0x40]);
      expect(b.sublist(2, 10), [0x1D, 0x76, 0x30, 0, 2, 0, 2, 0]);
      expect(b.sublist(10, 14), [0xFF, 0xFF, 0, 0]);
      expect(b.sublist(b.length - 4), [0x1D, 0x56, 0x42, 0]);
    });

    testWidgets('the bill is drawn the printer width, with Tamil names', (
      t,
    ) async {
      await t.runAsync(() async {
        s.handleTyped('2 kg kadalai');
        s.handleTyped('hamam soap');
        s.completeBill(PaymentMode.cash);
        final shop = ShopHeader(name: 'Ram Stores', address: 'Madurai');
        final img80 = await drawBill(
          s.lastBill!,
          shop,
          rollDots(BillPaper.roll80),
        );
        expect(img80.width, 576);
        expect(img80.height, greaterThan(200));
        final img58 = await drawBill(
          s.lastBill!,
          shop,
          rollDots(BillPaper.roll58),
        );
        expect(img58.width, 384);
        final bytes = await billEscpos(s.lastBill!, shop, BillPaper.roll80);
        expect(bytes.length, greaterThan(72 * 200));
        if (Platform.environment['SK_DUMP'] != null) {
          final png = await img80.toByteData(format: ui.ImageByteFormat.png);
          File('/tmp/sk/escpos80.png')
              .writeAsBytesSync(png!.buffer.asUint8List());
        }
      });
    });
  });
}
