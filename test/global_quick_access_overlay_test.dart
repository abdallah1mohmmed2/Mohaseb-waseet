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

  testWidgets('يعرض زر الوصول السريع القابل للسحب ويعرض الفورمات المختصرة فقط',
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

    expect(find.text('الفورمات المختصرة'), findsOneWidget);
    for (final label in [
      'عملية بيع جديدة',
      'تسجيل دفعة',
      'إضافة مصروف',
      'إضافة ضريبة',
    ]) {
      expect(find.text(label), findsOneWidget);
    }

    // القائمة العائمة لا تعيد فتح صفحات التنقل الكاملة.
    for (final label in [
      'المبيعات',
      'الأطراف والعملاء',
      'الصناديق',
      'التقارير',
      'الحسابات والحركات',
      'دفتر اليومية',
    ]) {
      expect(find.text(label), findsNothing);
    }
  });
}
