import 'package:flutter_test/flutter_test.dart';

import '../lib/features/dashboard/presentation/dashboard_quick_actions.dart';
import '../lib/features/dashboard/presentation/functional_pages.dart';

void main() {
  group('Dashboard quick actions', () {
    test('defines the seven dashboard shortcuts in the expected order', () {
      final actions = buildDashboardQuickActions();

      expect(actions, hasLength(7));
      expect(
        actions.map((action) => action.label).toList(),
        [
          'عملية بيع جديدة',
          'تسجيل دفعة',
          'قيد يومي من / إلى',
          'إدارة الصناديق',
          'إضافة مصروف',
          'إضافة ضريبة',
          'التقارير',
        ],
      );
    });

    test('opens only sale, payment, expense and tax as quick forms', () {
      final actions = buildDashboardQuickActions();

      for (final index in [0, 1, 4, 5]) {
        expect(actions[index].openForm, isNotNull);
        expect(actions[index].page, isNull);
      }
    });

    test('keeps all remaining shortcuts connected to their original pages', () {
      final actions = buildDashboardQuickActions();

      for (final index in [2, 3, 6]) {
        expect(actions[index].openForm, isNull);
        expect(actions[index].page, isNotNull);
      }
      expect(actions[2].page, isA<AccountMovementsPage>());
      expect(actions[3].page, isA<CashBoxesPage>());
      expect(actions[6].page, isA<ReportsPage>());
    });
  });
}
