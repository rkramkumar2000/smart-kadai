import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:smart_kadai/app_state.dart';
import 'package:smart_kadai/auth/auth.dart';
import 'package:smart_kadai/data/database.dart';
import 'package:smart_kadai/data/shop_repository.dart';
import 'package:smart_kadai/main.dart';

/// On a phone the bill's item list gets all the free space: the totals and
/// pay buttons sit at the bottom, and no empty gap is left below them, even
/// while "Heard: ..." is showing.
void main() {
  for (final size in const [Size(360, 690), Size(393, 851), Size(412, 915)]) {
    testWidgets('item list fills a ${size.width.round()}×'
        '${size.height.round()} phone', (t) async {
      final repo = ShopRepository(AppDatabase.inMemory())..seedIfEmpty();
      repo.setSetting('setup_done', '1');
      final state = AppState(repo);
      state.login(state.auth.createUser('Ram', Role.owner, '1234'));
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(SmartKadaiApp(state: state));
      await t.pumpAndSettle();

      for (final p in state.activeProducts.take(5)) {
        state.addTap(p);
      }
      state.heard = 'sugar 2 kg salt 1 kg';
      state.notifyListeners();
      await t.pumpAndSettle();
      expect(state.bill.lines, hasLength(5));

      final list = t.getRect(find.byType(ListView).last);
      final cash = t.getRect(find.text('Cash · பணம்'));
      // Pay buttons are near the bottom: no big empty area under them.
      expect(size.height - cash.bottom, lessThan(40));
      // The list is the biggest part of the screen and shows close to 2 items even on a small phone.
      expect(list.height, greaterThan(size.height * 0.25));
      expect(list.height / 107, greaterThanOrEqualTo(1.7));
    });
  }
}
