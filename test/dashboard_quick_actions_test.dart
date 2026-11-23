import 'package:flutter_test/flutter_test.dart';

import '../lib/features/dashboard/presentation/dashboard_quick_actions.dart';
import '../lib/features/dashboard/presentation/functional_pages.dart';
import '../lib/features/dashboard/presentation/advanced_pages.dart' hide money;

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
          'حسابات المصروفات',
          'الضريبة اليومية',
          'التقارير',
        ],
      );
    });

    test('keeps each shortcut connected to its existing page type', () {
      final actions = buildDashboardQuickActions();

      expect(actions[0].page, isA<TransactionEntryPage>());
      expect((actions[0].page as TransactionEntryPage).initialTab, 0);
      expect(actions[1].page, isA<TransactionEntryPage>());
      expect((actions[1].page as TransactionEntryPage).initialTab, 1);
      expect(actions[2].page, isA<AccountMovementsPage>());
      expect(actions[3].page, isA<CashBoxesPage>());
      expect(actions[4].page, isA<ExpensesPage>());
      expect(actions[5].page, isA<DailyTaxPage>());
      expect(actions[6].page, isA<ReportsPage>());
    });
  });
}
