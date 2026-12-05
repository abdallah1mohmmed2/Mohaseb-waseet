import 'dart:async';

import 'package:flutter/material.dart';

import '../../features/dashboard/presentation/functional_pages.dart';
import '../../features/dashboard/presentation/advanced_pages.dart' hide money;

/// يعرض زر الوصول السريع فوق جميع صفحات التطبيق بعد الدخول إلى لوحة التحكم.
class GlobalQuickAccessOverlay extends StatefulWidget {
  const GlobalQuickAccessOverlay({super.key, required this.child});

  final Widget child;

  static final ValueNotifier<bool> visible = ValueNotifier<bool>(false);
  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();

  @override
  State<GlobalQuickAccessOverlay> createState() =>
      _GlobalQuickAccessOverlayState();
}

typedef _QuickFormAction = ({
  String label,
  IconData icon,
  Future<void> Function(BuildContext context) open,
});

class _GlobalQuickAccessOverlayState extends State<GlobalQuickAccessOverlay> {
  // يحتفظ موضع الزر أثناء التنقل بين صفحات التطبيق.
  double _right = 16;
  double _bottom = 118;

  /// هذه القائمة مخصصة للفورمات المختصرة فقط، ولا تستخدم اختصارات
  /// التنقل إلى الصفحات الكاملة الموجودة في بطاقة الشاشة الرئيسية.
  List<_QuickFormAction> _quickFormActions() => [
        (
          label: 'عملية بيع جديدة',
          icon: Icons.add_shopping_cart_rounded,
          open: (context) => showQuickSaleForm(context),
        ),
        (
          label: 'تسجيل دفعة',
          icon: Icons.payments_outlined,
          open: (context) => showQuickPaymentForm(context),
        ),
        (
          label: 'إضافة مصروف',
          icon: Icons.money_off_rounded,
          open: (context) => showQuickExpenseForm(context),
        ),
        (
          label: 'إضافة ضريبة',
          icon: Icons.receipt_long_rounded,
          open: (context) => showQuickDailyTaxForm(context),
        ),
      ];

  Future<void> _openQuickAccess() async {
    final navigator = GlobalQuickAccessOverlay.navigatorKey.currentState;
    final navigatorContext = navigator?.overlay?.context;
    if (navigator == null || navigatorContext == null) return;

    final actions = _quickFormActions();
    await showModalBottomSheet<void>(
      context: navigatorContext,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) {
        final scheme = Theme.of(sheetContext).colorScheme;
        return Padding(
          padding: const EdgeInsets.fromLTRB(14, 2, 14, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'الفورمات المختصرة',
                style: Theme.of(sheetContext).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w900,
                    ),
              ),
              const SizedBox(height: 10),
              ...actions.map(
                (action) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Card(
                    margin: EdgeInsets.zero,
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: scheme.primaryContainer,
                        child: Icon(
                          action.icon,
                          color: scheme.onPrimaryContainer,
                        ),
                      ),
                      title: Text(
                        action.label,
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      trailing: const Icon(Icons.chevron_left_rounded),
                      onTap: () {
                        Navigator.of(sheetContext, rootNavigator: true).pop();
                        unawaited(action.open(navigatorContext));
                      },
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: GlobalQuickAccessOverlay.visible,
      builder: (context, isVisible, _) {
        if (!isVisible) return widget.child;
        return LayoutBuilder(
          builder: (context, constraints) {
            final maxRight =
                (constraints.maxWidth - 178).clamp(8.0, double.infinity);
            final maxBottom =
                (constraints.maxHeight - 64).clamp(8.0, double.infinity);
            _right = _right.clamp(8.0, maxRight).toDouble();
            _bottom = _bottom.clamp(8.0, maxBottom).toDouble();
            return Stack(
              fit: StackFit.expand,
              children: [
                widget.child,
                Positioned(
                  right: _right,
                  bottom: _bottom,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanUpdate: (details) {
                      setState(() {
                        _right = (_right - details.delta.dx)
                            .clamp(8.0, maxRight)
                            .toDouble();
                        _bottom = (_bottom - details.delta.dy)
                            .clamp(8.0, maxBottom)
                            .toDouble();
                      });
                    },
                    child: FloatingActionButton.extended(
                      heroTag: 'global_quick_access_fab',
                      onPressed: _openQuickAccess,
                      icon: const Icon(Icons.bolt_rounded),
                      label: const Text('الوصول السريع'),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
