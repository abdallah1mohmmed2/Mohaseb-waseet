import 'package:flutter/material.dart';

import '../../features/dashboard/presentation/dashboard_quick_actions.dart';
import '../../features/dashboard/presentation/functional_pages.dart';
import 'future_animations.dart';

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

class _GlobalQuickAccessOverlayState extends State<GlobalQuickAccessOverlay> {
  // يحتفظ موضع الزر أثناء التنقل بين صفحات التطبيق.
  double _right = 16;
  double _bottom = 118;

  Widget? _pageFor(DashboardNavigationAction action) {
    if (action.page != null) return action.page;
    switch (action.tabIndex) {
      case 1:
        return SalesPage();
      case 2:
        return CustomersPage();
      case 3:
        return AccountMovementsPage();
      case 4:
        return ReportsPage();
      default:
        return null;
    }
  }

  Future<void> _openQuickAccess() async {
    final navigator = navigatorKey.currentState;
    final navigatorContext = navigator?.overlay?.context;
    if (navigatorContext == null) return;
    await showModalBottomSheet<void>(
      context: navigatorContext,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) {
        final actions = buildDashboardNavigationActions();
        final scheme = Theme.of(sheetContext).colorScheme;
        return Padding(
          padding: const EdgeInsets.fromLTRB(14, 2, 14, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'الوصول السريع',
                style: Theme.of(sheetContext).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w900,
                    ),
              ),
              const SizedBox(height: 10),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(sheetContext).size.height * .68,
                ),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: actions.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                  itemBuilder: (context, index) {
                    final action = actions[index];
                    return Card(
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
                          final page = _pageFor(action);
                          if (page == null) return;
                          final navigator =
                              Navigator.of(sheetContext, rootNavigator: true);
                          navigator.pop();
                          navigator.push<void>(
                            FuturePageRoute<void>(page: page),
                          );
                        },
                      ),
                    );
                  },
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
