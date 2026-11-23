import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/core/store/app_store.dart';
import '../lib/features/dashboard/presentation/functional_pages.dart';

Party _party(String id, Set<String> roles) => Party(
      id: id,
      name: 'اسم الطرف',
      phone: '',
      address: '',
      type: 'account',
      roles: roles,
    );

Future<void> _pumpActions(
  WidgetTester tester, {
  required Party party,
  required ValueChanged<String> onNewSale,
  required VoidCallback onAddInventory,
  required VoidCallback onOpenAccount,
}) async {
  tester.view.physicalSize = const Size(320, 700);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PartyCardQuickActions(
                party: party,
                onNewSale: onNewSale,
                onAddInventory: onAddInventory,
                onOpenAccount: onOpenAccount,
              ),
              const Text('اسم الطرف'),
            ],
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('seller actions include sale, inventory and account above name',
      (tester) async {
    String? selectedRole;
    var inventoryOpens = 0;
    var accountOpens = 0;

    await _pumpActions(
      tester,
      party: _party('seller-1', {'seller'}),
      onNewSale: (role) => selectedRole = role,
      onAddInventory: () => inventoryOpens++,
      onOpenAccount: () => accountOpens++,
    );

    final saleButton = find.text('بيع جديد');
    final inventoryButton = find.text('إدخال كمية');
    final accountButton = find.text('كشف الحساب');
    final partyName = find.text('اسم الطرف');

    expect(saleButton, findsOneWidget);
    expect(inventoryButton, findsOneWidget);
    expect(accountButton, findsOneWidget);
    for (final action in [saleButton, inventoryButton, accountButton]) {
      expect(tester.getTopLeft(action).dy,
          lessThan(tester.getTopLeft(partyName).dy));
    }

    await tester.tap(saleButton);
    await tester.tap(inventoryButton);
    await tester.tap(accountButton);

    expect(selectedRole, 'seller');
    expect(inventoryOpens, 1);
    expect(accountOpens, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('customer actions include customer sale and account only',
      (tester) async {
    String? selectedRole;
    var inventoryOpens = 0;
    var accountOpens = 0;

    await _pumpActions(
      tester,
      party: _party('customer-1', {'customer'}),
      onNewSale: (role) => selectedRole = role,
      onAddInventory: () => inventoryOpens++,
      onOpenAccount: () => accountOpens++,
    );

    expect(find.text('بيع جديد'), findsOneWidget);
    expect(find.text('كشف الحساب'), findsOneWidget);
    expect(find.text('إدخال كمية'), findsNothing);

    await tester.tap(find.text('بيع جديد'));
    await tester.tap(find.text('كشف الحساب'));

    expect(selectedRole, 'customer');
    expect(inventoryOpens, 0);
    expect(accountOpens, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('general account does not get seller or customer actions',
      (tester) async {
    var saleOpens = 0;
    var inventoryOpens = 0;
    var accountOpens = 0;

    await _pumpActions(
      tester,
      party: _party('general-1', <String>{}),
      onNewSale: (_) => saleOpens++,
      onAddInventory: () => inventoryOpens++,
      onOpenAccount: () => accountOpens++,
    );

    expect(find.text('كشف الحساب'), findsOneWidget);
    expect(find.text('بيع جديد'), findsNothing);
    expect(find.text('إدخال كمية'), findsNothing);

    await tester.tap(find.text('كشف الحساب'));

    expect(saleOpens, 0);
    expect(inventoryOpens, 0);
    expect(accountOpens, 1);
    expect(tester.takeException(), isNull);
  });
}
