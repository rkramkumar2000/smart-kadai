import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:smart_kadai/app_state.dart';
import 'package:smart_kadai/auth/auth.dart';
import 'package:smart_kadai/data/database.dart';
import 'package:smart_kadai/data/shop_repository.dart';
import 'package:smart_kadai/main.dart';

void main() {
  late AppState state;

  setUp(() {
    final repo = ShopRepository(AppDatabase.inMemory())..seedIfEmpty();
    repo.setSetting('setup_done', '1');
    state = AppState(repo);
    state.login(state.auth.createUser('Ram', Role.owner, '1234'));
  });

  List<String> names(String q) =>
      state.searchProducts(q).map((p) => p.nameEn).toList();

  test('search finds products from the first letters', () {
    expect(names('h'), contains('Hamam Soap'));
    expect(names('ham'), ['Hamam Soap']);
    expect(names('hama').first, 'Hamam Soap');
    expect(names('sug').first, 'Sugar');
    expect(names('சர்க்').first, 'Sugar');
    expect(names('ric'), contains('Ponni Rice'));
    expect(names('oil'), contains('Sunflower Oil'));
    expect(names('sakkarai'), contains('Sugar'));
    expect(names('12345'), isEmpty);
  });

  for (final size in [const Size(1440, 900), const Size(400, 860)]) {
    testWidgets('typing 3 letters shows the items, tap adds ($size)', (
      t,
    ) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(SmartKadaiApp(state: state));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).first, 'ham');
      await t.pump();
      final soap = state.products.firstWhere((p) => p.nameEn == 'Hamam Soap');
      expect(find.byKey(ValueKey('suggest-${soap.id}')), findsOneWidget);
      await t.tap(find.byKey(ValueKey('suggest-${soap.id}')));
      await t.pumpAndSettle();
      expect(state.bill.lines.single.product.nameEn, 'Hamam Soap');
      expect(find.byKey(ValueKey('suggest-${soap.id}')), findsNothing);
    });
  }

  testWidgets('after the bill, WhatsApp asks the number', (t) async {
    t.view.physicalSize = const Size(1440, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(SmartKadaiApp(state: state));
    await t.pumpAndSettle();
    state.handleTyped('hamam soap');
    await t.pumpAndSettle();
    await t.tap(find.text('Cash · பணம் (F12)'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('last-bill-whatsapp')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('last-bill-whatsapp')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('wa-number')), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    state.handleTyped('sugar');
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('last-bill-whatsapp')), findsNothing);
  });

  testWidgets('"Other product" search on the which-one card', (t) async {
    t.view.physicalSize = const Size(1440, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(SmartKadaiApp(state: state));
    await t.pumpAndSettle();
    state.handleTyped('oru soap');
    await t.pumpAndSettle();
    await t.tap(find.textContaining('Other product'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, 'sug');
    await t.pumpAndSettle();
    await t.tap(find.textContaining('Sugar').last);
    await t.pumpAndSettle();
    expect(state.bill.lines.single.product.nameEn, 'Sugar');
  });

  testWidgets('phone: WhatsApp bill shows after saving', (t) async {
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 2.6;
    addTearDown(t.view.reset);
    await t.pumpWidget(SmartKadaiApp(state: state));
    await t.pumpAndSettle();
    state.handleTyped('hamam soap');
    await t.pumpAndSettle();
    await t.tap(find.textContaining('Cash').first);
    await t.pumpAndSettle();
    expect(state.lastBill, isNotNull);
    expect(
      find.byKey(const ValueKey('last-bill-whatsapp')).hitTestable(),
      findsOneWidget,
    );
  });
}
