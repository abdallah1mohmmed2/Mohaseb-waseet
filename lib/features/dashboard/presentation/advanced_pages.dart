import 'report_period_filter.dart';
import 'quick_form_sheet.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';

import '../../../core/advanced/advanced_store.dart';
import '../../../core/backup/local_backup_service.dart';
import '../../../core/store/app_store.dart';
import '../../../core/reports/report_cache.dart';
import '../../../core/reports/report_export_service.dart';
import '../../../core/reports/unified_pdf_service.dart';
import '../../../core/ledger/ledger_store.dart';
import '../../../core/messaging/customer_messaging_service.dart';
import 'widgets/ledger_daily_invoice_list.dart';
import '../../../core/utils/number_formatters.dart';
import '../../../core/sync/tenant_access_service.dart';
import '../../../core/sync/firebase_usage_meter.dart';

class AdvancedUsersPage extends StatelessWidget {
  const AdvancedUsersPage({super.key});
  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
      future: TenantAccessService().isAdmin(),
      builder: (context, access) {
        if (access.connectionState != ConnectionState.done) {
          return const Scaffold(body: Center(child: CircularProgressIndicator()));
        }
        if (access.data != true) {
          return const Scaffold(body: Center(child: Text('هذه الشاشة متاحة للمدير فقط')));
        }
        return AnimatedBuilder(
            animation: AdvancedStore.instance,
            builder: (context, _) {
              final store = AdvancedStore.instance;
              return Scaffold(
                  appBar: AppBar(
                    title: const Text('المستخدمون والأدوار'),
                    actions: [
                      IconButton(
                          tooltip: 'إشعار للموظفين',
                          icon: const Icon(Icons.notifications_active_outlined),
                          onPressed: () => _sendNotification(context)),
                    ],
                  ),
                  floatingActionButton: FloatingActionButton.extended(
                      onPressed: () => _addUser(context),
                      icon: const Icon(Icons.person_add),
                      label: const Text('مستخدم جديد')),
                  body: ListView(padding: const EdgeInsets.all(20), children: [
                    const Text('الأدوار والصلاحيات',
                        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
                    const SizedBox(height: 10),
                    ...store.users.map((u) => Card(
                        child: ListTile(
                            leading: CircleAvatar(
                                child: Icon(u.role == 'Administrator'
                                    ? Icons.admin_panel_settings
                                    : Icons.person)),
                            title: Text(u.name),
                            subtitle: Text('${u.email}\nالدور: ${u.role}'),
                            isThreeLine: true,
                            trailing: Switch(
                                value: u.active,
                                onChanged: (value) async {
                                  try {
                                    await store.setUserActive(u.id, value);
                                  } catch (error) {
                                    if (context.mounted)
                                      ScaffoldMessenger.of(context).showSnackBar(
                                          SnackBar(content: Text(error.toString())));
                                  }
                                }))))
                  ]));
            });
      });

  Future<void> _sendNotification(BuildContext context) async {
    final title = TextEditingController();
    final body = TextEditingController();
    await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
              title: const Text('إرسال إشعار للموظفين'),
              content: Column(mainAxisSize: MainAxisSize.min, children: [
                TextField(controller: title, decoration: const InputDecoration(labelText: 'عنوان الإشعار')),
                TextField(controller: body, maxLines: 4, decoration: const InputDecoration(labelText: 'نص الإشعار')),
              ]),
              actions: [
                TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
                FilledButton(
                    onPressed: () async {
                      try {
                        await TenantAccessService().sendNotification(title: title.text, body: body.text);
                        if (dialogContext.mounted) Navigator.pop(dialogContext);
                        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم إرسال الإشعار')));
                      } catch (error) {
                        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
                      }
                    },
                    child: const Text('إرسال')),
              ],
            ));
    title.dispose();
    body.dispose();
  }
  Future<void> _addUser(BuildContext context) async {
    final name = TextEditingController();
    final email = TextEditingController();
    String role = 'Accountant';
    await showDialog<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
            builder: (context, setState) => AlertDialog(
                    title: const Text('إضافة مستخدم'),
                    content: Column(mainAxisSize: MainAxisSize.min, children: [
                      TextField(
                          controller: name,
                          decoration:
                              const InputDecoration(labelText: 'الاسم')),
                      TextField(
                          controller: email,
                          decoration: const InputDecoration(
                              labelText: 'البريد الإلكتروني')),
                      DropdownButtonFormField<String>(
                          initialValue: role,
                          items: const [
                            DropdownMenuItem(
                                value: 'Administrator',
                                child: Text('Administrator')),
                            DropdownMenuItem(
                                value: 'Accountant', child: Text('Accountant')),
                            DropdownMenuItem(
                                value: 'Employee', child: Text('Employee')),
                            DropdownMenuItem(
                                value: 'Viewer', child: Text('Viewer'))
                          ],
                          onChanged: (v) => setState(() => role = v!),
                          decoration: const InputDecoration(labelText: 'الدور'))
                    ]),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(dialogContext),
                          child: const Text('إلغاء')),
                      FilledButton(
                          onPressed: () async {
                            if (name.text.trim().isEmpty ||
                                email.text.trim().isEmpty) return;
                            await AdvancedStore.instance.addUser(
                                name: name.text.trim(),
                                email: email.text.trim(),
                                role: role);
                            if (dialogContext.mounted)
                              Navigator.pop(dialogContext);
                          },
                          child: const Text('حفظ'))
                    ])));
    name.dispose();
    email.dispose();
  }
}

class SettlementsPage extends StatelessWidget {
  const SettlementsPage({super.key});
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
      animation: AdvancedStore.instance,
      builder: (context, _) {
        final store = AdvancedStore.instance;
        final app = AppStore.instance;
        String label(String type, String id) => type == 'cash'
            ? 'صندوق: ${app.cashBoxes.where((box) => box.id == id).firstOrNull?.name ?? id}'
            : app.findParty(id)?.name ?? id;
        return Scaffold(
            appBar: AppBar(title: const Text('التسويات')),
            floatingActionButton: FloatingActionButton.extended(
                onPressed: () => _add(context),
                icon: const Icon(Icons.tune),
                label: const Text('تسوية جديدة')),
            body: ListView(padding: const EdgeInsets.all(20), children: [
              if (store.settlements.isEmpty)
                const _AdvancedEmpty(text: 'لا توجد تسويات بعد.'),
              ...store.settlements.reversed.map((s) => Card(
                  child: ListTile(
                      leading: const CircleAvatar(child: Icon(Icons.tune)),
                      title: Text('${s.kind} — ${s.amount} ${app.currency}'),
                      subtitle: Text(
                          '${s.reason}\nمن: ${s.isDoubleEntry ? label(s.sourceType, s.sourceId) : 'تسوية قديمة'}\nإلى: ${s.isDoubleEntry ? label(s.destinationType, s.destinationId) : s.reference}'),
                      isThreeLine: true,
                      trailing: IconButton(
                          icon: const Icon(Icons.delete_outline,
                              color: Colors.red),
                          onPressed: () async {
                            final ok =
                                await _confirmAction(context, 'حذف التسوية؟');
                            if (ok) {
                              try {
                                await AdvancedStore.instance
                                    .deleteSettlement(s.id);
                              } catch (e) {
                                if (context.mounted)
                                  ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text(e.toString())));
                              }
                            }
                          }))))
            ]));
      });
  Future<void> _add(BuildContext context) async {
    final amount = TextEditingController();
    final reason = TextEditingController();
    final reference = TextEditingController();
    String kind = 'تصحيح';
    final app = AppStore.instance;
    final options = <String, String>{
      for (final box in app.cashBoxes.where((box) => box.active))
        'cash:${box.id}': 'صندوق: ${box.name}',
      for (final party in app.parties.where((party) => party.active))
        'account:${party.id}': 'حساب: ${party.name}'
    };
    String? source;
    String? destination;
    await showDialog<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
            builder: (context, setState) => AlertDialog(
                    title: const Text('تسوية جديدة'),
                    content: SingleChildScrollView(
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                      DropdownButtonFormField<String>(
                          initialValue: kind,
                          items: const [
                            DropdownMenuItem(value: 'خصم', child: Text('خصم')),
                            DropdownMenuItem(
                                value: 'إرجاع', child: Text('إرجاع')),
                            DropdownMenuItem(
                                value: 'تصحيح', child: Text('تصحيح')),
                            DropdownMenuItem(
                                value: 'تسوية مالية',
                                child: Text('تسوية مالية'))
                          ],
                          onChanged: (v) => setState(() => kind = v!),
                          decoration:
                              const InputDecoration(labelText: 'النوع')),
                      TextField(
                          controller: amount,
                          keyboardType: TextInputType.number,
                          decoration:
                              const InputDecoration(labelText: 'القيمة')),
                      DropdownButtonFormField<String>(
                          initialValue: source,
                          items: options.entries
                              .map((e) => DropdownMenuItem(
                                  value: e.key, child: Text(e.value)))
                              .toList(),
                          onChanged: (v) => setState(() => source = v),
                          decoration:
                              const InputDecoration(labelText: 'من المصدر')),
                      DropdownButtonFormField<String>(
                          initialValue: destination,
                          items: options.entries
                              .map((e) => DropdownMenuItem(
                                  value: e.key, child: Text(e.value)))
                              .toList(),
                          onChanged: (v) => setState(() => destination = v),
                          decoration:
                              const InputDecoration(labelText: 'إلى الوجهة')),
                      TextField(
                          controller: reason,
                          decoration:
                              const InputDecoration(labelText: 'السبب')),
                      TextField(
                          controller: reference,
                          decoration: const InputDecoration(
                              labelText: 'المرجع الاختياري'))
                    ])),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(dialogContext),
                          child: const Text('إلغاء')),
                      FilledButton(
                          onPressed: () async {
                            try {
                              if (source == null || destination == null)
                                throw const FormatException(
                                    'يجب اختيار المصدر والوجهة');
                              final sourceParts = source!.split(':');
                              final destinationParts = destination!.split(':');
                              await AdvancedStore.instance.addSettlement(
                                  kind: kind,
                                  amount: double.parse(amount.text),
                                  reason: reason.text,
                                  reference: reference.text,
                                  sourceType: sourceParts.first,
                                  sourceId: sourceParts.sublist(1).join(':'),
                                  destinationType: destinationParts.first,
                                  destinationId:
                                      destinationParts.sublist(1).join(':'));
                              if (dialogContext.mounted)
                                Navigator.pop(dialogContext);
                            } catch (e) {
                              if (context.mounted)
                                ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text(e.toString())));
                            }
                          },
                          child: const Text('حفظ'))
                    ])));
    amount.dispose();
    reason.dispose();
    reference.dispose();
  }
}

class _ExpenseFilterCard extends StatelessWidget {
  const _ExpenseFilterCard(
      {required this.period,
      required this.category,
      required this.categories,
      required this.query,
      required this.onPeriodChanged,
      required this.onCategoryChanged,
      required this.onQueryChanged});
  final int period;
  final String? category;
  final List<String> categories;
  final TextEditingController query;
  final ValueChanged<int> onPeriodChanged;
  final ValueChanged<String?> onCategoryChanged;
  final VoidCallback onQueryChanged;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(children: [
            Row(children: [
              const Icon(Icons.filter_alt_outlined),
              const SizedBox(width: 8),
              const Expanded(
                  child: Text('فلاتر تقرير المصروفات',
                      style: TextStyle(fontWeight: FontWeight.w900))),
              DropdownButton<int>(
                value: period,
                underline: const SizedBox.shrink(),
                items: const [
                  DropdownMenuItem(value: 0, child: Text('اليوم')),
                  DropdownMenuItem(value: 1, child: Text('الأسبوع')),
                  DropdownMenuItem(value: 2, child: Text('الشهر')),
                  DropdownMenuItem(value: 3, child: Text('السنة')),
                  DropdownMenuItem(value: 4, child: Text('كل الفترة')),
                ],
                onChanged: (value) {
                  if (value != null) onPeriodChanged(value);
                },
              ),
            ]),
            TextField(
              controller: query,
              onChanged: (_) => onQueryChanged(),
              decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  labelText: 'بحث في الفئة أو البيان'),
            ),
            DropdownButtonFormField<String?>(
              initialValue: category,
              decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.category_outlined),
                  labelText: 'الفئة'),
              items: [
                const DropdownMenuItem<String?>(
                    value: null, child: Text('كل الفئات')),
                ...categories.map((value) => DropdownMenuItem<String?>(
                    value: value, child: Text(value))),
              ],
              onChanged: onCategoryChanged,
            ),
          ]),
        ),
      );
}

/// فورم إضافة مصروف سريع يستخدم نفس AdvancedStore.addExpense المستخدم في الصفحة الأصلية.
Future<void> showQuickExpenseForm(BuildContext context) {
  return showQuickFormSheet(
    context: context,
    title: 'إضافة مصروف',
    icon: Icons.money_off_rounded,
    child: const _QuickExpenseForm(),
  );
}

class _QuickExpenseForm extends StatefulWidget {
  const _QuickExpenseForm();

  @override
  State<_QuickExpenseForm> createState() => _QuickExpenseFormState();
}

class _QuickExpenseFormState extends State<_QuickExpenseForm> {
  final _category = TextEditingController();
  final _amount = TextEditingController();
  final _description = TextEditingController();
  String? _source;
  bool _saving = false;

  Map<String, String> get _sources {
    final app = AppStore.instance;
    return {
      for (final box in app.cashBoxes.where((box) => box.active))
        'cash:${box.id}': 'صندوق: ${box.name}',
      for (final party in app.parties.where((party) => party.active))
        'account:${party.id}': 'حساب: ${party.name}',
    };
  }

  @override
  void initState() {
    super.initState();
    _source = _sources.keys.firstOrNull;
  }

  @override
  void dispose() {
    _category.dispose();
    _amount.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final value = double.tryParse(_amount.text.trim());
    if (value == null || value <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أدخل مبلغاً صحيحاً أكبر من صفر')),
      );
      return;
    }
    final selectedSource = _source;
    if (selectedSource == null || !_sources.containsKey(selectedSource)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('اختر مصدر دفع للمصروف')),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final parts = selectedSource.split(':');
      await AdvancedStore.instance.addExpense(
        category: _category.text,
        amount: value,
        description: _description.text,
        sourceType: parts.first,
        sourceId: parts.sublist(1).join(':'),
      );
      if (!mounted) return;
      _category.clear();
      _amount.clear();
      _description.clear();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم تسجيل المصروف وترحيله بنجاح')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.toString())),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sources = _sources;
    if (_source != null && !sources.containsKey(_source)) {
      _source = sources.keys.firstOrNull;
    }
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 28),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _category,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'حساب المصروف',
                    hintText: 'مثال: البيت أو المفرش',
                    prefixIcon: Icon(Icons.category_outlined),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _amount,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: 'المبلغ (${AppStore.instance.currency})',
                    prefixIcon: const Icon(Icons.payments_outlined),
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: _source,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'مصدر الدفع',
                    prefixIcon: Icon(Icons.account_balance_wallet_outlined),
                  ),
                  items: sources.entries
                      .map((entry) => DropdownMenuItem(
                            value: entry.key,
                            child: Text(entry.value),
                          ))
                      .toList(),
                  onChanged: _saving
                      ? null
                      : (value) => setState(() => _source = value),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _description,
                  minLines: 2,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'الوصف أو البيان',
                    prefixIcon: Icon(Icons.notes_outlined),
                    alignLabelWithHint: true,
                  ),
                ),
                const SizedBox(height: 18),
                FilledButton.icon(
                  onPressed: _saving ? null : _save,
                  icon: _saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.save_outlined),
                  label: Text(_saving ? 'جارٍ الحفظ...' : 'حفظ المصروف'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class ExpensesPage extends StatefulWidget {
  const ExpensesPage({super.key});
  @override
  State<ExpensesPage> createState() => _ExpensesPageState();
}

class _ExpensesPageState extends State<ExpensesPage> {
  int period = 2;
  String? category;
  DateTime? from;
  DateTime? to;
  final query = TextEditingController();

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: AdvancedStore.instance,
      builder: (context, _) {
        final store = AdvancedStore.instance;
        final app = AppStore.instance;
        final range = _range();
        final filtered = store.expenses
            .where((e) =>
                _inRange(e.createdAt, range.$1, range.$2) &&
                (category == null || e.category == category) &&
                (query.text.trim().isEmpty ||
                    '${e.category} ${e.description}'
                        .toLowerCase()
                        .contains(query.text.trim().toLowerCase())))
            .toList();
        final total = filtered.fold<double>(0, (sum, e) => sum + e.amount);
        final balance = LedgerStore.instance.balanceFor('expenses');
        return Scaffold(
          appBar: AppBar(title: const Text('حسابات المصروفات'), actions: [
            IconButton(
                tooltip: 'معاينة PDF',
                onPressed: filtered.isEmpty
                    ? null
                    : () => _previewPdf(context, filtered),
                icon: const Icon(Icons.picture_as_pdf_outlined)),
            IconButton(
                tooltip: 'مشاركة PDF',
                onPressed: filtered.isEmpty ? null : () => _sharePdf(filtered),
                icon: const Icon(Icons.share_outlined)),
            IconButton(
                tooltip: 'حساب إضافة مصروف',
                onPressed: () => _addExpenseAccount(context),
                icon: const Icon(Icons.account_tree_outlined))
          ]),
          floatingActionButton: FloatingActionButton.extended(
              onPressed: () => _add(context),
              icon: const Icon(Icons.add),
              label: const Text('إضافة مصروف')),
          body: ListView(padding: const EdgeInsets.all(20), children: [
            _ExpenseFilterCard(
                period: period,
                category: category,
                categories:
                    store.expenses.map((e) => e.category).toSet().toList(),
                query: query,
                onPeriodChanged: (value) => setState(() => period = value),
                onCategoryChanged: (value) => setState(() => category = value),
                onQueryChanged: () => setState(() {})),
            Card(
                child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                              'إجمالي المصروفات للفترة: ${formatWholeDown(total)} ${app.currency}'),
                          Text(
                              'رصيد حساب الصرف العام: ${formatWholeDown(balance)} ${app.currency}',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w800)),
                          const SizedBox(height: 8),
                          ...store.expenseAccounts
                              .where((account) => account.active)
                              .map((account) {
                            final accountBalance =
                                LedgerStore.instance.balanceFor(account.id);
                            final positive = accountBalance >= 0;
                            return ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: const Icon(
                                    Icons.account_balance_wallet_outlined),
                                title: Text(account.name),
                                subtitle: Text(
                                    'حساب صرف مستقل · ${positive ? 'له' : 'عليه'}'),
                                trailing: Text(
                                    '${formatWholeDown(accountBalance.abs())} ${app.currency}',
                                    style: TextStyle(
                                        color: positive
                                            ? Colors.green
                                            : Colors.red,
                                        fontWeight: FontWeight.w800)));
                          }),
                          const SizedBox(height: 12),
                          Row(children: [
                            Expanded(
                                child: FilledButton.icon(
                                    onPressed: () =>
                                        _cashAction(context, isReceipt: true),
                                    icon: const Icon(Icons.call_received),
                                    label: const Text('استلام'))),
                            const SizedBox(width: 8),
                            Expanded(
                                child: OutlinedButton.icon(
                                    onPressed: () =>
                                        _cashAction(context, isReceipt: false),
                                    icon: const Icon(Icons.call_made),
                                    label: const Text('دفع')))
                          ]),
                        ]))),
            const SizedBox(height: 12),
            if (filtered.isEmpty)
              const _AdvancedEmpty(text: 'لا توجد مصروفات ضمن الفلتر الحالي.'),
            ...filtered.reversed.map((e) {
              final sourceName = e.sourceType == 'cash'
                  ? app.cashBoxes
                      .where((box) => box.id == e.sourceId)
                      .map((box) => 'الصندوق: ${box.name}')
                      .firstOrNull
                  : app.findParty(e.sourceId)?.name ??
                      (e.hasPaymentSource ? e.sourceId : 'مصروف قديم بلا مصدر');
              return Card(
                  child: ListTile(
                      leading: const CircleAvatar(child: Icon(Icons.money_off)),
                      title:
                          Text('${e.category} — ${e.amount} ${app.currency}'),
                      subtitle:
                          Text('${e.description}\nمصدر الدفع: $sourceName'),
                      isThreeLine: true,
                      trailing: IconButton(
                          icon: const Icon(Icons.delete_outline,
                              color: Colors.red),
                          onPressed: () async {
                            final ok =
                                await _confirmAction(context, 'حذف المصروف؟');
                            if (ok)
                              await AdvancedStore.instance.deleteExpense(e.id);
                          })));
            }),
          ]),
        );
      },
    );
  }

  (DateTime?, DateTime?) _range() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    switch (period) {
      case 0:
        return (today, today.add(const Duration(days: 1)));
      case 1:
        final start = today.subtract(Duration(days: today.weekday - 1));
        return (start, start.add(const Duration(days: 7)));
      case 2:
        return (
          DateTime(now.year, now.month),
          DateTime(now.year, now.month + 1)
        );
      case 3:
        return (DateTime(now.year, 1, 1), DateTime(now.year + 1, 1, 1));
      default:
        return (null, null);
    }
  }

  bool _inRange(DateTime value, DateTime? start, DateTime? end) =>
      (start == null || !value.isBefore(start)) &&
      (end == null || value.isBefore(end));

  ReportTable _expenseReport(List<ExpenseRecord> rows) {
    final total = rows.fold<double>(0, (sum, row) => sum + row.amount);
    return ReportTable(
        title: 'تقرير المصروفات',
        headers: const ['المرجع', 'التاريخ', 'الفئة', 'البيان', 'المبلغ'],
        rows: rows
            .map((row) => [
                  row.id,
                  '${row.createdAt.year}-${row.createdAt.month.toString().padLeft(2, '0')}-${row.createdAt.day.toString().padLeft(2, '0')}',
                  row.category,
                  row.description,
                  formatWholeDown(row.amount)
                ])
            .toList(),
        totals: [
          ['الإجمالي', '', '', '', formatWholeDown(total)]
        ]);
  }

  Future<void> _previewPdf(
      BuildContext context, List<ExpenseRecord> rows) async {
    final report = _expenseReport(rows);
    if (!context.mounted) return;
    await UnifiedPdfService.preview(
      context,
      PdfRequest(
        kind: PdfReportKind.singleTable,
        title: 'تقرير المصروفات',
        store: AppStore.instance,
        report: report,
        fileName: 'expense_report.pdf',
      ),
    );
  }

  Future<void> _sharePdf(List<ExpenseRecord> rows) async {
    final report = _expenseReport(rows);
    await UnifiedPdfService.share(PdfRequest(
      kind: PdfReportKind.singleTable,
      title: 'تقرير المصروفات',
      store: AppStore.instance,
      report: report,
      fileName: 'expense_report.pdf',
    ));
  }

  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  Future<void> _cashAction(BuildContext context,
      {required bool isReceipt}) async {
    final app = AppStore.instance;
    final amount = TextEditingController();
    final description = TextEditingController();
    final boxes = app.cashBoxes.where((box) => box.active).toList();
    final expenseAccounts = AdvancedStore.instance.expenseAccounts
        .where((account) => account.active)
        .toList();
    if (boxes.isEmpty) return;
    var boxId = boxes.first.id;
    var accountId =
        expenseAccounts.isEmpty ? 'expenses' : expenseAccounts.first.id;
    await showDialog<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
            builder: (context, setState) => AlertDialog(
                    title: Text(isReceipt
                        ? 'استلام لحساب المصروفات'
                        : 'دفع من حساب المصروفات'),
                    content: Column(mainAxisSize: MainAxisSize.min, children: [
                      TextField(
                          controller: amount,
                          keyboardType: TextInputType.number,
                          decoration:
                              const InputDecoration(labelText: 'المبلغ')),
                      DropdownButtonFormField<String>(
                          initialValue: accountId,
                          decoration:
                              const InputDecoration(labelText: 'حساب الصرف'),
                          items: [
                            const DropdownMenuItem(
                                value: 'expenses',
                                child: Text('المصروفات العامة')),
                            ...expenseAccounts.map((account) =>
                                DropdownMenuItem(
                                    value: account.id,
                                    child: Text(account.name)))
                          ],
                          onChanged: (value) =>
                              setState(() => accountId = value ?? accountId)),
                      DropdownButtonFormField<String>(
                          initialValue: boxId,
                          decoration:
                              const InputDecoration(labelText: 'الصندوق'),
                          items: boxes
                              .map((box) => DropdownMenuItem(
                                  value: box.id, child: Text(box.name)))
                              .toList(),
                          onChanged: (value) =>
                              setState(() => boxId = value ?? boxId)),
                      TextField(
                          controller: description,
                          decoration:
                              const InputDecoration(labelText: 'البيان'))
                    ]),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(dialogContext),
                          child: const Text('إلغاء')),
                      FilledButton(
                          onPressed: () async {
                            try {
                              final value = double.parse(amount.text);
                              if (isReceipt) {
                                await app.receiveForExpense(
                                    cashBoxId: boxId,
                                    accountId: accountId,
                                    amount: value,
                                    description: description.text);
                              } else {
                                await app.deliverToExpense(
                                    cashBoxId: boxId,
                                    accountId: accountId,
                                    amount: value,
                                    description: description.text);
                              }
                              if (dialogContext.mounted)
                                Navigator.pop(dialogContext);
                            } catch (error) {
                              if (context.mounted)
                                ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text(error.toString())));
                            }
                          },
                          child: const Text('حفظ'))
                    ])));
    amount.dispose();
    description.dispose();
  }

  Future<void> _addExpenseAccount(BuildContext context) async {
    final name = TextEditingController();
    await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
                title: const Text('إضافة حساب صرف'),
                content: TextField(
                    controller: name,
                    autofocus: true,
                    decoration: const InputDecoration(
                        labelText: 'اسم الحساب',
                        hintText: 'مثال: المفرش أو البيت')),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dialogContext),
                      child: const Text('إلغاء')),
                  FilledButton(
                      onPressed: () async {
                        try {
                          await AdvancedStore.instance
                              .addExpenseAccount(name: name.text);
                          if (dialogContext.mounted)
                            Navigator.pop(dialogContext);
                        } catch (e) {
                          if (context.mounted)
                            ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(e.toString())));
                        }
                      },
                      child: const Text('حفظ'))
                ]));
    name.dispose();
  }

  Future<void> _add(BuildContext context) async {
    final amount = TextEditingController();
    final description = TextEditingController();
    final category = TextEditingController();
    final app = AppStore.instance;
    final boxes = app.cashBoxes.where((box) => box.active).toList();
    final accounts = app.parties.where((party) => party.active).toList();
    final sources = <String, String>{
      ...{for (final box in boxes) 'cash:${box.id}': 'صندوق: ${box.name}'},
      ...{
        for (final account in accounts)
          'account:${account.id}': 'حساب: ${account.name}'
      },
    };
    String? source = sources.isEmpty ? null : sources.keys.first;
    await showDialog<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
            builder: (context, setState) => AlertDialog(
                    title: const Text('إضافة مصروف'),
                    content: Column(mainAxisSize: MainAxisSize.min, children: [
                      TextField(
                          controller: category,
                          decoration: const InputDecoration(
                              labelText: 'حساب المصروف',
                              hintText: 'مثال: البيت أو المفرش')),
                      TextField(
                          controller: amount,
                          keyboardType: TextInputType.number,
                          decoration:
                              const InputDecoration(labelText: 'المبلغ')),
                      DropdownButtonFormField<String>(
                          initialValue: source,
                          decoration:
                              const InputDecoration(labelText: 'مصدر الدفع'),
                          items: sources.entries
                              .map((entry) => DropdownMenuItem(
                                  value: entry.key, child: Text(entry.value)))
                              .toList(),
                          onChanged: (value) => setState(() => source = value)),
                      TextField(
                          controller: description,
                          decoration: const InputDecoration(labelText: 'الوصف'))
                    ]),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(dialogContext),
                          child: const Text('إلغاء')),
                      FilledButton(
                          onPressed: () async {
                            try {
                              if (source == null)
                                throw const FormatException(
                                    'يجب اختيار مصدر دفع للمصروف');
                              final parts = source!.split(':');
                              await AdvancedStore.instance.addExpense(
                                  category: category.text,
                                  amount: double.parse(amount.text),
                                  description: description.text,
                                  sourceType: parts.first,
                                  sourceId: parts.sublist(1).join(':'));
                              if (dialogContext.mounted)
                                Navigator.pop(dialogContext);
                            } catch (e) {
                              if (context.mounted)
                                ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text(e.toString())));
                            }
                          },
                          child: const Text('حفظ'))
                    ])));
    amount.dispose();
    description.dispose();
    category.dispose();
  }
}

class AuditLogsPage extends StatelessWidget {
  const AuditLogsPage({super.key});
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
      animation: AdvancedStore.instance,
      builder: (context, _) {
        final logs = AdvancedStore.instance.audit;
        return Scaffold(
            appBar: AppBar(title: const Text('سجل العمليات Audit Log')),
            body: ListView(padding: const EdgeInsets.all(20), children: [
              if (logs.isEmpty)
                const _AdvancedEmpty(text: 'لا توجد عمليات مسجلة بعد.'),
              ...logs.reversed.map((e) => Card(
                  child: ListTile(
                      leading: const Icon(Icons.history),
                      title: Text('${e.action} — ${e.entity}'),
                      subtitle: Text('${e.details}\n${e.createdAt}'),
                      isThreeLine: true)))
            ]));
      });
}

class BackupSyncPage extends StatelessWidget {
  const BackupSyncPage({super.key});
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
      animation: AdvancedStore.instance,
      builder: (context, _) {
        final store = AdvancedStore.instance;
        return Scaffold(
            appBar: AppBar(title: const Text('البيانات والنسخ الاحتياطي')),
            body: ListView(padding: const EdgeInsets.all(16), children: [
              _BackupActionCard(
                  icon: Icons.backup,
                  title: 'نسخة احتياطية محلية موحدة',
                  subtitle:
                      'نسخة JSON كاملة من SQLite قابلة للاستعادة من أي شاشة',
                  actionLabel: 'إنشاء ومشاركة',
                  onPressed: store.backupBusy
                      ? null
                      : () async {
                          try {
                            final path =
                                await LocalBackupService.exportBackup();
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                                  content: Text(
                                      'تم إنشاء النسخة الموحدة: ${path ?? 'أُلغي الحفظ'}')));
                            }
                          } catch (error) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                      content:
                                          Text('تعذر إنشاء النسخة: $error')));
                            }
                          }
                        }),
              _BackupActionCard(
                  icon: Icons.sync,
                  title: 'المزامنة مع Backend',
                  subtitle: store.lastSync == null
                      ? 'لم تتم المزامنة بعد'
                      : 'آخر مزامنة: ${store.lastSync}',
                  actionLabel: 'مزامنة الآن',
                  onPressed: () => store.syncNow()),
              _BackupActionCard(
                  icon: Icons.cloud_upload,
                  title: 'نسخ احتياطي سحابي',
                  subtitle: 'يتطلب API_BASE_URL وFirebase ID Token',
                  actionLabel: 'رفع',
                  onPressed: () async {
                    try {
                      await store.uploadCloudBackup();
                      if (context.mounted)
                        ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                                content: Text('تم رفع النسخة السحابية')));
                    } catch (e) {
                      if (context.mounted)
                        ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(e.toString())));
                    }
                  }),
              _BackupActionCard(
                  icon: Icons.file_download,
                  title: 'تصدير CSV',
                  subtitle: 'تصدير المصروفات ومشاركتها',
                  actionLabel: 'تصدير',
                  onPressed: () => store.exportCsv()),
              _BackupActionCard(
                  icon: Icons.account_balance,
                  title: 'تصدير الحسابات الجارية',
                  subtitle: 'تصدير Ledger بصيغة CSV',
                  actionLabel: 'تصدير',
                  onPressed: () => store.exportLedgerCsv()),
              const SizedBox(height: 12),
              Card(
                  child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(children: [
                        const Icon(Icons.pending_actions),
                        const SizedBox(width: 10),
                        Expanded(
                            child: Text('عمليات في طابور المزامنة',
                                overflow: TextOverflow.ellipsis)),
                        Text('${store.syncQueue.length}',
                            style: const TextStyle(fontWeight: FontWeight.w900))
                      ])))
            ]));
      });
}

class _BackupActionCard extends StatelessWidget {
  const _BackupActionCard(
      {required this.icon,
      required this.title,
      required this.subtitle,
      required this.actionLabel,
      required this.onPressed});
  final IconData icon;
  final String title;
  final String subtitle;
  final String actionLabel;
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) => Card(
      child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            CircleAvatar(child: Icon(icon)),
            const SizedBox(width: 12),
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 4),
                  Text(subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall)
                ])),
            const SizedBox(width: 10),
            FilledButton(onPressed: onPressed, child: Text(actionLabel))
          ])));
}

class PerformanceTestPage extends StatefulWidget {
  const PerformanceTestPage({super.key});
  @override
  State<PerformanceTestPage> createState() => _PerformanceTestPageState();
}

class _PerformanceTestPageState extends State<PerformanceTestPage> {
  final countController = TextEditingController(text: '10000');
  final searchController = TextEditingController(text: 'عميل 999');
  List<_PerformanceCustomer> customers = [];
  List<_PerformanceMovement> movements = [];
  Map<String, String> metrics = {};
  bool busy = false;

  @override
  void dispose() {
    countController.dispose();
    searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('اختبار أداء البحث والفلاتر')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Card(
            child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text('بيانات الاختبار الوهمية',
                          style: TextStyle(
                              fontWeight: FontWeight.w900, fontSize: 18)),
                      const SizedBox(height: 8),
                      const Text(
                          'تُنشأ البيانات في الذاكرة فقط ولا تؤثر على حسابات التطبيق الفعلية.'),
                      const SizedBox(height: 12),
                      Row(children: [
                        Expanded(
                            child: TextField(
                                controller: countController,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                    labelText: 'عدد العملاء'))),
                        const SizedBox(width: 8),
                        Expanded(
                            child: TextField(
                                controller: searchController,
                                decoration: const InputDecoration(
                                    labelText: 'نص البحث')))
                      ]),
                      const SizedBox(height: 12),
                      Row(children: [
                        Expanded(
                            child: FilledButton.icon(
                                onPressed: busy ? null : _generate,
                                icon: const Icon(Icons.cloud_download_outlined),
                                label: const Text('توليد البيانات'))),
                        const SizedBox(width: 8),
                        Expanded(
                            child: OutlinedButton.icon(
                                onPressed: busy || customers.isEmpty
                                    ? null
                                    : _runBenchmark,
                                icon: const Icon(Icons.speed),
                                label: const Text('تشغيل الاختبار')))
                      ]),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                          onPressed: busy ? null : _clear,
                          icon: const Icon(Icons.delete_sweep_outlined),
                          label: const Text('مسح بيانات الاختبار'))
                    ]))),
        const SizedBox(height: 12),
        _PerformanceSummary(
            customers: customers.length,
            movements: movements.length,
            metrics: metrics),
        const SizedBox(height: 12),
        if (customers.isNotEmpty)
          _PerformancePreview(customers: customers, movements: movements)
      ]));

  Future<void> _generate() async {
    final requested = int.tryParse(countController.text.trim()) ?? 0;
    final count = requested.clamp(100, 100000);
    setState(() {
      busy = true;
      metrics = {};
    });
    await Future<void>.delayed(Duration.zero);
    final generatedCustomers = List.generate(
        count,
        (index) => _PerformanceCustomer(
            id: 'CUS-${(index + 1).toString().padLeft(6, '0')}',
            name: 'عميل ${index + 1}',
            phone: '700${(index % 10000000).toString().padLeft(7, '0')}'));
    final generatedMovements = List.generate(
        count * 5,
        (index) => _PerformanceMovement(
            id: 'MOV-${(index + 1).toString().padLeft(7, '0')}',
            customerId: generatedCustomers[index % count].id,
            type: const ['بيع', 'قبض', 'دفع', 'تسوية'][index % 4],
            amount: ((index * 37) % 100000) + 100.0,
            date: DateTime(2026, 1 + (index % 8), 1 + (index % 27))));
    if (mounted)
      setState(() {
        customers = generatedCustomers;
        movements = generatedMovements;
        busy = false;
      });
  }

  void _runBenchmark() {
    final term = searchController.text.trim().toLowerCase();
    final stopwatch = Stopwatch()..start();
    final searchResult = customers
        .where((customer) =>
            customer.name.toLowerCase().contains(term) ||
            customer.id.toLowerCase().contains(term))
        .toList();
    stopwatch.stop();
    final searchMs = stopwatch.elapsedMicroseconds / 1000;
    stopwatch
      ..reset()
      ..start();
    final filtered = movements
        .where((movement) =>
            (term.isEmpty ||
                movement.customerId.toLowerCase().contains(term)) &&
            movement.amount >= 1000 &&
            movement.type != 'تسوية')
        .toList();
    stopwatch.stop();
    final filterMs = stopwatch.elapsedMicroseconds / 1000;
    stopwatch
      ..reset()
      ..start();
    final sorted = List<_PerformanceMovement>.from(filtered)
      ..sort((a, b) => b.date.compareTo(a.date));
    stopwatch.stop();
    final sortMs = stopwatch.elapsedMicroseconds / 1000;
    setState(() {
      metrics = {
        'بحث العملاء':
            '${formatWholeDown(searchMs)} ms · ${searchResult.length} نتيجة',
        'فلترة الحركات':
            '${formatWholeDown(filterMs)} ms · ${filtered.length} نتيجة',
        'فرز الحركات': '${formatWholeDown(sortMs)} ms · ${sorted.length} نتيجة',
        'إجمالي العمليات':
            '${(searchResult.length + filtered.length)} نتيجة بعد الاختبار'
      };
    });
  }

  void _clear() => setState(() {
        customers = [];
        movements = [];
        metrics = {};
      });
}

class _PerformanceCustomer {
  const _PerformanceCustomer(
      {required this.id, required this.name, required this.phone});
  final String id, name, phone;
}

class _PerformanceMovement {
  const _PerformanceMovement(
      {required this.id,
      required this.customerId,
      required this.type,
      required this.amount,
      required this.date});
  final String id, customerId, type;
  final double amount;
  final DateTime date;
}

class _PerformanceSummary extends StatelessWidget {
  const _PerformanceSummary(
      {required this.customers,
      required this.movements,
      required this.metrics});
  final int customers, movements;
  final Map<String, String> metrics;
  @override
  Widget build(BuildContext context) => Card(
      child: Padding(
          padding: const EdgeInsets.all(14),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('حالة الاختبار: $customers عميل · $movements حركة',
                style: const TextStyle(fontWeight: FontWeight.w900)),
            const SizedBox(height: 8),
            if (metrics.isEmpty) const Text('لم يتم تشغيل القياس بعد.'),
            ...metrics.entries.map((entry) => ListTile(
                dense: true,
                leading: const Icon(Icons.timer_outlined),
                title: Text(entry.key),
                trailing: Text(entry.value,
                    style: const TextStyle(fontWeight: FontWeight.w800))))
          ])));
}

class _PerformancePreview extends StatelessWidget {
  const _PerformancePreview({required this.customers, required this.movements});
  final List<_PerformanceCustomer> customers;
  final List<_PerformanceMovement> movements;
  @override
  Widget build(BuildContext context) => Card(
      child: Padding(
          padding: const EdgeInsets.all(12),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('عينة من البيانات',
                style: TextStyle(fontWeight: FontWeight.w900)),
            ...customers.take(5).map((customer) => ListTile(
                dense: true,
                leading: const Icon(Icons.person_outline),
                title: Text(customer.name),
                subtitle: Text('${customer.id} · ${customer.phone}'))),
            const Divider(),
            ...movements.take(5).map((movement) => ListTile(
                dense: true,
                leading: const Icon(Icons.swap_horiz),
                title: Text(
                    '${movement.type} · ${formatWholeDown(movement.amount)}'),
                subtitle: Text(
                    '${movement.id} · ${movement.customerId} · ${movement.date.toIso8601String().substring(0, 10)}')))
          ])));
}

class _AdvancedEmpty extends StatelessWidget {
  const _AdvancedEmpty({required this.text});
  final String text;
  @override
  Widget build(BuildContext context) => Card(
      child: Padding(
          padding: const EdgeInsets.all(30), child: Center(child: Text(text))));
}

class _PartyStatementLine {
  const _PartyStatementLine(
      {required this.date,
      required this.kind,
      required this.reference,
      required this.description,
      this.debit = 0,
      this.credit = 0});
  final DateTime date;
  final String kind;
  final String reference;
  final String description;
  final double debit;
  final double credit;
  double get effect => debit - credit;
}

class CurrentAccountPartyPage extends StatefulWidget {
  const CurrentAccountPartyPage(
      {super.key, required this.accountId, required this.name});
  final String accountId;
  final String name;
  @override
  State<CurrentAccountPartyPage> createState() =>
      _CurrentAccountPartyPageState();
}

class _CurrentAccountPartyPageState extends State<CurrentAccountPartyPage> {
  String? _selectedPartyId;

  @override
  void initState() {
    super.initState();
    unawaited(FirebaseUsageMeter.instance.recordScenario(
      'فتح حساب طرف',
      reason: 'فتح كشف حساب محلي',
    ));
  }
  DateTime? from;

  String get _activePartyId => _selectedPartyId ?? widget.accountId;
  String get _activePartyName =>
      AppStore.instance.findParty(_activePartyId)?.name ?? widget.name;
  DateTime? to;
  String movementFilter = 'الكل';

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: Listenable.merge([LedgerStore.instance, AppStore.instance]),
        builder: (context, _) {
          final app = AppStore.instance;
          final party = app.findParty(_activePartyId);
          final availableParties = app.parties
              .where((item) => item.active)
              .toList()
            ..sort((a, b) => a.name.compareTo(b.name));
          final lines = _lines(app);
          final ledgerBalance = LedgerStore.instance.balanceFor(_activePartyId);
          final debit = lines.fold(0.0, (sum, line) => sum + line.debit);
          final credit = lines.fold(0.0, (sum, line) => sum + line.credit);
          return Scaffold(
            appBar:
                AppBar(title: Text('كشف حساب ${_activePartyName}'), actions: [
              IconButton(
                  tooltip: 'كشف جماعي لكل الأطراف',
                  onPressed: () => _previewBatchPdf(app),
                  icon: const Icon(Icons.library_books_outlined)),
              IconButton(
                  onPressed: () => setState(() {
                        from = null;
                        to = null;
                        movementFilter = 'الكل';
                      }),
                  icon: const Icon(Icons.filter_alt_off))
            ]),
            body: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                _PartyHeader(
                    name: _activePartyName,
                    party: party,
                    balance: ledgerBalance),
                if (party != null) ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                      onPressed: () =>
                          _showAccountLinkDialog(context, app, party),
                      icon: const Icon(Icons.link),
                      label: Text(party.isLinkedAccount
                          ? 'تعديل ربط الحساب (${party.linkedAccountType})'
                          : 'ربط الحساب بصندوق أو ضريبة أو مصروف')),
                ],
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(
                      child: FilledButton.icon(
                          onPressed: () => _showPartyCashAction(context, app,
                              isReceipt: true),
                          icon: const Icon(Icons.call_received_rounded),
                          label: const Text('إضافة مبلغ'))),
                  const SizedBox(width: 10),
                  Expanded(
                      child: OutlinedButton.icon(
                          onPressed: () => _showPartyCashAction(context, app,
                              isReceipt: false),
                          icon: const Icon(Icons.call_made_rounded),
                          label: const Text('تسليم مبلغ')))
                ]),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(
                      child: _StatementMetric(
                          label: 'إجمالي عليه',
                          value: debit,
                          color: Colors.red)),
                  const SizedBox(width: 8),
                  Expanded(
                      child: _StatementMetric(
                          label: 'إجمالي له',
                          value: credit,
                          color: Colors.green)),
                  const SizedBox(width: 8),
                  Expanded(
                      child: _StatementMetric(
                          label: 'الرصيد الصافي',
                          value: ledgerBalance.abs(),
                          color:
                              ledgerBalance >= 0 ? Colors.green : Colors.red))
                ]),
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        DropdownButtonFormField<String>(
                          initialValue: _activePartyId,
                          decoration: const InputDecoration(
                            labelText: 'الحساب / العميل',
                            prefixIcon: Icon(Icons.person_search_outlined),
                            border: OutlineInputBorder(),
                          ),
                          items: availableParties
                              .map((item) => DropdownMenuItem<String>(
                                    value: item.id,
                                    child: Text(item.name),
                                  ))
                              .toList(),
                          onChanged: (value) {
                            if (value != null && value != _activePartyId) {
                              setState(() => _selectedPartyId = value);
                            }
                          },
                        ),
                        const SizedBox(height: 10),
                        ReportPeriodFilter(
                          from: from,
                          to: to,
                          compact: false,
                          onChanged: (start, end) => setState(() {
                            from = start;
                            to = end;
                          }),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                    child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 4),
                        child: DropdownButtonFormField<String>(
                            initialValue: movementFilter,
                            decoration: const InputDecoration(
                                labelText: 'نوع الحركة',
                                prefixIcon: Icon(Icons.filter_list),
                                border: InputBorder.none),
                            items: const [
                              DropdownMenuItem(
                                  value: 'الكل', child: Text('كل الحركات')),
                              DropdownMenuItem(
                                  value: 'مبيعات', child: Text('المبيعات')),
                              DropdownMenuItem(
                                  value: 'دفعات', child: Text('الدفعات')),
                              DropdownMenuItem(
                                  value: 'مسلمات', child: Text('المسلّمات'))
                            ],
                            onChanged: (value) => setState(
                                () => movementFilter = value ?? 'الكل')))),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(
                      child: OutlinedButton.icon(
                          onPressed: () => _previewPdf(app),
                          icon: const Icon(Icons.preview),
                          label: const Text('معاينة PDF'))),
                  const SizedBox(width: 8),
                  Expanded(
                      child: OutlinedButton.icon(
                          onPressed: () => _exportExcel(app),
                          icon: const Icon(Icons.table_chart),
                          label: const Text('Excel')))
                ]),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(
                      child: OutlinedButton.icon(
                          onPressed: () => _previewDailyCardsPdf(app),
                          icon: const Icon(Icons.calendar_view_day),
                          label: const Text('معاينة بطاقات الفواتير PDF'))),
                  const SizedBox(width: 8),
                  Expanded(
                      child: OutlinedButton.icon(
                          onPressed: () => _exportDailyCardsPdf(app),
                          icon: const Icon(Icons.share),
                          label: const Text('مشاركة بطاقات الفواتير')))
                ]),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                    onPressed: () => _exportPdf(app),
                    icon: const Icon(Icons.share),
                    label: const Text('مشاركة PDF')),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: party?.phone.trim().isEmpty == false
                      ? () => _sendWhatsApp(app, party!)
                      : null,
                  icon: const Icon(Icons.chat, color: Color(0xFF25D366)),
                  label: const Text('إرسال واتساب مباشر'),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                    onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (_) => AccountMonthlyChartPage(
                                accountId: _activePartyId,
                                name: _activePartyName))),
                    icon: const Icon(Icons.bar_chart),
                    label: const Text('عرض الرسم البياني الشهري')),
                const SizedBox(height: 8),
                Text('الفواتير اليومية',
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                LedgerDailyInvoiceList(
                  store: app,
                  partyId: _activePartyId,
                  from: from,
                  to: to,
                  companyTitle: app.companyName,
                  currency: app.currency,
                  previousBalanceForDay: (day) =>
                      _previousBalanceForDay(app, day),
                  dailyMovementForDay: (day) => _dailyMovementForDay(app, day),
                  closingBalanceForDay: (day) =>
                      _closingBalanceForDay(app, day),
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  onCardTap: (day) => _showDayDetails(context, app, day),
                ),
                const SizedBox(height: 16),
                Text('الحركات المعروضة: ${lines.length}',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                if (lines.isEmpty)
                  const _AdvancedEmpty(
                      text: 'لا توجد حركات مطابقة للفلاتر الحالية.'),
                ...lines.map((line) => _StatementLineTile(line: line)),
              ],
            ),
          );
        },
      );

  Future<void> _sendWhatsApp(AppStore app, Party party) async {
    final summary = CustomerMessagingService.buildSummary(
      store: app,
      party: party,
      from: from,
      to: to,
      channel: 'WhatsApp',
    );
    final opened = await CustomerMessagingService.sendWhatsApp(
      phone: party.phone,
      message: summary.message,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(opened
            ? 'تم فتح WhatsApp بالنص الجاهز. لم يتم تأكيد الإرسال أو الوصول.'
            : 'تعذر فتح WhatsApp لهذا الرقم.'),
        action: opened
            ? null
            : SnackBarAction(
                label: 'إعادة المحاولة',
                onPressed: () => _sendWhatsApp(app, party),
              ),
      ),
    );
  }

  Set<String> _accountIds(AppStore app) {
    final party = app.findParty(_activePartyId);
    return <String>{
      _activePartyId,
      if (party?.isLinkedAccount == true) party!.linkedAccountId
    };
  }

  double _previousBalanceForDay(AppStore app, DateTime day) {
    final start = DateTime(day.year, day.month, day.day);
    // استخدم الحساب الأساسي؛ LedgerStore يوسّع المطابقة تلقائياً
    // للطرف والحساب المرتبط به وبذلك لا تضيع الحركات المرحّلة على المعرّف الآخر.
    return LedgerStore.instance.balanceBefore(_activePartyId, start);
  }

  double _dailyMovementForDay(AppStore app, DateTime day) {
    final start = DateTime(day.year, day.month, day.day);
    final end = start.add(const Duration(days: 1));
    return LedgerStore.instance.entries
        .where((entry) =>
            _accountIds(app).contains(entry.accountId) &&
            !entry.createdAt.isBefore(start) &&
            entry.createdAt.isBefore(end))
        .fold(0.0, (sum, entry) => sum + entry.debit - entry.credit);
  }

  double _closingBalanceForDay(AppStore app, DateTime day) =>
      _previousBalanceForDay(app, day) + _dailyMovementForDay(app, day);

  void _showDayDetails(BuildContext context, AppStore app, DateTime day) {
    final start = DateTime(day.year, day.month, day.day);
    final end = start.add(const Duration(days: 1));
    final entries = LedgerStore.instance.entries
        .where((entry) =>
            _accountIds(app).contains(entry.accountId) &&
            !entry.createdAt.isBefore(start) &&
            entry.createdAt.isBefore(end))
        .toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: <Widget>[
            Text('حركات ${_date(day)}',
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            if (entries.isEmpty) const Text('لا توجد قيود في هذا اليوم.'),
            ...entries.map((entry) => ListTile(
                  title: Text(entry.description),
                  subtitle:
                      Text('${entry.reference} — ${_date(entry.createdAt)}'),
                  trailing: Text(
                      'مدين ${formatWholeDown(entry.debit)}\\nدائن ${formatWholeDown(entry.credit)}',
                      textAlign: TextAlign.end),
                )),
          ],
        ),
      ),
    );
  }

  List<_PartyStatementLine> _lines(AppStore app) {
    bool included(DateTime date) =>
        (from == null ||
            !date.isBefore(DateTime(from!.year, from!.month, from!.day))) &&
        (to == null ||
            date.isBefore(DateTime(to!.year, to!.month, to!.day + 1)));
    final result = <_PartyStatementLine>[];
    final names = {for (final p in app.parties) p.id: p.name};
    String boxForReference(String reference) {
      final cash = app.cashMovements
          .where((movement) => movement.reference == reference)
          .firstOrNull;
      return cash == null
          ? 'الصندوق غير محدد'
          : 'الصندوق: ${app.cashBoxes.where((box) => box.id == cash.cashBoxId).firstOrNull?.name ?? 'غير معروف'}';
    }

    for (final sale in app.sales.where((s) =>
        !s.voided &&
        included(s.createdAt) &&
        (s.sellerId == _activePartyId || s.customerId == _activePartyId))) {
      if (sale.sellerId == _activePartyId) {
        result.add(_PartyStatementLine(
            date: sale.createdAt,
            kind: 'بيع رعوي',
            reference: sale.id,
            description:
                'بيع إلى ${names[sale.customerId] ?? 'عميل'} · ${sale.quantity} وحدة × ${formatWholeDown(sale.unitPrice)}',
            credit: sale.net));
      }
      if (sale.customerId == _activePartyId) {
        result.add(_PartyStatementLine(
            date: sale.createdAt,
            kind: 'شراء عميل',
            reference: sale.id,
            description:
                'شراء من ${names[sale.sellerId] ?? 'رعوي'} · ${sale.quantity} وحدة × ${formatWholeDown(sale.unitPrice)}',
            debit: sale.buyerTotal));
      }
    }
    for (final payment in app.payments.where((p) => included(p.createdAt))) {
      final sale = app.sales
          .where(
              (s) => s.id == payment.saleId && s.customerId == _activePartyId)
          .firstOrNull;
      if (sale != null)
        result.add(_PartyStatementLine(
            date: payment.createdAt,
            kind: 'دفعة',
            reference: payment.saleId,
            description: 'دفعة ${payment.method}',
            credit: payment.amount));
    }
    for (final settlement in app.sellerSettlements
        .where((s) => s.sellerId == _activePartyId && included(s.createdAt))) {
      result.add(_PartyStatementLine(
          date: settlement.createdAt,
          kind: 'مسلمات',
          reference: settlement.reference,
          description:
              '${settlement.description} · ${boxForReference(settlement.reference)}',
          debit: settlement.amount));
    }
    for (final movement in app.movements.where((m) =>
        included(m.createdAt) &&
        (m.fromPartyId == _activePartyId || m.toPartyId == _activePartyId))) {
      final outgoing = movement.fromPartyId == _activePartyId;
      result.add(_PartyStatementLine(
          date: movement.createdAt,
          kind: movement.kind,
          reference: movement.id,
          description:
              '${outgoing ? 'إلى' : 'من'} ${names[outgoing ? movement.toPartyId : movement.fromPartyId] ?? 'طرف'} · ${movement.description}',
          debit: outgoing ? 0 : movement.amount,
          credit: outgoing ? movement.amount : 0));
    }
    for (final cash in app.cashMovements.where((m) =>
        m.partyId == _activePartyId &&
        included(m.createdAt) &&
        !result.any((line) => line.reference == m.reference))) {
      final boxName = app.cashBoxes
              .where((box) => box.id == cash.cashBoxId)
              .firstOrNull
              ?.name ??
          'غير معروف';
      result.add(_PartyStatementLine(
          date: cash.createdAt,
          kind: isCashDeliveryMovement(app, cash)
              ? 'مسلمات'
              : cash.type == 'قبض'
                  ? 'قبض مباشر'
                  : 'دفع',
          reference: cash.reference,
          description: '${cash.description} · الصندوق: $boxName',
          debit: cash.type == 'صرف' ? cash.amount : 0,
          credit: cash.type == 'قبض' ? cash.amount : 0));
    }
    final representedReferences = result.map((line) => line.reference).toSet();
    String ledgerName(String id) {
      if (names.containsKey(id)) return names[id]!;
      if (id.startsWith('cash:')) {
        final boxId = id.substring(5);
        return 'صندوق: ${app.cashBoxes.where((box) => box.id == boxId).firstOrNull?.name ?? 'غير معروف'}';
      }
      return switch (id) {
        'taxes' => 'الضرائب',
        'expenses' => 'المصروفات',
        'broker_income' => 'صاحب النظام',
        _ => id
      };
    }

    for (final entry in LedgerStore.instance
        .entriesFor(_activePartyId)
        .where((entry) => included(entry.createdAt))) {
      if (representedReferences.contains(entry.reference)) continue;
      final counterpart = LedgerStore.instance.entries
          .where((candidate) =>
              candidate.reference == entry.reference &&
              candidate.accountId != entry.accountId)
          .firstOrNull;
      final counterpartName = counterpart == null
          ? 'الحساب المقابل'
          : ledgerName(counterpart.accountId);
      result.add(_PartyStatementLine(
          date: entry.createdAt,
          kind: 'قيد يومي',
          reference: entry.reference,
          description:
              '${entry.description} · ${entry.debit > 0 ? 'إلى' : 'من'} $counterpartName',
          debit: entry.debit,
          credit: entry.credit));
      representedReferences.add(entry.reference);
    }
    final filtered = result.where((line) {
      switch (movementFilter) {
        case 'مبيعات':
          return line.kind == 'بيع رعوي' || line.kind == 'شراء عميل';
        case 'دفعات':
          return line.kind == 'دفعة';
        case 'مسلمات':
          return line.kind == 'مسلمات';
        default:
          return true;
      }
    }).toList();
    filtered.sort((a, b) => b.date.compareTo(a.date));
    return filtered;
  }

  Future<void> _showPartyCashAction(BuildContext context, AppStore app,
      {required bool isReceipt}) async {
    final amount = TextEditingController();
    final description = TextEditingController();
    final activeBoxes = app.cashBoxes.where((box) => box.active).toList();
    if (activeBoxes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('أضف صندوقًا نشطًا أولًا')));
      return;
    }
    String boxId = activeBoxes.first.id;
    final formKey = GlobalKey<FormState>();
    await showDialog<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
            builder: (context, setState) => AlertDialog(
                    title: Text(isReceipt
                        ? 'إضافة مبلغ إلى حساب ${_activePartyName}'
                        : 'تسليم مبلغ من حساب ${_activePartyName}'),
                    content: Form(
                        key: formKey,
                        child: SingleChildScrollView(
                            child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                              Text(isReceipt
                                  ? 'سيُسجل المبلغ كمقبوض من الحساب ويخفض رصيده الدائن.'
                                  : 'سيُسجل المبلغ كمسلّم للحساب ويخفض المبلغ المستحق له.'),
                              const SizedBox(height: 14),
                              TextFormField(
                                  controller: amount,
                                  autofocus: true,
                                  keyboardType: TextInputType.number,
                                  decoration: InputDecoration(
                                      labelText: 'المبلغ (${app.currency})'),
                                  validator: (value) =>
                                      double.tryParse(value ?? '') == null ||
                                              double.parse(value!) <= 0
                                          ? 'أدخل مبلغًا صحيحًا'
                                          : null),
                              const SizedBox(height: 10),
                              DropdownButtonFormField<String>(
                                  initialValue: boxId,
                                  decoration: const InputDecoration(
                                      labelText: 'الصندوق'),
                                  items: activeBoxes
                                      .map((box) => DropdownMenuItem(
                                          value: box.id,
                                          child: Text(
                                              '${box.name} — ${formatWholeDown(app.cashBalance(box.id))} ${app.currency}')))
                                      .toList(),
                                  onChanged: (value) =>
                                      setState(() => boxId = value ?? boxId)),
                              const SizedBox(height: 10),
                              TextField(
                                  controller: description,
                                  decoration: const InputDecoration(
                                      labelText: 'البيان (اختياري)'))
                            ]))),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(dialogContext),
                          child: const Text('إلغاء')),
                      FilledButton.icon(
                          onPressed: () async {
                            if (!formKey.currentState!.validate()) return;
                            try {
                              final value = double.parse(amount.text);
                              if (isReceipt) {
                                await app.receiveForParty(
                                    cashBoxId: boxId,
                                    partyId: _activePartyId,
                                    amount: value,
                                    description: description.text.trim());
                              } else {
                                await app.deliverToParty(
                                    cashBoxId: boxId,
                                    partyId: _activePartyId,
                                    amount: value,
                                    description: description.text.trim());
                              }
                              if (dialogContext.mounted)
                                Navigator.pop(dialogContext);
                              if (context.mounted)
                                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                                    content: Text(isReceipt
                                        ? 'تم تسجيل المبلغ المقبوض وتحديث الحساب'
                                        : 'تم تسجيل المبلغ المسلّم وتحديث الحساب')));
                            } catch (error) {
                              if (context.mounted)
                                ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                        content:
                                            Text('تعذر حفظ الحركة: $error')));
                            }
                          },
                          icon: Icon(isReceipt ? Icons.check : Icons.done_all),
                          label: const Text('حفظ الحركة'))
                    ])));
    amount.dispose();
    description.dispose();
  }

  ReportFilter get _pdfFilter => ReportFilter(from: from, to: to);

  PdfRequest _partyPdfRequest(AppStore app, PdfReportKind kind,
          {String? fileName}) =>
      PdfRequest(
        kind: kind,
        title: 'كشف ${_activePartyName}',
        store: app,
        partyId: _activePartyId,
        partyName: _activePartyName,
        filter: _pdfFilter,
        movementFilter: movementFilter,
        fileName: fileName ?? 'party_${_activePartyId}_statement.pdf',
      );

  Future<void> _previewPdf(AppStore app) async {
    await UnifiedPdfService.preview(
      context,
      _partyPdfRequest(app, PdfReportKind.partyStatement),
    );
  }

  Future<void> _previewBatchPdf(AppStore app) async {
    await UnifiedPdfService.preview(
      context,
      PdfRequest(
        kind: PdfReportKind.partyBatch,
        title: 'كشف الحسابات الجماعي',
        store: app,
        filter: _pdfFilter,
        movementFilter: movementFilter,
        fileName: 'compact_party_statements.pdf',
      ),
    );
  }

  Future<void> _previewDailyCardsPdf(AppStore app) async {
    await UnifiedPdfService.preview(
      context,
      _partyPdfRequest(
        app,
        PdfReportKind.dailyStatementCards,
        fileName: 'daily_party_statement_cards.pdf',
      ),
    );
  }

  Future<void> _exportDailyCardsPdf(AppStore app) async {
    try {
      await UnifiedPdfService.share(_partyPdfRequest(
        app,
        PdfReportKind.dailyStatementCards,
        fileName: 'daily_party_statement_cards.pdf',
      ));
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('تعذر مشاركة الكشف اليومي: $error')));
    }
  }

  Future<void> _exportPdf(AppStore app) async {
    try {
      await UnifiedPdfService.share(_partyPdfRequest(
        app,
        PdfReportKind.partyStatement,
      ));
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('تعذر تصدير PDF: $error')));
    }
  }

  Future<void> _exportExcel(AppStore app) async {
    try {
      await PartyStatementExportService.shareExcel(app,
          partyId: _activePartyId,
          partyName: _activePartyName,
          from: from,
          to: to,
          movementFilter: movementFilter);
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('تعذر تصدير Excel: $error')));
    }
  }

  Future<void> _showAccountLinkDialog(
      BuildContext context, AppStore app, Party party) async {
    String selected = party.isLinkedAccount ? party.linkedAccountId : 'none';
    final options = <DropdownMenuItem<String>>[
      const DropdownMenuItem(
          value: 'none', child: Text('بدون ربط — حساب مستقل')),
      const DropdownMenuItem(value: 'taxes', child: Text('حساب الضرائب')),
      ...app.cashBoxes.map((box) => DropdownMenuItem(
          value: 'cash:${box.id}', child: Text('صندوق: ${box.name}'))),
      ...AdvancedStore.instance.expenseAccounts.map((account) =>
          DropdownMenuItem(
              value: account.id, child: Text('حساب صرف: ${account.name}'))),
    ];
    await showDialog<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
            builder: (dialogContext, setDialogState) => AlertDialog(
                    title: Text('ربط حساب ${party.name}'),
                    content: DropdownButtonFormField<String>(
                        initialValue:
                            options.any((item) => item.value == selected)
                                ? selected
                                : 'none',
                        decoration: const InputDecoration(
                            labelText: 'الحساب الأصلي الذي يعكس حركاته'),
                        items: options,
                        onChanged: (value) =>
                            setDialogState(() => selected = value ?? 'none')),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(dialogContext),
                          child: const Text('إلغاء')),
                      FilledButton(
                          onPressed: () async {
                            try {
                              final type = selected == 'none'
                                  ? ''
                                  : selected == 'taxes'
                                      ? 'tax'
                                      : selected.startsWith('cash:')
                                          ? 'cash'
                                          : 'expense';
                              await app.updateParty(
                                  id: party.id,
                                  name: party.name,
                                  phone: party.phone,
                                  address: party.address,
                                  roles: party.roles,
                                  linkedAccountType: type,
                                  linkedAccountId:
                                      selected == 'none' ? '' : selected);
                              if (dialogContext.mounted)
                                Navigator.pop(dialogContext);
                              if (context.mounted)
                                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                                    content: Text(type.isEmpty
                                        ? 'تم إلغاء ربط الحساب'
                                        : 'تم ربط الحساب، وستظهر حركات الحساب الأصلي في كشفه')));
                            } catch (error) {
                              if (context.mounted)
                                ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                        content:
                                            Text('تعذر حفظ الربط: $error')));
                            }
                          },
                          child: const Text('حفظ الربط'))
                    ])));
  }

  Future<void> _pickDate(bool isFrom) async {
    final value = await showDatePicker(
        context: context,
        firstDate: DateTime(2020),
        lastDate: DateTime(2100),
        initialDate: DateTime.now());
    if (value != null)
      setState(() {
        if (isFrom) {
          from = value;
        } else {
          to = value;
        }
      });
  }

  String _date(DateTime value) =>
      '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';
}

class _PartyHeader extends StatelessWidget {
  const _PartyHeader(
      {required this.name, required this.party, required this.balance});
  final String name;
  final Party? party;
  final double balance;
  @override
  Widget build(BuildContext context) {
    final roles = [
      if (party?.isSeller == true) 'رعوي',
      if (party?.isCustomer == true) 'عميل'
    ];
    return Card(
        child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              CircleAvatar(
                  radius: 26,
                  child: Icon(
                      roles.length == 2 ? Icons.swap_horiz : Icons.person)),
              const SizedBox(width: 12),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(name,
                        style: const TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 18)),
                    Text(roles.isEmpty ? 'طرف' : roles.join(' · ')),
                    if (party?.phone.isNotEmpty == true)
                      Text(party!.phone,
                          style: Theme.of(context).textTheme.bodySmall)
                  ])),
              Text(
                  formatBalanceWithDirection(balance,
                      currency: AppStore.instance.currency),
                  textAlign: TextAlign.end,
                  style: const TextStyle(fontWeight: FontWeight.w800))
            ])));
  }
}

class _StatementMetric extends StatelessWidget {
  const _StatementMetric(
      {required this.label, required this.value, required this.color});
  final String label;
  final double value;
  final Color color;
  @override
  Widget build(BuildContext context) => Card(
      child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(children: [
            Icon(Icons.account_balance_wallet, color: color, size: 20),
            const SizedBox(height: 4),
            Text(label,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11)),
            const SizedBox(height: 4),
            Text('${formatWholeDown(value)} ${AppStore.instance.currency}',
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontWeight: FontWeight.w800, color: color, fontSize: 12))
          ])));
}

class _StatementLineTile extends StatelessWidget {
  const _StatementLineTile({required this.line});
  final _PartyStatementLine line;
  @override
  Widget build(BuildContext context) {
    final isDebit = line.debit > 0;
    final amount = isDebit ? line.debit : line.credit;
    return Card(
        child: ListTile(
            onTap: () => _showDetails(context),
            leading: CircleAvatar(
                backgroundColor: isDebit
                    ? Colors.orange.withValues(alpha: .12)
                    : Colors.blue.withValues(alpha: .12),
                child: Icon(isDebit ? Icons.arrow_downward : Icons.arrow_upward,
                    color: isDebit ? Colors.orange : Colors.blue)),
            title: Text(line.kind,
                style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(
                '${line.description}\nالمرجع: ${line.reference}\n${line.date.toString().substring(0, 16)}'),
            isThreeLine: true,
            trailing: Text(
                '${isDebit ? 'عليه' : 'له'}\n${formatWholeDown(amount)} ${AppStore.instance.currency}',
                textAlign: TextAlign.end,
                style: TextStyle(
                    color: isDebit ? Colors.orange : Colors.blue,
                    fontWeight: FontWeight.w800))));
  }

  void _showDetails(BuildContext context) {
    showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
                title: Text('تفاصيل ${line.kind}'),
                content: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('نوع الحركة: ${line.kind}'),
                      const SizedBox(height: 8),
                      Text('البيان: ${line.description}'),
                      const SizedBox(height: 8),
                      Text('المرجع: ${line.reference}'),
                      const SizedBox(height: 8),
                      Text('التاريخ: ${line.date}'),
                      const SizedBox(height: 8),
                      Text(
                          'عليه: ${formatWholeDown(line.debit)} ${AppStore.instance.currency}'),
                      Text(
                          'له: ${formatWholeDown(line.credit)} ${AppStore.instance.currency}')
                    ]),
                actions: [
                  FilledButton(
                      onPressed: () => Navigator.pop(dialogContext),
                      child: const Text('إغلاق'))
                ]));
  }
}

class AccountMonthlyChartPage extends StatelessWidget {
  const AccountMonthlyChartPage(
      {super.key, required this.accountId, required this.name});
  final String accountId;
  final String name;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: LedgerStore.instance,
        builder: (context, _) {
          final now = DateTime.now();
          final start = DateTime(now.year, now.month);
          final nextMonth = DateTime(now.year, now.month + 1);
          final days = DateTime(now.year, now.month + 1, 0).day;
          final dailyDebit = List<double>.filled(days, 0);
          final dailyCredit = List<double>.filled(days, 0);
          for (final entry in LedgerStore.instance.entriesFor(accountId)) {
            if (!entry.createdAt.isBefore(start) &&
                entry.createdAt.isBefore(nextMonth)) {
              final index = entry.createdAt.day - 1;
              dailyDebit[index] += entry.debit;
              dailyCredit[index] += entry.credit;
            }
          }
          final totalDebit = dailyDebit.fold(0.0, (sum, value) => sum + value);
          final totalCredit =
              dailyCredit.fold(0.0, (sum, value) => sum + value);
          final maxValue = [...dailyDebit, ...dailyCredit]
              .fold(0.0, (max, value) => value > max ? value : max);
          return Scaffold(
            appBar: AppBar(title: Text('حركة حساب $name')),
            body: ListView(padding: const EdgeInsets.all(20), children: [
              Card(
                  child: ListTile(
                      leading: const Icon(Icons.calendar_month),
                      title: const Text('الشهر الحالي'),
                      subtitle: Text(
                          '${now.year}-${now.month.toString().padLeft(2, '0')}'),
                      trailing: Text('$days يوم'))),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                    child: _ChartMetric(
                        label: 'إجمالي المدين',
                        value: totalDebit,
                        color: Colors.orange)),
                const SizedBox(width: 8),
                Expanded(
                    child: _ChartMetric(
                        label: 'إجمالي الدائن',
                        value: totalCredit,
                        color: Colors.blue))
              ]),
              const SizedBox(height: 16),
              Card(
                  child: Padding(
                      padding: const EdgeInsets.fromLTRB(8, 20, 20, 12),
                      child: SizedBox(
                          height: 330,
                          child: BarChart(BarChartData(
                            maxY: maxValue == 0 ? 100 : maxValue * 1.2,
                            minY: 0,
                            alignment: BarChartAlignment.spaceAround,
                            groupsSpace: 4,
                            gridData:
                                FlGridData(show: true, drawVerticalLine: false),
                            borderData: FlBorderData(show: false),
                            titlesData: FlTitlesData(
                              topTitles: const AxisTitles(
                                  sideTitles: SideTitles(showTitles: false)),
                              rightTitles: const AxisTitles(
                                  sideTitles: SideTitles(showTitles: false)),
                              leftTitles: AxisTitles(
                                  sideTitles: SideTitles(
                                      showTitles: true,
                                      reservedSize: 48,
                                      getTitlesWidget: (value, meta) => Text(
                                          _compact(value),
                                          style:
                                              const TextStyle(fontSize: 9)))),
                              bottomTitles: AxisTitles(
                                  sideTitles: SideTitles(
                                      showTitles: true,
                                      reservedSize: 28,
                                      getTitlesWidget: (value, meta) {
                                        final day = value.toInt() + 1;
                                        return day == 1 ||
                                                day % 5 == 0 ||
                                                day == days
                                            ? SideTitleWidget(
                                                axisSide: meta.axisSide,
                                                child: Text('$day',
                                                    style: const TextStyle(
                                                        fontSize: 9)))
                                            : const SizedBox.shrink();
                                      })),
                            ),
                            barGroups: List.generate(
                                days,
                                (index) => BarChartGroupData(
                                        x: index,
                                        barsSpace: 2,
                                        barRods: [
                                          BarChartRodData(
                                              toY: dailyDebit[index],
                                              color: Colors.orange,
                                              width: 5,
                                              borderRadius: BorderRadius.zero),
                                          BarChartRodData(
                                              toY: dailyCredit[index],
                                              color: Colors.blue,
                                              width: 5,
                                              borderRadius: BorderRadius.zero)
                                        ])),
                          ))))),
              const SizedBox(height: 12),
              const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(Icons.square, color: Colors.orange, size: 14),
                SizedBox(width: 5),
                Text('مدين'),
                SizedBox(width: 20),
                Icon(Icons.square, color: Colors.blue, size: 14),
                SizedBox(width: 5),
                Text('دائن')
              ]),
              const SizedBox(height: 12),
              if (totalDebit == 0 && totalCredit == 0)
                const _AdvancedEmpty(
                    text: 'لا توجد حركات حسابية خلال الشهر الحالي.'),
            ]),
          );
        },
      );

  static String _compact(double value) {
    if (value >= 1000000) return '${formatWholeDown(value / 1000000)}م';
    if (value >= 1000) return '${formatWholeDown(value / 1000)}ك';
    return formatWholeDown(value);
  }
}

class _ChartMetric extends StatelessWidget {
  const _ChartMetric(
      {required this.label, required this.value, required this.color});
  final String label;
  final double value;
  final Color color;
  @override
  Widget build(BuildContext context) => Card(
      child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(children: [
            Icon(Icons.payments_outlined, color: color),
            const SizedBox(height: 5),
            Text(label),
            const SizedBox(height: 4),
            Text('${formatWholeDown(value)} ${AppStore.instance.currency}',
                style: TextStyle(color: color, fontWeight: FontWeight.w800))
          ])));
}

/// فورم ضريبة يومية سريع يعيد استخدام AppStore.addDailyTax وقيده المحاسبي الأصلي.
Future<void> showQuickDailyTaxForm(BuildContext context) {
  return showQuickFormSheet(
    context: context,
    title: 'إضافة ضريبة',
    icon: Icons.receipt_long_rounded,
    child: const _QuickDailyTaxForm(),
  );
}

class _QuickDailyTaxForm extends StatefulWidget {
  const _QuickDailyTaxForm();

  @override
  State<_QuickDailyTaxForm> createState() => _QuickDailyTaxFormState();
}

class _QuickDailyTaxFormState extends State<_QuickDailyTaxForm> {
  final _amount = TextEditingController();
  final _paidAmount = TextEditingController();
  final _description = TextEditingController();
  DateTime _selectedDate = DateTime.now();
  String? _cashBoxId;
  bool _saving = false;

  @override
  void dispose() {
    _amount.dispose();
    _paidAmount.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      initialDate: _selectedDate,
    );
    if (picked != null && mounted) {
      setState(() {
        _selectedDate = DateTime(picked.year, picked.month, picked.day);
      });
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final due = double.tryParse(_amount.text.trim());
    final paid = _paidAmount.text.trim().isEmpty
        ? 0.0
        : double.tryParse(_paidAmount.text.trim());
    if (due == null || due <= 0 || paid == null || paid < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أدخل قيمة ضريبة ومسلّمات صحيحة')),
      );
      return;
    }
    if (paid > 0 && (_cashBoxId == null || _cashBoxId!.isEmpty)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('اختر الصندوق الذي سُلّمت منه الضريبة')),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      await AppStore.instance.addDailyTax(
        amount: due,
        paidAmount: paid,
        date: _selectedDate,
        description: _description.text,
        cashBoxId: paid > 0 ? (_cashBoxId ?? '') : '',
      );
      if (!mounted) return;
      _amount.clear();
      _paidAmount.clear();
      _description.clear();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم تسجيل الضريبة وترحيل قيدها بنجاح')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.toString())),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _dateLabel(DateTime value) =>
      '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final store = AppStore.instance;
    final activeBoxes = store.cashBoxes.where((box) => box.active).toList();
    if (_cashBoxId != null && !activeBoxes.any((box) => box.id == _cashBoxId)) {
      _cashBoxId = null;
    }
    _cashBoxId ??= activeBoxes.firstOrNull?.id;

    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 28),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                OutlinedButton.icon(
                  onPressed: _saving ? null : _pickDate,
                  icon: const Icon(Icons.calendar_today_outlined),
                  label: Text('تاريخ الضريبة: ${_dateLabel(_selectedDate)}'),
                ),
                const SizedBox(height: 12),
                Text(
                  'دخل المصلح قبل الضريبة: ${money(store.brokerIncomeForDate(_selectedDate))}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _amount,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'مستحقات الضريبة لهذا اليوم',
                    helperText: 'تُسجّل سواء تم تسليمها أم لا',
                    prefixIcon: Icon(Icons.receipt_long_outlined),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _paidAmount,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'المسلّمات الفعلية من الضريبة',
                    helperText: 'اتركه صفراً إذا لم يتم التسليم',
                    prefixIcon: Icon(Icons.payments_outlined),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _description,
                  decoration: const InputDecoration(
                    labelText: 'البيان',
                    prefixIcon: Icon(Icons.notes_outlined),
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: _cashBoxId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'الصندوق الذي تم دفع الضريبة منه',
                    prefixIcon: Icon(Icons.account_balance_wallet_outlined),
                  ),
                  items: activeBoxes
                      .map((box) => DropdownMenuItem(
                            value: box.id,
                            child: Text('${box.name} — ${money(store.cashBalance(box.id))}'),
                          ))
                      .toList(),
                  onChanged: _saving
                      ? null
                      : (value) => setState(() => _cashBoxId = value),
                ),
                const SizedBox(height: 18),
                FilledButton.icon(
                  onPressed: _saving ? null : _save,
                  icon: _saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.save_outlined),
                  label: Text(_saving ? 'جارٍ الحفظ...' : 'حفظ الضريبة'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class DailyTaxPage extends StatefulWidget {
  const DailyTaxPage({super.key});
  @override
  State<DailyTaxPage> createState() => _DailyTaxPageState();
}

class _DailyTaxPageState extends State<DailyTaxPage> {
  DateTime selectedDate = DateTime.now();
  String? selectedCashBoxId;
  final amount = TextEditingController();
  final paidAmount = TextEditingController();
  final description = TextEditingController();

  @override
  Widget build(BuildContext context) {
    final store = AppStore.instance;
    final dayTaxes = store.dailyTaxes
        .where((tax) =>
            tax.createdAt.year == selectedDate.year &&
            tax.createdAt.month == selectedDate.month &&
            tax.createdAt.day == selectedDate.day)
        .toList();
    final activeBoxes = store.cashBoxes.where((box) => box.active).toList();
    selectedCashBoxId ??= activeBoxes.firstOrNull?.id;
    return AnimatedBuilder(
        animation: store,
        builder: (context, _) => Scaffold(
            appBar: AppBar(title: const Text('الضريبة اليومية')),
            body: ListView(padding: const EdgeInsets.all(20), children: [
              Card(
                  child: ListTile(
                      leading: const Icon(Icons.calendar_today),
                      title: const Text('يوم الضريبة'),
                      subtitle: Text(_date(selectedDate)),
                      trailing: IconButton(
                          onPressed: _pickDate,
                          icon: const Icon(Icons.edit_calendar)))),
              const SizedBox(height: 12),
              Card(
                  child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                                'دخل المصلح قبل الضريبة: ${money(store.brokerIncomeForDate(selectedDate))}',
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700)),
                            const SizedBox(height: 6),
                            Text(
                                'إجمالي الضريبة المستحقة: ${money(dayTaxes.fold(0.0, (sum, tax) => sum + tax.amount))}',
                                style: const TextStyle(color: Colors.red)),
                            const SizedBox(height: 6),
                            Text(
                                'مشتريات صاحب الضريبة: ${money(store.taxOwnerPurchasesForDate(selectedDate))}',
                                style: const TextStyle(color: Colors.orange)),
                            const SizedBox(height: 6),
                            Text(
                                'الصافي المتوقع دفعه: ${money(dayTaxes.fold(0.0, (sum, tax) => sum + (tax.amount - tax.purchaseOffset).clamp(0.0, double.infinity)))}',
                                style: const TextStyle(
                                    fontWeight: FontWeight.w800)),
                            const SizedBox(height: 6),
                            Text(
                                'صافي دخل المصلح بعد الضريبة: ${money(store.brokerNetIncomeForDate(selectedDate))}',
                                style: const TextStyle(
                                    fontWeight: FontWeight.w800)),
                          ]))),
              const SizedBox(height: 12),
              Card(
                  child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(children: [
                        TextField(
                            controller: amount,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                                labelText: 'مستحقات الضريبة لهذا اليوم',
                                helperText: 'تُسجّل سواء تم تسليمها أم لا',
                                prefixIcon: Icon(Icons.receipt_long))),
                        TextField(
                            controller: paidAmount,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                                labelText: 'المسلّمات الفعلية من الضريبة',
                                helperText: 'اتركه صفرًا إذا لم يتم التسليم',
                                prefixIcon: Icon(Icons.payments_outlined))),
                        TextField(
                            controller: description,
                            decoration:
                                const InputDecoration(labelText: 'البيان')),
                        DropdownButtonFormField<String>(
                            initialValue: selectedCashBoxId,
                            decoration: const InputDecoration(
                                labelText: 'الصندوق الذي تم دفع الضريبة منه',
                                prefixIcon: Icon(Icons.account_balance_wallet)),
                            items: activeBoxes
                                .map((box) => DropdownMenuItem(
                                    value: box.id,
                                    child: Text(
                                        '${box.name} — ${money(store.cashBalance(box.id))}')))
                                .toList(),
                            onChanged: (value) =>
                                setState(() => selectedCashBoxId = value)),
                        const SizedBox(height: 12),
                        SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                                onPressed: _save,
                                icon: const Icon(Icons.save),
                                label: const Text('حفظ الضريبة')))
                      ]))),
              _TaxBalancePanel(dayTaxes: dayTaxes, currency: store.currency),
              const SizedBox(height: 16),
              Text('ضرائب يوم ${_date(selectedDate)}',
                  style: const TextStyle(fontWeight: FontWeight.w800)),
              ...dayTaxes.reversed.map<Widget>((tax) => Card(
                    child: ListTile(
                      leading:
                          const Icon(Icons.receipt_long, color: Colors.red),
                      title: Text(
                          'مستحق له ${money(tax.amount)} · عليه من المشتريات ${money(tax.purchaseOffset)} · المتبقي له ${money((tax.amount - tax.purchaseOffset - tax.paidAmount).clamp(0.0, double.infinity))}'),
                      subtitle: Text(
                          '${tax.description}\nالمسلّمات الفعلية: ${money(tax.paidAmount)} · الصندوق: ${store.cashBoxes.where((box) => box.id == tax.cashBoxId).firstOrNull?.name ?? 'غير محدد'}'),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        IconButton(
                            tooltip: 'تعديل الضريبة',
                            icon: const Icon(Icons.edit_outlined),
                            onPressed: () => _editTax(context, tax)),
                        IconButton(
                            tooltip: 'إلغاء الضريبة',
                            icon: const Icon(Icons.delete_outline,
                                color: Colors.red),
                            onPressed: () async {
                              final ok = await _confirmAction(
                                  context, 'إلغاء الضريبة؟');
                              if (ok) {
                                await AppStore.instance.deleteDailyTax(tax.id);
                                if (mounted)
                                  ScaffoldMessenger.of(this.context)
                                      .showSnackBar(const SnackBar(
                                          content: Text(
                                              'تم إلغاء الضريبة وتحديث التقارير')));
                              }
                            }),
                      ]),
                    ),
                  )),
            ])));
  }

  Future<void> _editTax(BuildContext context, DailyTaxRecord tax) async {
    final editedAmount = TextEditingController(text: tax.amount.toString());
    final editedDescription = TextEditingController(text: tax.description);
    DateTime editedDate = tax.createdAt;
    await showDialog<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
            builder: (dialogContext, setDialogState) => AlertDialog(
                    title: const Text('تعديل الضريبة اليومية'),
                    content: Column(mainAxisSize: MainAxisSize.min, children: [
                      TextField(
                          controller: editedAmount,
                          keyboardType: TextInputType.number,
                          decoration:
                              const InputDecoration(labelText: 'قيمة الضريبة')),
                      TextField(
                          controller: editedDescription,
                          decoration:
                              const InputDecoration(labelText: 'البيان')),
                      OutlinedButton.icon(
                          onPressed: () async {
                            final picked = await showDatePicker(
                                context: dialogContext,
                                firstDate: DateTime(2020),
                                lastDate: DateTime(2100),
                                initialDate: editedDate);
                            if (picked != null)
                              setDialogState(() => editedDate = picked);
                          },
                          icon: const Icon(Icons.calendar_today),
                          label: Text(_date(editedDate)))
                    ]),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(dialogContext),
                          child: const Text('إلغاء')),
                      FilledButton(
                          onPressed: () async {
                            try {
                              await AppStore.instance.updateDailyTax(
                                  id: tax.id,
                                  amount: double.parse(editedAmount.text),
                                  date: editedDate,
                                  description: editedDescription.text);
                              if (dialogContext.mounted)
                                Navigator.pop(dialogContext);
                              if (mounted)
                                ScaffoldMessenger.of(this.context).showSnackBar(
                                    const SnackBar(
                                        content: Text(
                                            'تم تعديل الضريبة وتحديث التقارير')));
                            } catch (error) {
                              if (dialogContext.mounted)
                                ScaffoldMessenger.of(dialogContext)
                                    .showSnackBar(SnackBar(
                                        content: Text(error.toString())));
                            }
                          },
                          child: const Text('حفظ التعديل'))
                    ])));
    editedAmount.dispose();
    editedDescription.dispose();
  }

  Future<void> _pickDate() async {
    final value = await showDatePicker(
        context: context,
        firstDate: DateTime(2020),
        lastDate: DateTime(2100),
        initialDate: selectedDate);
    if (value != null) setState(() => selectedDate = value);
  }

  Future<void> _save() async {
    try {
      final due = double.parse(amount.text);
      final paid =
          paidAmount.text.trim().isEmpty ? 0.0 : double.parse(paidAmount.text);
      await AppStore.instance.addDailyTax(
          amount: due,
          paidAmount: paid,
          date: selectedDate,
          description: description.text,
          cashBoxId: paid > 0 ? (selectedCashBoxId ?? '') : '');
      amount.clear();
      paidAmount.clear();
      description.clear();
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('تم تسجيل الضريبة وخصمها من دخل المصلح')));
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
    }
  }

  String _date(DateTime value) =>
      '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';
  @override
  void dispose() {
    amount.dispose();
    paidAmount.dispose();
    description.dispose();
    super.dispose();
  }
}

class _TaxBalancePanel extends StatelessWidget {
  const _TaxBalancePanel({required this.dayTaxes, required this.currency});
  final List<DailyTaxRecord> dayTaxes;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final due = dayTaxes.fold<double>(0, (sum, tax) => sum + tax.amount);
    final purchaseOffset =
        dayTaxes.fold<double>(0, (sum, tax) => sum + tax.purchaseOffset);
    final paid = dayTaxes.fold<double>(0, (sum, tax) => sum + tax.paidAmount);
    final remaining =
        (due - purchaseOffset - paid).clamp(0.0, double.infinity).toDouble();
    Widget item(String title, double value, Color color) => Expanded(
          child: Column(children: [
            Text(formatWholeDown(value),
                style: TextStyle(
                    color: color, fontSize: 18, fontWeight: FontWeight.w900)),
            Text('$title ($currency)',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall),
          ]),
        );
    return Card(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('ملخص الضرائب لهذا اليوم',
              style: TextStyle(fontWeight: FontWeight.w900)),
          const SizedBox(height: 10),
          Row(children: [
            item('له: المستحقات', due, Colors.green.shade700),
            item('عليه: خصم المشتريات', purchaseOffset, Colors.red.shade700),
            item('المسلّمات', paid, Colors.blue.shade700),
            item('المتبقي له', remaining, Colors.orange.shade800),
          ]),
          const SizedBox(height: 8),
          Text('الرصيد = له − عليه من المشتريات − المسلّمات',
              style: Theme.of(context).textTheme.bodySmall),
        ]),
      ),
    );
  }
}

Future<bool> _confirmAction(BuildContext context, String title) async =>
    await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
                title: Text(title),
                content: const Text(
                    'سيتم حذف السجل والقيود المرتبطة به. هل تريد المتابعة؟'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dialogContext, false),
                      child: const Text('إلغاء')),
                  FilledButton(
                      onPressed: () => Navigator.pop(dialogContext, true),
                      child: const Text('تأكيد'))
                ])) ??
    false;

String money(double value) =>
    '${formatWholeDown(value)} ${AppStore.instance.currency}';
