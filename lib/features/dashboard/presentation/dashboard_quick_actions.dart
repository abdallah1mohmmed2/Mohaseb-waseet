import 'package:flutter/material.dart';

import '../../../core/store/app_store.dart';
import '../../../core/widgets/future_animations.dart';
import 'advanced_pages.dart' hide money;
import 'functional_pages.dart';

typedef DashboardQuickAction = ({
  String label,
  IconData icon,
  Widget page,
});

/// المصدر الوحيد لتعريف اختصارات لوحة التحكم ووجهاتها.
List<DashboardQuickAction> buildDashboardQuickActions() => [
      (
        label: 'عملية بيع جديدة',
        icon: Icons.add_shopping_cart_rounded,
        page: const TransactionEntryPage(initialTab: 0),
      ),
      (
        label: 'تسجيل دفعة',
        icon: Icons.payments_outlined,
        page: const TransactionEntryPage(initialTab: 1),
      ),
      (
        label: 'قيد يومي من / إلى',
        icon: Icons.swap_horiz_rounded,
        page: const AccountMovementsPage(),
      ),
      (
        label: 'إدارة الصناديق',
        icon: Icons.account_balance_wallet_outlined,
        page: const CashBoxesPage(),
      ),
      (
        label: "حسابات ${AppStore.instance.term('expensePlural')}",
        icon: Icons.money_off,
        page: const ExpensesPage(),
      ),
      (
        label: 'الضريبة اليومية',
        icon: Icons.receipt_long,
        page: const DailyTaxPage(),
      ),
      (
        label: 'التقارير',
        icon: Icons.bar_chart_rounded,
        page: const ReportsPage(),
      ),
    ];

/// توحيد طريقة فتح الوجهة بين الاختصارات الأصلية والعائمة.
Future<void> openDashboardQuickAction(
  BuildContext context,
  DashboardQuickAction action,
) =>
    Navigator.of(context).push(
      FuturePageRoute(page: action.page),
    );
