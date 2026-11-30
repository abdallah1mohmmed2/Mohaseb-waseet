import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/features/dashboard/presentation/account_search_field.dart';

void main() {
  testWidgets('typing after selecting an account invalidates stale key', (tester) async {
    String? selectedKey;
    final selections = <String?>[];
    final textChanges = <String>[];
    const options = [
      {'key': 'account-a', 'name': 'Alpha Account', 'type': 'party'},
      {'key': 'account-b', 'name': 'Beta Account', 'type': 'party'},
    ];

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(builder: (context, setState) => AccountSearchField(
          label: 'الحساب',
          options: options,
          selectedKey: selectedKey,
          onSelected: (value) {
            setState(() => selectedKey = value);
            selections.add(value);
          },
          onTextChanged: textChanges.add,
        )),
      ),
    ));

    final field = find.byType(TextField);
    await tester.enterText(field, 'Alpha');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alpha Account').last);
    await tester.pumpAndSettle();

    expect(selectedKey, 'account-a');
    expect(selections, contains('account-a'));

    await tester.enterText(field, 'Beta Account');
    await tester.pump();

    expect(selectedKey, isNull);
    expect(selections.last, isNull);
    expect(textChanges.last, 'Beta Account');
    expect(find.text('Beta Account'), findsWidgets);
  });

  testWidgets('clear action removes text and selection', (tester) async {
    String? selectedKey = 'account-a';
    final selections = <String?>[];
    const options = [
      {'key': 'account-a', 'name': 'Alpha Account', 'type': 'party'},
    ];

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(builder: (context, setState) => AccountSearchField(
          label: 'الحساب',
          options: options,
          selectedKey: selectedKey,
          onSelected: (value) {
            setState(() => selectedKey = value);
            selections.add(value);
          },
        )),
      ),
    ));

    await tester.tap(find.byTooltip('مسح'));
    await tester.pump();

    expect(selectedKey, isNull);
    expect(selections, contains(null));
    expect(tester.widget<TextField>(find.byType(TextField)).controller?.text, '');
  });
}
