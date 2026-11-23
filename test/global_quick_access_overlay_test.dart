import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:market_accounting/core/widgets/global_quick_access_overlay.dart';

void main() {
  setUp(() {
    GlobalQuickAccessOverlay.visible.value = true;
  });

  tearDown(() {
    GlobalQuickAccessOverlay.visible.value = false;
  });

  testWidgets('يعرض زر الوصول السريع ويمكن سحبه ويفتح واجهات التطبيق',
      (tester) async {
    await tester.view.setPhysicalSize(const Size(900, 1600));
    await tester.view.setDevicePixelRatio(1);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: GlobalQuickAccessOverlay.navigatorKey,
        builder: (context, child) => GlobalQuickAccessOverlay(
          child: child ?? const SizedBox.shrink(),
        ),
        home: const Scaffold(body: Center(child: Text('محتوى الشاشة'))),
      ),
    );

    final floatingButton = find.byType(FloatingActionButton);
    expect(floatingButton, findsOneWidget);

    await tester.drag(floatingButton, const Offset(-120, -180));
    await tester.pumpAndSettle();
    expect(floatingButton, findsOneWidget);

    await tester.tap(floatingButton);
    await tester.pumpAndSettle();

    for (final label in [
      'المبيعات',
      'الأطراف والعملاء',
      'الصناديق',
      'التقارير',
      'دفعة جديدة',
      'الحسابات والحركات',
      'المصروفات',
      'الضريبة اليومية',
      'دفتر اليومية',
    ]) {
      expect(find.text(label), findsOneWidget);
    }

    expect(find.text('عملية بيع جديدة'), findsNothing);
    expect(find.text('إضافة مصروف'), findsNothing);
    expect(find.text('إضافة ضريبة'), findsNothing);
  });
}
