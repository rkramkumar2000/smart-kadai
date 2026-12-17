import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_kadai/app_state.dart';
import 'package:smart_kadai/billing/bill.dart';
import 'package:smart_kadai/data/database.dart';
import 'package:smart_kadai/data/shop_repository.dart';
import 'package:smart_kadai/printing/escpos.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'shop PC switched off: the bill prints on the phone\'s Bluetooth printer',
    () async {
      final printed = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('smart_kadai/bt_printer'),
            (call) async {
              printed.add('${(call.arguments as Map)['address']}');
              return true;
            },
          );
      final repo = ShopRepository(AppDatabase.inMemory())..seedIfEmpty();
      final s = AppState(repo);
      repo
        ..setSetting('print_direct', '1')
        ..setSetting('pc_printer_on', '1')
        ..setSetting('pc_printer_url', 'http://127.0.0.1:1')
        ..setSetting('phone_printer', 'bt')
        ..setSetting('bt_printer', 'AA:BB');
      final p = s.activeProducts.first;
      final saved = SavedBill(
        number: 5,
        bill: Bill()
          ..add(
            BillLine(
              product: p,
              variant: p.defaultVariant,
              count: 1,
              enteredBy: EntryMethod.tap,
            ),
          ),
        mode: PaymentMode.cash,
        at: DateTime(2026, 12, 17),
        cashier: 'Owner',
      );
      String? note;
      await printBillEscpos(s, saved, windows: false, notice: (m) => note = m);
      expect(printed, ['AA:BB']);
      expect(note, contains("this phone's printer"));
    },
  );
}
