import 'package:flutter_test/flutter_test.dart';

import '../lib/features/dashboard/presentation/dashboard_quick_actions.dart';
import '../lib/features/dashboard/presentation/functional_pages.dart';
import '../lib/features/dashboard/presentation/advanced_pages.dart'
    hide money;
import '../lib/features/dashboard/presentation/accounting_books_pages.dart';

void main() {
  group('Dashboard navigation shortcuts', () {
    test('defines nine main screen shortcuts in the requested order', () {
      final actions = buildDashboardNavigationActions();

      expect(actions, hasLength(9));
      expect(
        actions.map((action) => action.label).toList(),
        [
          'المبيعات',
          'الأطراف والعملاء',
          'الصناديق',
          'التقارير',
          'دفعة جديدة',
          'الحسابات والحركات',
          'المصروفات',
          'الضريبة اليومية',
          'دفتر اليومية',
        ],
      );
    });

    test('routes primary tabs to their existing dashboard destinations', () {
      final actions = buildDashboardNavigationActions();

      expect(actions[0].tabIndex, 1);
      expect(actions[1].tabIndex, 2);
      expect(actions[3].tabIndex, 4);
      expect(actions[5].tabIndex, 3);
      for (final index in [0, 1, 3, 5]) {
        expect(actions[index].page, isNull);
      }
    });

    test('opens the existing additional pages for the remaining shortcuts',
        () {
      final actions = buildDashboardNavigationActions();

      expect(actions[2].page, isA<CashBoxesPage>());
      expect(actions[4].page, isA<TransactionEntryPage>());
      expect(actions[6].page, isA<ExpensesPage>());
      expect(actions[7].page, isA<DailyTaxPage>());
      expect(actions[8].page, isA<JournalBookPage>());
      for (final index in [2, 4, 6, 7, 8]) {
        expect(actions[index].tabIndex, isNull);
      }
    });
  });

  group('Dashboard important reports', () {
    test('shows only customer, delivery and tax reports on the home card', () {
      final reports =
          buildDashboardReportShortcuts(customerPlural: 'العملاء');

      expect(reports, hasLength(3));
      expect(reports.map((report) => report.label).toList(), [
        'تقرير العملاء',
        'تقرير المسلّمات',
        'تقرير الضرائب',
      ]);
      expect(reports.map((report) => report.reportTitle).toList(), [
        'تقرير حسابات العملاء',
        'تقرير المسلّمات',
        'تقرير الضرائب فقط',
      ]);
    });
  });
}
