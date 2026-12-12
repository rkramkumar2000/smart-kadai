import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:smart_kadai/app_state.dart';
import 'package:smart_kadai/auth/auth.dart';
import 'package:smart_kadai/data/database.dart';
import 'package:smart_kadai/data/shop_repository.dart';
import 'package:smart_kadai/purchases/purchases.dart';
import 'package:smart_kadai/ui/purchases_screen.dart';

void main() {
  late AppState state;
  late Supplier sup;

  setUp(() {
    final repo = ShopRepository(AppDatabase.inMemory())..seedIfEmpty();
    repo.setSetting('setup_done', '1');
    state = AppState(repo);
    state.login(state.auth.createUser('Ram', Role.owner, '1234'));
    sup = state.purchases.saveSupplier(
      Supplier(id: 's1', name: 'ram', phone: '9988776655'),
    );
  });

  Future<void> open(WidgetTester t) async {
    t.view.physicalSize = const Size(400, 860);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PurchasesScreen(state: state)),
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets('Pay at ₹0 opens the payment box, not the edit form', (t) async {
    await open(t);
    await t.tap(find.byKey(ValueKey('sup-pay-${sup.id}')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('pay-amount')), findsOneWidget);
    expect(find.textContaining('You owe nothing now'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('pay-amount')), '500');
    await t.tap(find.byKey(const ValueKey('pay-save')));
    await t.pumpAndSettle();
    expect(state.purchases.suppliers().single.balance, -500);
    expect(find.text('Paid ₹500 to ram'), findsOneWidget);
    expect(find.text('WhatsApp'), findsWidgets);
  });

  testWidgets('tapping the supplier shows Pay, WhatsApp and Edit', (t) async {
    await open(t);
    await t.tap(find.text('ram'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('sup-action-pay')), findsOneWidget);
    expect(find.byKey(const ValueKey('sup-action-whatsapp')), findsOneWidget);
    expect(find.byKey(const ValueKey('sup-action-edit')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('sup-action-pay')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('pay-amount')), findsOneWidget);
  });

  testWidgets('WhatsApp button is on every supplier row', (t) async {
    await open(t);
    expect(find.byKey(ValueKey('sup-wa-${sup.id}')), findsOneWidget);
  });
}
