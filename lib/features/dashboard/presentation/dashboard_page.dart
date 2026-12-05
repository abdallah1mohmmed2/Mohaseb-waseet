import 'dart:async';

import 'package:flutter/material.dart';

import 'functional_pages.dart';
import 'dashboard_quick_actions.dart';
import 'advanced_pages.dart' hide money;
import 'google_drive_backup_page.dart';
import 'fiscal_year_page.dart';
import 'fiscal_archive_viewer_page.dart';
import 'accounting_books_pages.dart';
import '../../../core/store/app_store.dart';
import '../../../core/advanced/advanced_store.dart';
import '../../../core/reports/broker_net_income_calculation.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/future_animations.dart';
import '../../../core/widgets/global_quick_access_overlay.dart';
import '../../../core/utils/number_formatters.dart';
import '../../../core/sync/tenant_access_service.dart';
import '../../../core/sync/firebase_usage_meter.dart';
import '../../../core/sync/sync_runtime.dart';

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  int _index = 0;

  @override
  void initState() {
    super.initState();
    GlobalQuickAccessOverlay.visible.value = true;
    unawaited(FirebaseUsageMeter.instance.recordScenario('فتح الصفحة الرئيسية'));
  }

  @override
  void dispose() {
    GlobalQuickAccessOverlay.visible.value = false;
    super.dispose();
  }
  final _scaffoldKey = GlobalKey<ScaffoldState>();

  List<Widget> get _pages => <Widget>[
        _HomeContent(
          onOpenMenu: () => _scaffoldKey.currentState?.openEndDrawer(),
          onOpenTab: (index) => setState(() => _index = index),
          onOpenPage: (page) =>
              Navigator.of(context).push(FuturePageRoute(page: page)),
        ),
        SalesPage(),
        CustomersPage(),
        AccountMovementsPage(),
        ReportsPage(),
        SettingsPage(),
      ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: _scaffoldKey,
      endDrawerEnableOpenDragGesture: true,
      endDrawer: _buildDrawer(context),
      body: Column(
        children: [
          if (SyncRuntime.instance.syncPausedReason != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              color: Theme.of(context).colorScheme.errorContainer,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.cloud_off_outlined,
                      color: Theme.of(context).colorScheme.onErrorContainer),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      SyncRuntime.instance.syncPausedReason!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onErrorContainer,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 360),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(.04, 0),
                    end: Offset.zero,
                  ).animate(animation),
                  child: child,
                ),
              ),
              child: KeyedSubtree(
                  key: ValueKey(_index), child: _pages[_index]),
            ),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (value) => setState(() => _index = value),
          destinations: [
          NavigationDestination(
            icon: Icon(Icons.dashboard_outlined),
            selectedIcon: Icon(Icons.dashboard),
            label: 'الرئيسية',
          ),
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long),
            label: AppStore.instance.term('salePlural'),
          ),
          NavigationDestination(
            icon: Icon(Icons.people_outline),
            selectedIcon: Icon(Icons.people),
            label: 'الأطراف',
          ),
          NavigationDestination(
            icon: Icon(Icons.inventory_2_outlined),
            selectedIcon: Icon(Icons.swap_horiz),
            label: 'الحسابات',
          ),
          NavigationDestination(
            icon: Icon(Icons.bar_chart_outlined),
            selectedIcon: Icon(Icons.bar_chart),
            label: 'التقارير',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings),
            label: 'الإعدادات',
          ),
        ],
      ),
    );
  }

  Widget _buildDrawer(BuildContext context) {
    void selectTab(int index) {
      Navigator.of(context).pop();
      if (mounted) setState(() => _index = index);
    }

    void openPage(Widget page) {
      Navigator.of(context).pop();
      Navigator.of(context).push(FuturePageRoute(page: page));
    }

    Widget item(IconData icon, String title, VoidCallback onTap) => ListTile(
          leading: Icon(icon),
          title: Text(title),
          onTap: onTap,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        );
    return Drawer(
      child: SafeArea(
          child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
              children: [
            const DrawerHeader(
                decoration: BoxDecoration(),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.account_balance_rounded, size: 42),
                      SizedBox(height: 12),
                      Text('Market Accounting',
                          style: TextStyle(
                              fontSize: 20, fontWeight: FontWeight.w900)),
                      Text('قائمة الشاشات والتنقل السريع')
                    ])),
            const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Text('التشغيل اليومي',
                    style: TextStyle(fontWeight: FontWeight.w900))),
            item(Icons.dashboard_outlined, 'الرئيسية', () => selectTab(0)),
            item(Icons.receipt_long_outlined, AppStore.instance.term('salePlural'), () => selectTab(1)),
            item(Icons.people_outline, "الأطراف و${AppStore.instance.term('customerPlural')}", () => selectTab(2)),
            item(Icons.swap_horiz, 'الحسابات والحركات', () => selectTab(3)),
            item(Icons.bar_chart_outlined, 'التقارير', () => selectTab(4)),
            const Divider(),
            const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Text('الشاشات الإضافية',
                    style: TextStyle(fontWeight: FontWeight.w900))),
            item(Icons.payments_outlined, 'دفعة جديدة',
                () => openPage(const TransactionEntryPage(initialTab: 1))),
            item(Icons.account_balance_wallet_outlined, 'الصناديق',
                () => openPage(const CashBoxesPage())),
            item(Icons.money_off, AppStore.instance.term('expensePlural'),
                () => openPage(const ExpensesPage())),
            item(Icons.receipt_long, 'الضريبة اليومية',
                () => openPage(const DailyTaxPage())),
            item(Icons.event_note_outlined, 'دفتر اليومية',
                () => openPage(const JournalBookPage())),
            item(Icons.account_tree_outlined, 'دفتر الأستاذ العام',
                () => openPage(const GeneralLedgerPage())),
            item(Icons.handshake_outlined, 'التسويات',
                () => openPage(const SettlementsPage())),
            item(Icons.fact_check_outlined, 'الإقفال اليومي',
                () => openPage(const DailyClosingPage())),
            item(Icons.event_repeat, 'السنوات المالية والإقفال السنوي',
                () => openPage(const FiscalYearPage())),
            item(Icons.inventory_2_outlined, 'أرشيف السنوات المالية',
                () => openPage(const FiscalArchiveViewerPage())),
            item(Icons.cloud_outlined, 'نسخ Google Drive',
                () => openPage(const GoogleDriveBackupPage())),
            const Divider(),
            item(Icons.settings_outlined, 'الإعدادات', () => selectTab(5)),
          ])),
    );
  }
}

class _HomeContent extends StatefulWidget {
  const _HomeContent({
    this.onOpenMenu,
    this.onOpenTab,
    this.onOpenPage,
  });
  final VoidCallback? onOpenMenu;
  final ValueChanged<int>? onOpenTab;
  final ValueChanged<Widget>? onOpenPage;
  @override
  State<_HomeContent> createState() => _HomeContentState();
}

class _HomeContentState extends State<_HomeContent> {
  int _periodIndex = 0;
  int _homeCardsPage = 0;
  final PageController _homeCardsController = PageController();

  @override
  void dispose() {
    _homeCardsController.dispose();
    super.dispose();
  }

  void _openNavigationAction(DashboardNavigationAction action) {
    final tabIndex = action.tabIndex;
    if (tabIndex != null) {
      widget.onOpenTab?.call(tabIndex);
      return;
    }
    final page = action.page;
    if (page != null) widget.onOpenPage?.call(page);
  }

  Widget _homeCardShell({
    required IconData icon,
    required String title,
    required String subtitle,
    required Widget child,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(26),
        side: BorderSide(color: scheme.primary.withValues(alpha: .22)),
      ),
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: AlignmentDirectional.topStart,
            end: AlignmentDirectional.bottomEnd,
            colors: [
              scheme.primary.withValues(alpha: .075),
              scheme.surface,
              scheme.secondary.withValues(alpha: .045),
            ],
          ),
        ),
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Icon(icon, color: scheme.primary, size: 23),
              const SizedBox(width: 9),
              Expanded(
                child: Text(title,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w900)),
              ),
            ]),
            const SizedBox(height: 4),
            Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 10),
            Expanded(child: child),
          ],
        ),
      ),
    );
  }

  Widget _navigationShortcutsCard() {
    final actions = buildDashboardNavigationActions();
    final scheme = Theme.of(context).colorScheme;
    return _homeCardShell(
      icon: Icons.bolt_rounded,
      title: 'العمليات السريعة',
      subtitle: 'افتح الشاشات الرئيسية مباشرة',
      child: GridView.builder(
        padding: EdgeInsets.zero,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: actions.length,
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          crossAxisSpacing: 9,
          mainAxisSpacing: 9,
          childAspectRatio: 1.12,
        ),
        itemBuilder: (context, index) {
          final action = actions[index];
          return Material(
            color: scheme.primary.withValues(alpha: .065),
            borderRadius: BorderRadius.circular(17),
            child: InkWell(
              borderRadius: BorderRadius.circular(17),
              onTap: () => _openNavigationAction(action),
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(17),
                  border: Border.all(
                      color: scheme.primary.withValues(alpha: .18)),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 7),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(action.icon, color: scheme.primary, size: 27),
                    const SizedBox(height: 7),
                    Text(
                      action.label,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 11, fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _importantReportsCard() {
    final reports = buildDashboardReportShortcuts(
      customerPlural: AppStore.instance.term('customerPlural'),
    );
    final scheme = Theme.of(context).colorScheme;
    return _homeCardShell(
      icon: Icons.assessment_outlined,
      title: 'التقارير المهمة',
      subtitle: 'التقارير الأكثر استخداماً',
      child: Column(
        children: [
          for (final report in reports)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Material(
                  color: scheme.primary.withValues(alpha: .055),
                  borderRadius: BorderRadius.circular(16),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => widget.onOpenPage?.call(
                      ReportDetailPage(title: report.reportTitle),
                    ),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 13),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                            color: scheme.primary.withValues(alpha: .16)),
                      ),
                      child: Row(children: [
                        Icon(report.icon, color: scheme.primary, size: 24),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(report.label,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w800)),
                        ),
                        const Icon(Icons.chevron_left_rounded),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _homeCardsSection() {
    final scheme = Theme.of(context).colorScheme;
    return Column(children: [
      SizedBox(
        height: 410,
        child: PageView(
          controller: _homeCardsController,
          onPageChanged: (page) => setState(() => _homeCardsPage = page),
          children: [
            _navigationShortcutsCard(),
            _importantReportsCard(),
          ],
        ),
      ),
      const SizedBox(height: 9),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _homeCardPageIndicator(
            label: 'العمليات السريعة',
            selected: _homeCardsPage == 0,
            color: scheme.primary,
            onTap: () => _homeCardsController.animateToPage(
              0,
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
            ),
          ),
          const SizedBox(width: 9),
          _homeCardPageIndicator(
            label: 'التقارير المهمة',
            selected: _homeCardsPage == 1,
            color: scheme.primary,
            onTap: () => _homeCardsController.animateToPage(
              1,
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
            ),
          ),
        ],
      ),
      const SizedBox(height: 3),
      Text(
        'اسحب يميناً أو يساراً للتبديل بين الاختصارات والتقارير',
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ]);
  }

  Widget _homeCardPageIndicator({
    required String label,
    required bool selected,
    required Color color,
    required VoidCallback onTap,
  }) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      decoration: BoxDecoration(
        color: selected ? color.withValues(alpha: .13) : Colors.transparent,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: color.withValues(alpha: selected ? .65 : .2)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(
              selected ? Icons.radio_button_checked : Icons.circle_outlined,
              size: 12,
              color: color,
            ),
            const SizedBox(width: 7),
            Text(label,
                style: const TextStyle(
                    fontSize: 11, fontWeight: FontWeight.w800)),
          ]),
        ),
      ),
    );
  }

  Future<void> _showNotifications() async {
    try {
      final items = await TenantAccessService().fetchNotifications();
      if (!mounted) return;
      await showDialog<void>(
          context: context,
          builder: (dialogContext) => AlertDialog(
                title: const Text('الإشعارات'),
                content: SizedBox(
                  width: 420,
                  child: items.isEmpty
                      ? const Text('لا توجد إشعارات جديدة')
                      : ListView.separated(
                          shrinkWrap: true,
                          itemCount: items.length,
                          separatorBuilder: (_, __) => const Divider(),
                          itemBuilder: (_, index) {
                            final item = items[index];
                            return ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: const Icon(Icons.campaign_outlined),
                                title: Text(item.title),
                                subtitle: Text(item.body));
                          },
                        ),
                ),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dialogContext),
                      child: const Text('إغلاق'))
                ],
              ));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$error')));
      }
    }
  }

  DateTime _periodStart(DateTime now, int index) {
    final day = DateTime(now.year, now.month, now.day);
    if (index == 1) return day.subtract(Duration(days: day.weekday - 1));
    if (index == 2) return DateTime(now.year, now.month, 1);
    return day;
  }

  String _periodLabel(int index) =>
      const ['اليوم', 'هذا الأسبوع', 'هذا الشهر'][index];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final store = AppStoreScope.of(context);
    final now = DateTime.now();
    final start = _periodStart(now, _periodIndex);
    final end = _periodIndex == 0
        ? start.add(const Duration(days: 1))
        : _periodIndex == 1
            ? start.add(const Duration(days: 7))
            : DateTime(now.year, now.month + 1, 1);
    final periodSales = store.sales
        .where((sale) =>
            !sale.voided &&
            !sale.createdAt.isBefore(start) &&
            sale.createdAt.isBefore(end))
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final periodMovements = store.movements
        .where((movement) =>
            !movement.createdAt.isBefore(start) &&
            movement.createdAt.isBefore(end))
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final periodTotal = periodSales.fold(0.0, (sum, sale) => sum + sale.gross);
    return Scaffold(
      appBar: AppBar(
          leading: IconButton(
              tooltip: 'القائمة الجانبية',
              onPressed: widget.onOpenMenu,
              icon: const Icon(Icons.menu)),
          title: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('لوحة التحكم'),
                Text('ملخص العمل الفعلي', style: TextStyle(fontSize: 12))
              ]),
          actions: [
            IconButton(
                onPressed: _showNotifications,
                icon: const Icon(Icons.notifications_none_rounded)),
            const Padding(
                padding: EdgeInsetsDirectional.only(end: 16),
                child: CircleAvatar(child: Icon(Icons.person_outline)))
          ]),
      body: DecoratedBox(
        decoration: BoxDecoration(
            gradient: LinearGradient(
                begin: Alignment.topRight,
                end: Alignment.bottomLeft,
                colors: [
              Theme.of(context).scaffoldBackgroundColor,
              Theme.of(context).colorScheme.primary.withValues(alpha: .035),
              Theme.of(context).colorScheme.secondary.withValues(alpha: .045)
            ])),
        child: LayoutBuilder(builder: (context, constraints) {
          final columns = constraints.maxWidth >= 900 ? 4 : 2;
          return ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
              children: [
                SizedBox(
                  height: 170,
                  child: PageView.builder(
                    itemCount: 3,
                    onPageChanged: (value) =>
                        setState(() => _periodIndex = value),
                    itemBuilder: (context, index) {
                      final pageStart = _periodStart(now, index);
                      final pageEnd = index == 0
                          ? pageStart.add(const Duration(days: 1))
                          : index == 1
                              ? pageStart.add(const Duration(days: 7))
                              : DateTime(now.year, now.month + 1, 1);
                      final sales = store.sales
                          .where((sale) =>
                              !sale.voided &&
                              !sale.createdAt.isBefore(pageStart) &&
                              sale.createdAt.isBefore(pageEnd))
                          .toList();
                      final total =
                          sales.fold(0.0, (sum, sale) => sum + sale.gross);
                      return Container(
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: BoxDecoration(
                            gradient: const LinearGradient(
                                begin: AlignmentDirectional.topStart,
                                end: AlignmentDirectional.bottomEnd,
                                colors: [
                                  AppColors.electric,
                                  AppColors.violet,
                                  AppColors.cyan
                                ]),
                            borderRadius: BorderRadius.circular(26),
                            boxShadow: [
                              BoxShadow(
                                  color:
                                      AppColors.electric.withValues(alpha: .28),
                                  blurRadius: 24,
                                  offset: const Offset(0, 12))
                            ]),
                        child: Padding(
                            padding: const EdgeInsets.all(22),
                            child: Row(children: [
                              Expanded(
                                  child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                    Text(
                                        "إجمالي ${AppStore.instance.term('salePlural')} ${_periodLabel(index)}",
                                        style: theme.textTheme.titleMedium
                                            ?.copyWith(color: Colors.white70)),
                                    const SizedBox(height: 8),
                                    Text(money(total),
                                        style: theme.textTheme.headlineMedium
                                            ?.copyWith(
                                                color: Colors.white,
                                                fontWeight: FontWeight.w800)),
                                    const SizedBox(height: 4),
                                    Text('${sales.length} عملية فعلية',
                                        style: const TextStyle(
                                            color: Colors.white70))
                                  ])),
                              Container(
                                  padding: const EdgeInsets.all(16),
                                  decoration: BoxDecoration(
                                      color:
                                          Colors.white.withValues(alpha: .14),
                                      shape: BoxShape.circle),
                                  child: const Icon(Icons.trending_up_rounded,
                                      color: Colors.white, size: 32)),
                            ])),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 8),
                Center(
                    child: Text(
                        'اسحب يمينًا أو يسارًا للتبديل بين اليوم والأسبوع والشهر · ${_periodLabel(_periodIndex)}',
                        style: theme.textTheme.bodySmall)),
                const SizedBox(height: 18),
                _FinancialKpiPanel(
                    onOpenReports: () => Navigator.of(context)
                        .push(FuturePageRoute(page: const ReportsPage()))),
                const SizedBox(height: 18),
                GridView.count(
                    crossAxisCount: columns,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childAspectRatio: 1.35,
                    children: [
                      FutureAppear(
                          delay: const Duration(milliseconds: 80),
                          child: _MetricCard(
                              title: 'مبيعات الفترة',
                              value: money(periodTotal),
                              icon: Icons.trending_up_rounded,
                              color: AppColors.teal)),
                      FutureAppear(
                          delay: const Duration(milliseconds: 140),
                          child: _MetricCard(
                              title: 'الأطراف',
                              value: '${store.parties.length}',
                              icon: Icons.people_alt_outlined,
                              color: AppColors.violet)),
                      FutureAppear(
                          delay: const Duration(milliseconds: 200),
                          child: _MetricCard(
                              title: 'الحسابات النشطة',
                              value:
                                  '${store.parties.where((p) => p.active).length}',
                              icon: Icons.hub_outlined,
                              color: AppColors.amber)),
                      FutureAppear(
                          delay: const Duration(milliseconds: 260),
                          child: _MetricCard(
                              title: 'دخل المصلح',
                              value: money(store.brokerIncome),
                              icon: Icons.auto_graph_rounded,
                              color: AppColors.red))
                    ]),
                const SizedBox(height: 22),
                _homeCardsSection(),
                const SizedBox(height: 22),
                Card(
                    child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                  'آخر العمليات الفعلية · ${_periodLabel(_periodIndex)}',
                                  style: theme.textTheme.titleMedium
                                      ?.copyWith(fontWeight: FontWeight.w800)),
                              const SizedBox(height: 14),
                              if (periodSales.isEmpty &&
                                  periodMovements.isEmpty)
                                const _RecentRow(
                                    title: 'لا توجد عمليات في الفترة',
                                    subtitle:
                                        'ستظهر هنا العمليات المسجلة فعليًا',
                                    amount: '—'),
                              ...periodSales.take(5).map((sale) {
                                final customer =
                                    store.findParty(sale.customerId)?.name ??
                                        'عميل غير معروف';
                                return Padding(
                                    padding: const EdgeInsets.only(bottom: 12),
                                    child: _RecentRow(
                                        title:
                                            '${AppStore.instance.term('sale')} إلى $customer',
                                        subtitle:
                                            'عملية بيع · ${sale.createdAt.year}/${sale.createdAt.month}/${sale.createdAt.day}',
                                        amount: money(sale.buyerTotal)));
                              }),
                              ...periodMovements.take(5).map((movement) {
                                final from = store
                                        .findParty(movement.fromPartyId)
                                        ?.name ??
                                    movement.fromPartyId;
                                final to =
                                    store.findParty(movement.toPartyId)?.name ??
                                        movement.toPartyId;
                                return Padding(
                                    padding: const EdgeInsets.only(bottom: 12),
                                    child: _RecentRow(
                                        title: 'تحويل من $from إلى $to',
                                        subtitle:
                                            '${movement.kind} · ${movement.description}',
                                        amount: money(movement.amount)));
                              })
                            ]))),
              ]);
        }),
      ),
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.title,
    required this.value,
    required this.icon,
    required this.color,
  });

  final String title;
  final String value;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
          color: Theme.of(context).cardTheme.color,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: color.withValues(alpha: .13)),
          boxShadow: [
            BoxShadow(
                color: color.withValues(alpha: .08),
                blurRadius: 18,
                offset: const Offset(0, 8))
          ]),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color),
            const Spacer(),
            Text(
              value,
              style: Theme.of(context)
                  .textTheme
                  .titleLarge
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
            Text(title, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}

class _RecentRow extends StatelessWidget {
  const _RecentRow({
    required this.title,
    required this.subtitle,
    required this.amount,
  });

  final String title;
  final String subtitle;
  final String amount;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const CircleAvatar(child: Icon(Icons.swap_horiz_rounded)),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
              Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
        Text(
          amount,
          style: TextStyle(
            color: Theme.of(context).colorScheme.primary,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }
}

class _FinancialKpiPanel extends StatefulWidget {
  const _FinancialKpiPanel({required this.onOpenReports});
  final VoidCallback onOpenReports;
  @override
  State<_FinancialKpiPanel> createState() => _FinancialKpiPanelState();
}

class _FinancialKpiPanelState extends State<_FinancialKpiPanel> {
  int _period = 0;

  ({DateTime? from, DateTime? to, String label}) _range() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (_period == 1) {
      final start = today.subtract(Duration(days: today.weekday - 1));
      return (
        from: start,
        to: start.add(const Duration(days: 7)),
        label: 'هذا الأسبوع'
      );
    }
    if (_period == 2)
      return (
        from: DateTime(now.year, now.month),
        to: DateTime(now.year, now.month + 1),
        label: 'هذا الشهر'
      );
    if (_period == 3)
      return (
        from: DateTime(now.year, 1, 1),
        to: DateTime(now.year + 1, 1, 1),
        label: 'السنة الحالية'
      );
    if (_period == 4) return (from: null, to: null, label: 'كل الفترة');
    return (
      from: today,
      to: today.add(const Duration(days: 1)),
      label: 'اليوم'
    );
  }

  bool _inRange(DateTime date, DateTime? from, DateTime? to) =>
      (from == null || !date.isBefore(from)) &&
      (to == null || date.isBefore(to));

  @override
  Widget build(BuildContext context) {
    final store = AppStoreScope.of(context);
    final range = _range();
    final sales = store.sales
        .where((s) => !s.voided && _inRange(s.createdAt, range.from, range.to));
    final payments = store.payments
        .where((p) => _inRange(p.createdAt, range.from, range.to));
    final expenses = AdvancedStore.instance.expenses
        .where((e) => _inRange(e.createdAt, range.from, range.to));
    final salesTotal = sales.fold<double>(0, (sum, item) => sum + item.gross);
    final paidTotal =
        payments.fold<double>(0, (sum, item) => sum + item.amount);
    final expenseTotal =
        expenses.fold<double>(0, (sum, item) => sum + item.amount);
    final salesTaxes = sales.fold<double>(0, (sum, item) => sum + item.taxes);
    final manualTaxes = store.dailyTaxes
        .where((tax) => _inRange(tax.createdAt, range.from, range.to))
        .fold<double>(0, (sum, item) => sum + item.amount);
    final taxes = salesTaxes + manualTaxes;
    final fees = sales.fold<double>(
        0, (sum, item) => sum + item.fees + item.customerFee);
    final net = calculateBrokerNetIncome(
        commissionIncome: fees,
        operatingTaxes: manualTaxes,
        expenses: expenseTotal,
      );
    double dueOnUs = 0, dueToOthers = 0;
    for (final party in store.parties.where((p) => p.active)) {
      final balance = store.balanceForParty(party.id);
      if (balance >= 0) {
        dueOnUs += balance;
      } else {
        dueToOthers += balance.abs();
      }
    }
    final overallPartyBalance = dueOnUs - dueToOthers;
    Widget metric(String title, double value, Color color, IconData icon) =>
        SizedBox(
          width: 154,
          child: _DashboardKpiCard(
              title: title, value: money(value), color: color, icon: icon),
        );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Expanded(
                child: Text('لوحة المؤشرات المالية',
                    style:
                        TextStyle(fontSize: 18, fontWeight: FontWeight.w900))),
            DropdownButton<int>(
                value: _period,
                underline: const SizedBox.shrink(),
                items: const [
                  DropdownMenuItem(value: 0, child: Text('اليوم')),
                  DropdownMenuItem(value: 1, child: Text('هذا الأسبوع')),
                  DropdownMenuItem(value: 2, child: Text('هذا الشهر')),
                  DropdownMenuItem(value: 3, child: Text('السنة الحالية')),
                  DropdownMenuItem(value: 4, child: Text('كل الفترة')),
                ],
                onChanged: (value) => setState(() => _period = value ?? 0)),
          ]),
          Text(range.label, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 12),
          SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                metric(
                    'الإجمالي الكلي: ${balanceDirection(overallPartyBalance)}',
                    overallPartyBalance.abs(),
                    overallPartyBalance >= 0
                        ? Colors.red.shade700
                        : Colors.green.shade700,
                    Icons.account_balance_wallet_outlined),
                metric(
                    'عليه', dueOnUs, Colors.red.shade700, Icons.arrow_downward),
                metric('له', dueToOthers, Colors.green.shade700,
                    Icons.arrow_upward),
                metric(AppStore.instance.term('salePlural'), salesTotal, Colors.teal, Icons.trending_up),
                metric(
                    'الدفعات', paidTotal, Colors.blue, Icons.payments_outlined),
                metric(AppStore.instance.term('expensePlural'), expenseTotal, Colors.deepOrange,
                    Icons.money_off),
                metric('الضرائب التراكمية', taxes, Colors.purple,
                    Icons.receipt_long),
                metric(
                    'صافي دخل الوسيط',
                    net,
                    net >= 0 ? Colors.green : Colors.red,
                    Icons.assessment_outlined),
              ])),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
                child: Text(
                    'الإجمالي الكلي: ${formatBalanceWithDirection(overallPartyBalance, currency: store.currency)}',
                    style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: dueOnUs >= dueToOthers
                            ? Colors.red.shade700
                            : Colors.green.shade700))),
            TextButton.icon(
                onPressed: widget.onOpenReports,
                icon: const Icon(Icons.bar_chart_outlined),
                label: const Text('التقارير')),
          ]),
        ]),
      ),
    );
  }
}

class _DashboardKpiCard extends StatelessWidget {
  const _DashboardKpiCard(
      {required this.title,
      required this.value,
      required this.color,
      required this.icon});
  final String title, value;
  final Color color;
  final IconData icon;
  @override
  Widget build(BuildContext context) => Container(
        height: 102,
        margin: const EdgeInsets.only(right: 4),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
            color: color.withValues(alpha: .08),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: color.withValues(alpha: .25))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: color, size: 20),
          const Spacer(),
          Text(value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: color, fontWeight: FontWeight.w900, fontSize: 13)),
          Text(title,
              style: Theme.of(context).textTheme.bodySmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis),
        ]),
      );
}
