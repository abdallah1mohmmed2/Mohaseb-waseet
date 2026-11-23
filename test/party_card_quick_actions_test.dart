import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/features/dashboard/presentation/functional_pages.dart';

void main() {
  testWidgets('party quick actions appear above the party name and navigate',
      (tester) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var saleOpens = 0;
    var accountOpens = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                PartyCardQuickActions(
                  onNewSale: () => saleOpens++,
                  onOpenAccount: () => accountOpens++,
                ),
                const Text('اسم الطرف'),
              ],
            ),
          ),
        ),
      ),
    );

    final saleButton = find.text('بيع جديد');
    final accountButton = find.text('كشف الحساب');
    final partyName = find.text('اسم الطرف');

    expect(saleButton, findsOneWidget);
    expect(accountButton, findsOneWidget);
    expect(
      tester.getTopLeft(saleButton).dy,
      lessThan(tester.getTopLeft(partyName).dy),
    );
    expect(
      tester.getTopLeft(accountButton).dy,
      lessThan(tester.getTopLeft(partyName).dy),
    );

    await tester.tap(saleButton);
    await tester.tap(accountButton);

    expect(saleOpens, 1);
    expect(accountOpens, 1);
    expect(tester.takeException(), isNull);
  });
}
