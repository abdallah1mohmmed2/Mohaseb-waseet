import 'package:flutter/material.dart';

import '../../../core/store/app_store.dart';
import '../../../core/widgets/future_animations.dart';
import 'advanced_pages.dart' hide money;
import 'functional_pages.dart';

typedef DashboardQuickAction = ({
  String label,
  IconData icon,
  Widget? page,
  Future<void> Function(BuildContext context)? openForm,
});

/// مصدر موحد للاختصارات؛ الفورمات الأربعة تفتح سريعاً والبقية تفتح صفحاتها.
List<DashboardQuickAction> buildDashboardQuickActions() => [
      (
        label: 'عملية بيع جديدة',
        icon: Icons.add_shopping_cart_rounded,
        page: null,
        openForm: showQuickSaleForm,
      ),
      (
        label: 'تسجيل دفعة',
        icon: Icons.payments_outlined,
        page: null,
        openForm: showQuickPaymentForm,
      ),
      (
        label: 'قيد يومي من / إلى',
        icon: Icons.swap_horiz_rounded,
        page: const AccountMovementsPage(),
        openForm: null,
      ),
      (
        label: 'إدارة الصناديق',
        icon: Icons.account_balance_wallet_outlined,
        page: const CashBoxesPage(),
        openForm: null,
      ),
      (
        label: 'إضافة مصروف',
        icon: Icons.money_off_rounded,
        page: null,
        openForm: showQuickExpenseForm,
      ),
      (
        label: 'إضافة ضريبة',
        icon: Icons.receipt_long_rounded,
        page: null,
        openForm: showQuickDailyTaxForm,
      ),
      (
        label: 'التقارير',
        icon: Icons.bar_chart_rounded,
        page: const ReportsPage(),
        openForm: null,
      ),
    ];

/// فتح الفورم السريع أو الانتقال إلى الصفحة الأصلية حسب نوع الاختصار.
Future<void> openDashboardQuickAction(
  BuildContext context,
  DashboardQuickAction action,
) async {
  final openForm = action.openForm;
  if (openForm != null) {
    await openForm(context);
    return;
  }

  final page = action.page;
  if (page == null) return;
  await Navigator.of(context).push<void>(
    FuturePageRoute<void>(page: page),
  );
}
