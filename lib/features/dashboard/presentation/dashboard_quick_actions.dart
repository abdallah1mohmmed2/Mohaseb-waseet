import 'package:flutter/material.dart';

import 'functional_pages.dart';
import 'advanced_pages.dart' hide money;
import 'accounting_books_pages.dart';

typedef DashboardNavigationAction = ({
  String label,
  IconData icon,
  int? tabIndex,
  Widget? page,
});

typedef DashboardReportShortcut = ({
  String label,
  String reportTitle,
  IconData icon,
});

/// تسعة اختصارات مرتبطة بالشاشات الأصلية في القائمة الجانبية.
List<DashboardNavigationAction> buildDashboardNavigationActions() => [
      (
        label: 'المبيعات',
        icon: Icons.point_of_sale_rounded,
        tabIndex: 1,
        page: null,
      ),
      (
        label: 'الأطراف والعملاء',
        icon: Icons.people_alt_rounded,
        tabIndex: 2,
        page: null,
      ),
      (
        label: 'الصناديق',
        icon: Icons.account_balance_wallet_outlined,
        tabIndex: null,
        page: const CashBoxesPage(),
      ),
      (
        label: 'التقارير',
        icon: Icons.bar_chart_rounded,
        tabIndex: 4,
        page: null,
      ),
      (
        label: 'دفعة جديدة',
        icon: Icons.payments_outlined,
        tabIndex: null,
        page: const TransactionEntryPage(initialTab: 1),
      ),
      (
        label: 'الحسابات والحركات',
        icon: Icons.swap_horiz_rounded,
        tabIndex: 3,
        page: null,
      ),
      (
        label: 'المصروفات',
        icon: Icons.money_off_rounded,
        tabIndex: null,
        page: const ExpensesPage(),
      ),
      (
        label: 'الضريبة اليومية',
        icon: Icons.receipt_long_rounded,
        tabIndex: null,
        page: const DailyTaxPage(),
      ),
      (
        label: 'دفتر اليومية',
        icon: Icons.menu_book_rounded,
        tabIndex: null,
        page: const JournalBookPage(),
      ),
    ];

/// ثلاثة تقارير مطلوبة حالياً؛ بقية تقارير المركز تبقى متاحة داخله.
List<DashboardReportShortcut> buildDashboardReportShortcuts({
  required String customerPlural,
}) =>
    [
      (
        label: 'تقرير العملاء',
        reportTitle: 'تقرير حسابات ' + customerPlural,
        icon: Icons.people_alt_outlined,
      ),
      (
        label: 'تقرير المسلّمات',
        reportTitle: 'تقرير المسلّمات',
        icon: Icons.assignment_turned_in_outlined,
      ),
      (
        label: 'تقرير الضرائب',
        reportTitle: 'تقرير الضرائب فقط',
        icon: Icons.receipt_long_outlined,
      ),
    ];
