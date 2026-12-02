import 'package:flutter/material.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:image/image.dart' as img;
import '../../../core/store/app_store.dart';
import '../../../core/ledger/ledger_store.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/advanced/advanced_store.dart';
import '../../../core/reports/report_export_service.dart';
import '../../../core/reports/cash_ledger_reconciliation.dart';
import '../../../core/reports/report_cache.dart';
import '../../../core/reports/daily_closing_service.dart';
import '../../../core/reports/broker_net_income_calculation.dart';
import '../../../core/reports/unified_pdf_service.dart';
import '../../../core/messaging/customer_messaging_service.dart';
import '../../../core/backup/local_backup_service.dart';
import 'google_drive_backup_page.dart';
import 'fiscal_year_page.dart';
import 'fiscal_archive_viewer_page.dart';
import '../../../core/storage/relational_repository.dart';
import 'advanced_pages.dart';
import 'accounting_books_pages.dart';
import 'account_search_field.dart';
import '../../auth/data/firebase_auth_service.dart';
import '../../auth/data/local_auth_session.dart';
import '../../auth/presentation/login_page.dart';
import '../../../core/sync/sync_runtime.dart';
import '../../../core/sync/tenant_context.dart';
import '../../../core/sync/tenant_access_service.dart';
import '../../../core/sync/firebase_usage_meter.dart';

import 'report_period_filter.dart';
import 'quick_form_sheet.dart';
import '../../../core/utils/number_formatters.dart';
import 'admin_management_page.dart';
import 'firebase_usage_diagnostics_page.dart';

/// اسم نوع الطرف المعروض اعتماداً على أدواره الفعلية، دون استنتاج دور غير مسجل.
String partyRoleLabel(Party party) {
  if (party.isSeller && party.isCustomer) return 'رعوي وعميل';
  if (party.isSeller) return 'رعوي';
  if (party.isCustomer) return 'عميل';
  return 'حساب عام';
}

String money(double value) =>
    '${formatWholeDown(value)} ${AppStore.instance.currency}';

class CustomersPage extends StatelessWidget {
  const CustomersPage({super.key});
  @override
  Widget build(BuildContext context) => const PartiesPage();
}

class SellersPage extends StatelessWidget {
  const SellersPage({super.key});
  @override
  Widget build(BuildContext context) => const PartiesPage();
}

class PartiesPage extends StatefulWidget {
  const PartiesPage({super.key});
  @override
  State<PartiesPage> createState() => _PartiesPageState();
}

class _PartiesPageState extends State<PartiesPage> {
  String query = '';
  String partyFilter = 'الكل';
  bool _searchScenarioRecorded = false;

  @override
  void initState() {
    super.initState();
    unawaited(FirebaseUsageMeter.instance.recordScenario('فتح سجل الأطراف'));
  }
  @override
  Widget build(BuildContext context) {
    final store = AppStoreScope.of(context);
    final filteredParties = store.parties.where((party) {
      if (!party.active) return false;
      final matchesType = partyFilter == 'الكل' ||
          (partyFilter == 'العملاء' && party.isCustomer) ||
          (partyFilter == 'الرعويين' && party.isSeller);
      final matchesQuery = query.isEmpty ||
          party.name.toLowerCase().contains(query) ||
          party.phone.toLowerCase().contains(query) ||
          party.id.toLowerCase().contains(query);
      return matchesType && matchesQuery;
    }).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('سجل الحسابات والأطراف')),
      floatingActionButton: FloatingActionButton.extended(
          onPressed: () => showUnifiedPartyForm(context),
          icon: const Icon(Icons.person_add_alt_1),
          label: const Text('طرف جديد')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        TextField(
            onChanged: (value) {
              final hasQuery = value.trim().isNotEmpty;
              if (hasQuery && !_searchScenarioRecorded) {
                _searchScenarioRecorded = true;
                unawaited(FirebaseUsageMeter.instance.recordScenario(
                  'البحث عن طرف',
                  reason: 'بحث محلي داخل SQLite',
                ));
              } else if (!hasQuery) {
                _searchScenarioRecorded = false;
              }
              setState(() => query = value.trim().toLowerCase());
            },
            decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'بحث بالاسم أو الهاتف')),
        const SizedBox(height: 10),
        DropdownButtonFormField<String>(
            initialValue: partyFilter,
            decoration: const InputDecoration(
                labelText: 'عرض الأطراف حسب النوع',
                prefixIcon: Icon(Icons.filter_alt_outlined)),
            items: const ['الكل', 'العملاء', 'الرعويين']
                .map((value) =>
                    DropdownMenuItem(value: value, child: Text(value)))
                .toList(),
            onChanged: (value) =>
                setState(() => partyFilter = value ?? 'الكل')),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
              child: FilledButton.icon(
                  onPressed: () => _previewDirectory(partyFilter),
                  icon: const Icon(Icons.preview_outlined),
                  label: const Text('معاينة القسم'))),
          const SizedBox(width: 8),
          Expanded(
              child: OutlinedButton.icon(
                  onPressed: () => _excelDirectory(partyFilter),
                  icon: const Icon(Icons.table_chart_outlined),
                  label: const Text('Excel')))
        ]),
        const SizedBox(height: 16),
        if (store.parties.isEmpty)
          const _EmptyState(
              label: 'لا توجد حسابات. أضف حسابًا من نوع رعوي أو عميل.'),
        if (filteredParties.isEmpty && store.parties.isNotEmpty)
          const _EmptyState(label: 'لا توجد أطراف مطابقة للفلتر الحالي.'),
        ...filteredParties.map((party) {
          final summary = store.partyAccountSummary(party.id);
          return Card(
              child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
              child: PartyCardQuickActions(
                party: party,
                onNewSale: (role) => showQuickSaleForm(
                  context,
                  initialPartyId: party.id,
                  initialPartyRole: role,
                ),
                onAddInventory: () => showInventoryEntryForm(
                  context,
                  initialSellerId: party.id,
                ),
                onOpenAccount: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => CurrentAccountPartyPage(
                      accountId: party.id,
                      name: party.name,
                    ),
                  ),
                ),
              ),
            ),
            ListTile(
              leading: CircleAvatar(
                  child:
                      Icon(party.isSeller ? Icons.storefront : Icons.person)),
              title: Text(party.name,
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(
                  '${party.phone}\nنوع الحساب: ${partyRoleLabel(party)}'),
              isThreeLine: true,
              trailing: PopupMenuButton<String>(
                  onSelected: (value) {
                    if (value == 'edit') showEditPartyForm(context, party);
                    if (value == 'deactivate') _deactivateParty(context, party);
                  },
                  itemBuilder: (_) => [
                        const PopupMenuItem(
                            value: 'edit', child: Text('تعديل الطرف')),
                        const PopupMenuItem(
                            value: 'deactivate', child: Text('تعطيل الطرف'))
                      ]),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => CurrentAccountPartyPage(
                      accountId: party.id, name: party.name))),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: _PartyBalanceBadge(summary: summary),
            ),
          ]));
        }),
      ]),
    );
  }

  List<Party> _directoryParties(AppStore store, String section) => store.parties
      .where((party) =>
          party.active &&
          (section == 'الكل' ||
              (section == 'العملاء' && party.isCustomer) ||
              (section == 'الرعويين' && party.isSeller)))
      .toList();
  ReportTable _directoryReport(AppStore store, String section) {
    final parties = _directoryParties(store, section);
    final rows = parties.map((party) {
      final summary = store.partyAccountSummary(party.id);
      return [
        party.name,
        party.phone,
        party.address,
        partyRoleLabel(party),
        formatWholeDown(summary.owedToParty),
        formatWholeDown(summary.owedByParty),
        formatBalanceWithDirection(summary.netBalance),
      ];
    }).toList();
    final totalTo = parties.fold(0.0,
        (sum, party) => sum + store.partyAccountSummary(party.id).owedToParty);
    final totalFrom = parties.fold(0.0,
        (sum, party) => sum + store.partyAccountSummary(party.id).owedByParty);
    final totalBalance = totalFrom - totalTo;
    return ReportTable(
        title: 'تقرير ${section == 'الكل' ? 'الأطراف' : section}',
        headers: const [
          'الاسم',
          'الهاتف',
          'العنوان',
          'النوع',
          'له',
          'عليه',
          'الرصيد'
        ],
        rows: rows,
        totals: [
          [
            'الإجمالي الكلي',
            '',
            '',
            '${parties.length} حساب',
            formatWholeDown(totalTo),
            formatWholeDown(totalFrom),
            formatBalanceWithDirection(totalBalance)
          ]
        ]);
  }

  Future<void> _previewDirectory(String section) async {
    final store = AppStoreScope.of(context);
    final report = _directoryReport(store, section);
    if (!mounted) return;
    await UnifiedPdfService.preview(
      context,
      PdfRequest(
        kind: PdfReportKind.singleTable,
        title: report.title,
        store: store,
        report: report,
        fileName: 'party_directory.pdf',
      ),
    );
  }

  Future<void> _printDirectory(String section) async {
    try {
      final store = AppStoreScope.of(context);
      final report = _directoryReport(store, section);
      await UnifiedPdfService.print(PdfRequest(
        kind: PdfReportKind.singleTable,
        title: report.title,
        store: store,
        report: report,
        fileName: 'party_directory.pdf',
      ));
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('تعذرت طباعة التقرير: $error')));
    }
  }

  Future<void> _excelDirectory(String section) async {
    try {
      await ReportExportService.shareSingleExcel(
          _directoryReport(AppStoreScope.of(context), section));
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('تعذر تصدير التقرير: $error')));
    }
  }
}

/// اختصارات أعلى اسم الطرف، وتُعرض بحسب الأدوار المسجلة له.
class PartyCardQuickActions extends StatelessWidget {
  const PartyCardQuickActions({
    required this.party,
    required this.onNewSale,
    required this.onAddInventory,
    required this.onOpenAccount,
    super.key,
  });

  final Party party;
  final ValueChanged<String> onNewSale;
  final VoidCallback onAddInventory;
  final VoidCallback onOpenAccount;

  @override
  Widget build(BuildContext context) {
    final hasSellerRole = party.isSeller;
    final hasCustomerRole = party.isCustomer;
    final hasBothSaleRoles = hasSellerRole && hasCustomerRole;
    final actions = <Widget>[];

    if (hasSellerRole) {
      actions.add(
        OutlinedButton.icon(
          onPressed: () => onNewSale('seller'),
          icon: const Icon(Icons.add_shopping_cart_outlined),
          label: Text(hasBothSaleRoles ? 'بيع كبائع' : 'بيع جديد'),
        ),
      );
      actions.add(
        OutlinedButton.icon(
          onPressed: onAddInventory,
          icon: const Icon(Icons.inventory_2_outlined),
          label: const Text('إدخال كمية'),
        ),
      );
    }

    if (hasCustomerRole) {
      actions.add(
        OutlinedButton.icon(
          onPressed: () => onNewSale('customer'),
          icon: const Icon(Icons.add_shopping_cart_outlined),
          label: Text(hasBothSaleRoles ? 'بيع كعميل' : 'بيع جديد'),
        ),
      );
    }

    // الحساب العام لا يُعامل تلقائياً كعميل أو بائع؛ يظل كشف الحساب متاحاً فقط.
    actions.add(
      OutlinedButton.icon(
        onPressed: onOpenAccount,
        icon: const Icon(Icons.receipt_long_outlined),
        label: const Text('كشف الحساب'),
      ),
    );

    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: actions,
      ),
    );
  }
}

Future<void> _deactivateParty(BuildContext context, Party party) async {
  final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
              title: const Text('تعطيل الطرف'),
              content: Text(
                  'سيبقى سجل ${party.name} المحاسبي محفوظًا، ولن يظهر كطرف نشط في العمليات الجديدة. هل تريد المتابعة؟'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(dialogContext, false),
                    child: const Text('إلغاء')),
                FilledButton(
                    onPressed: () => Navigator.pop(dialogContext, true),
                    child: const Text('تعطيل'))
              ]));
  if (confirmed == true) {
    if (!context.mounted) return;
    try {
      await AppStoreScope.of(context).deactivateParty(party.id);
    } catch (e) {
      if (context.mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }
}

Future<void> showEditPartyForm(BuildContext context, Party party) async {
  final formKey = GlobalKey<FormState>();
  final name = TextEditingController(text: party.name);
  final phone = TextEditingController(text: party.phone);
  final address = TextEditingController(text: party.address);
  final roles = Set<String>.from(party.roles);
  await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
          builder: (context, setState) => AlertDialog(
                  title: const Text('تعديل الطرف'),
                  content: Form(
                      key: formKey,
                      child: SingleChildScrollView(
                          child:
                              Column(mainAxisSize: MainAxisSize.min, children: [
                        TextFormField(
                            controller: name,
                            decoration:
                                const InputDecoration(labelText: 'اسم الطرف'),
                            validator: (v) => v == null || v.trim().isEmpty
                                ? 'الاسم مطلوب'
                                : null),
                        TextField(
                            controller: phone,
                            decoration:
                                const InputDecoration(labelText: 'رقم الهاتف')),
                        TextField(
                            controller: address,
                            decoration:
                                const InputDecoration(labelText: 'العنوان')),
                        DropdownButtonFormField<String>(
                            initialValue:
                                roles.isEmpty ? 'account' : roles.first,
                            decoration:
                                const InputDecoration(labelText: 'نوع الحساب'),
                            items: const [
                              DropdownMenuItem(
                                  value: 'account',
                                  child:
                                      Text('حساب عام — يحدد دوره عند البيع')),
                              DropdownMenuItem(
                                  value: 'customer',
                                  child: Text('عميل افتراضي')),
                              DropdownMenuItem(
                                  value: 'seller', child: Text('رعوي افتراضي'))
                            ],
                            onChanged: (v) => setState(() {
                                  roles.clear();
                                  if (v != 'account') roles.add(v!);
                                }))
                      ]))),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(dialogContext),
                        child: const Text('إلغاء')),
                    FilledButton(
                        onPressed: () async {
                          try {
                            await AppStoreScope.of(context).updateParty(
                                id: party.id,
                                name: name.text,
                                phone: phone.text,
                                address: address.text,
                                roles: roles);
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
  name.dispose();
  phone.dispose();
  address.dispose();
}

Future<void> showPartyForm(BuildContext context, {required bool seller}) async {
  final formKey = GlobalKey<FormState>();
  final name = TextEditingController();
  final phone = TextEditingController();
  final address = TextEditingController();
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(seller ? 'إضافة بائع' : 'إضافة عميل'),
      content: Form(
        key: formKey,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextFormField(
                controller: name,
                decoration: const InputDecoration(labelText: 'الاسم'),
                validator: (v) =>
                    v == null || v.trim().isEmpty ? 'الاسم مطلوب' : null),
            const SizedBox(height: 10),
            TextFormField(
                controller: phone,
                decoration: const InputDecoration(labelText: 'رقم الهاتف'),
                keyboardType: TextInputType.phone),
            const SizedBox(height: 10),
            TextFormField(
                controller: address,
                decoration: const InputDecoration(labelText: 'العنوان')),
          ]),
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('إلغاء')),
        FilledButton(
          onPressed: () async {
            if (!formKey.currentState!.validate()) return;
            final store = AppStoreScope.of(context);
            if (seller) {
              await store.addSeller(
                  name: name.text.trim(),
                  phone: phone.text.trim(),
                  address: address.text.trim());
            } else {
              await store.addCustomer(
                  name: name.text.trim(),
                  phone: phone.text.trim(),
                  address: address.text.trim());
            }
            if (dialogContext.mounted) Navigator.pop(dialogContext);
          },
          child: const Text('حفظ'),
        ),
      ],
    ),
  );
  name.dispose();
  phone.dispose();
  address.dispose();
}

class InventoryPage extends StatelessWidget {
  const InventoryPage({super.key});
  @override
  Widget build(BuildContext context) {
    final store = AppStoreScope.of(context);
    final total = store.sellers
        .fold(0.0, (sum, seller) => sum + store.availableFor(seller.id));
    return Scaffold(
      appBar: AppBar(title: const Text('المخزون')),
      floatingActionButton: FloatingActionButton.extended(
          onPressed:
              store.sellers.isEmpty ? null : () => _showInventoryForm(context),
          icon: const Icon(Icons.add_box_outlined),
          label: const Text('إدخال كمية')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Card(
              child: ListTile(
                  leading: const Icon(Icons.inventory_2_outlined, size: 34),
                  title: const Text('الرصيد المتاح'),
                  subtitle: Text('${formatWholeDown(total)} وحدة',
                      style: Theme.of(context)
                          .textTheme
                          .headlineSmall
                          ?.copyWith(fontWeight: FontWeight.w800)))),
          const SizedBox(height: 16),
          if (store.inventory.isEmpty)
            const _EmptyState(label: 'لا توجد حركات مخزون بعد.'),
          ...store.inventory.reversed.map((entry) {
            final seller = store.sellers.firstWhere(
                (s) => s.id == entry.sellerId,
                orElse: () => Party(
                    id: '',
                    name: 'بائع محذوف',
                    phone: '',
                    address: '',
                    type: 'seller'));
            return Card(
                child: ListTile(
                    leading: const CircleAvatar(child: Icon(Icons.add)),
                    title: Text(seller.name),
                    subtitle:
                        Text(entry.note.isEmpty ? 'إدخال كمية' : entry.note),
                    trailing: Text('+${entry.quantity}')));
          }),
        ],
      ),
    );
  }

  Future<void> _showInventoryForm(BuildContext context) =>
      showInventoryEntryForm(context);
}

Future<void> showInventoryEntryForm(
  BuildContext context, {
  String? initialSellerId,
}) async {
  final store = AppStoreScope.of(context);
  final sellers = store.sellers;
  if (sellers.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('أضف بائعاً قبل إدخال كمية للمخزون')),
    );
    return;
  }
  String? sellerId = sellers.any((seller) => seller.id == initialSellerId)
      ? initialSellerId
      : sellers.first.id;
  final quantity = TextEditingController();
  final note = TextEditingController();
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: const Text('إدخال كمية'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<String>(
            initialValue: sellerId,
            items: sellers
                .map((seller) => DropdownMenuItem(
                    value: seller.id, child: Text(seller.name)))
                .toList(),
            onChanged: (value) => setState(() => sellerId = value),
            decoration: const InputDecoration(labelText: 'البائع'),
          ),
          TextField(
            controller: quantity,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'الكمية'),
          ),
          TextField(
            controller: note,
            decoration: const InputDecoration(labelText: 'ملاحظات'),
          ),
        ]),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () async {
              try {
                await store.addInventory(
                  sellerId: sellerId!,
                  quantity: double.parse(quantity.text),
                  note: note.text,
                );
                if (dialogContext.mounted) Navigator.pop(dialogContext);
              } catch (error) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(error is FormatException
                          ? error.message
                          : 'تعذر الحفظ: $error'),
                    ),
                  );
                }
              }
            },
            child: const Text('حفظ'),
          ),
        ],
      ),
    ),
  );
  quantity.dispose();
  note.dispose();
}

class SalesPage extends StatefulWidget {
  const SalesPage({super.key});
  @override
  State<SalesPage> createState() => _SalesPageState();
}

class _SalesPageState extends State<SalesPage> {
  static const _pageSize = 250;
  final _repository = RelationalRepositoryRegistry.sales;
  final _scrollController = ScrollController();
  final _rows = <SaleSearchRow>[];
  Timer? _searchDebounce;
  String _query = '';
  int _offset = 0;
  int _requestId = 0;
  bool _loading = false;
  bool _hasMore = true;
  bool _partyReloadQueued = false;

  @override
  void initState() {
    super.initState();
    SalesUpdateHub.instance.addListener(_reloadAfterSale);
    PartyUpdateHub.instance.addListener(_reloadAfterPartyUpdate);
    _loadPage(reset: true);
  }

  @override
  void dispose() {
    SalesUpdateHub.instance.removeListener(_reloadAfterSale);
    PartyUpdateHub.instance.removeListener(_reloadAfterPartyUpdate);
    _searchDebounce?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  void _reloadAfterSale() => _loadPage(reset: true);

  void _reloadAfterPartyUpdate() {
    if (_loading) {
      _partyReloadQueued = true;
      return;
    }
    _loadPage(reset: true);
  }

  Future<void> _loadPage({required bool reset}) async {
    if (_loading || (!reset && !_hasMore)) return;
    final request = ++_requestId;
    if (reset) {
      _offset = 0;
      _hasMore = true;
      if (mounted) setState(_rows.clear);
    }
    if (mounted) setState(() => _loading = true);
    try {
      final page = await _repository.searchSalesPage(
        query: _query,
        limit: _pageSize,
        offset: _offset,
      );
      if (!mounted || request != _requestId) return;
      setState(() {
        _rows.addAll(page);
        _offset += page.length;
        _hasMore = page.length == _pageSize;
      });
    } catch (error) {
      if (mounted && request == _requestId) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر تحميل المبيعات: $error')),
        );
      }
    } finally {
      if (mounted && request == _requestId) {
        setState(() => _loading = false);
        if (_partyReloadQueued) {
          _partyReloadQueued = false;
          _loadPage(reset: true);
        }
      }
    }
  }

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 300), () {
      _query = value.trim();
      _loadPage(reset: true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final store = AppStore.instance;
    return Scaffold(
      appBar: AppBar(title: const Text('المبيعات المباشرة')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => const TransactionEntryPage(initialTab: 0),
          ),
        ),
        icon: const Icon(Icons.add_shopping_cart),
        label: Text('${AppStore.instance.term('sale')} جديد'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
            child: TextField(
              onChanged: _onSearchChanged,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'بحث برقم العملية أو العميل',
              ),
            ),
          ),
          Expanded(
            child: _rows.isEmpty && _loading
                ? const Center(child: CircularProgressIndicator())
                : _rows.isEmpty
                    ? const _EmptyState(
                        label:
                            'لا توجد مبيعات. اختر الرعوي والعميل وأدخل الكمية والسعر لإنشاء أول عملية.')
                    : ListView.builder(
                        controller: _scrollController,
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 90),
                        itemCount: _rows.length + (_hasMore ? 1 : 0),
                        itemBuilder: (context, index) {
                          if (index == _rows.length) {
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (mounted) _loadPage(reset: false);
                            });
                            return const Padding(
                              padding: EdgeInsets.all(20),
                              child: Center(
                                child: SizedBox(
                                  width: 22,
                                  height: 22,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                ),
                              ),
                            );
                          }
                          final row = _rows[index];
                          return _SaleSummaryCard(
                            sale: row.sale,
                            sellerName:
                                store.findParty(row.sale.sellerId)?.name ??
                                    row.sellerName,
                            customerName:
                                store.findParty(row.sale.customerId)?.name ??
                                    row.customerName,
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) =>
                                    SaleDetailsPage(saleId: row.sale.id),
                              ),
                            ),
                            onPreviewPdf: () =>
                                _previewSalePdf(store, row.sale),
                            onPrintPdf: () => _printSalePdf(store, row.sale),
                            onSharePdf: () => _shareSalePdf(store, row.sale),
                            onShareJpg: () => _shareSaleJpg(store, row.sale),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }

  Future<void> _previewSalePdf(AppStore store, SaleRecord sale) async {
    await UnifiedPdfService.preview(
      context,
      PdfRequest(
        kind: PdfReportKind.singleSale,
        title: 'فاتورة البيع',
        store: store,
        saleId: sale.id,
        fileName: 'sale_${sale.id}.pdf',
        canChangeOrientation: false,
        canChangePageFormat: false,
      ),
    );
  }

  Future<void> _printSalePdf(AppStore store, SaleRecord sale) async {
    try {
      await UnifiedPdfService.print(PdfRequest(
        kind: PdfReportKind.singleSale,
        title: 'فاتورة البيع',
        store: store,
        saleId: sale.id,
        fileName: 'sale_${sale.id}.pdf',
      ));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذرت طباعة الفاتورة: $error')));
    }
  }

  Future<void> _shareSalePdf(AppStore store, SaleRecord sale) async {
    try {
      await UnifiedPdfService.share(PdfRequest(
        kind: PdfReportKind.singleSale,
        title: 'فاتورة البيع',
        store: store,
        saleId: sale.id,
        fileName: 'sale_${sale.id}.pdf',
      ));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذرت مشاركة الفاتورة: $error')));
    }
  }

  Future<void> _shareSaleJpg(AppStore store, SaleRecord sale) async {
    try {
      await PartyStatementExportService.shareSingleSaleJpg(store,
          saleId: sale.id);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذرت مشاركة صورة الفاتورة: $error')));
    }
  }
}

class _SalePartySearchField extends StatefulWidget {
  const _SalePartySearchField(
      {super.key,
      required this.label,
      required this.role,
      required this.parties,
      required this.selectedId,
      required this.onSelected,
      required this.onCreate,
      this.onTextChanged,
      this.resetToken = 0});
  final String label, role;
  final List<Party> parties;
  final String? selectedId;
  final ValueChanged<String> onSelected;
  final ValueChanged<String>? onTextChanged;
  final Future<void> Function(String name) onCreate;
  final int resetToken;
  @override
  State<_SalePartySearchField> createState() => _SalePartySearchFieldState();
}

class _SalePartySearchFieldState extends State<_SalePartySearchField> {
  late final TextEditingController controller;
  late final FocusNode focusNode;

  void clearText() {
    controller.value = const TextEditingValue(
      text: '',
      selection: TextSelection.collapsed(offset: 0),
    );
    if (mounted) setState(() {});
  }

  void requestFocus() {
    if (mounted) focusNode.requestFocus();
  }

  @override
  void initState() {
    super.initState();
    controller = TextEditingController(
        text: widget.parties
                .where((party) => party.id == widget.selectedId)
                .firstOrNull
                ?.name ??
            '');
    focusNode = FocusNode();
  }

  @override
  void didUpdateWidget(covariant _SalePartySearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.resetToken != widget.resetToken) {
      controller.clear();
    } else if (oldWidget.selectedId != widget.selectedId &&
        widget.selectedId != null && widget.selectedId!.isNotEmpty)
      controller.text = widget.parties
              .where((party) => party.id == widget.selectedId)
              .firstOrNull
              ?.name ??
          '';
  }

  @override
  void dispose() {
    controller.dispose();
    focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RawAutocomplete<Party>(
      textEditingController: controller,
      focusNode: focusNode,
      displayStringForOption: (party) => party.name,
      optionsBuilder: (value) {
        final query = value.text.trim().toLowerCase();
        if (query.isEmpty) return const Iterable<Party>.empty();
        return widget.parties
            .where((party) =>
                party.name.toLowerCase().contains(query) ||
                party.phone.toLowerCase().contains(query) ||
                party.id.toLowerCase().contains(query))
            .take(8);
      },
      onSelected: (party) {
        controller.text = party.name;
        widget.onSelected(party.id);
      },
      fieldViewBuilder:
          (context, textController, fieldFocusNode, onFieldSubmitted) =>
              TextField(
                  controller: textController,
                  focusNode: fieldFocusNode,
                  onChanged: (value) {
                    widget.onTextChanged?.call(value);
                    final selectedParty = widget.parties
                        .where((party) => party.id == widget.selectedId)
                        .firstOrNull;
                    if (selectedParty != null &&
                        selectedParty.name != value.trim()) {
                      widget.onSelected('');
                    }
                    setState(() {});
                  },
                  onEditingComplete: () => _handleExit(textController.text),
                  decoration: InputDecoration(
                      labelText: widget.label,
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: IconButton(
                          tooltip: 'مسح',
                          onPressed: () {
                            textController.clear();
                            widget.onSelected('');
                            setState(() {});
                          },
                          icon: const Icon(Icons.clear)))),
      optionsViewBuilder: (context, onSelected, options) => Align(
          alignment: AlignmentDirectional.topStart,
          child: Material(
              elevation: 6,
              borderRadius: BorderRadius.circular(12),
              child: ConstrainedBox(
                  constraints:
                      const BoxConstraints(maxHeight: 240, minWidth: 280),
                  child: ListView.builder(
                      padding: EdgeInsets.zero,
                      shrinkWrap: true,
                      itemCount: options.length,
                      itemBuilder: (context, index) {
                        final party = options.elementAt(index);
                        return ListTile(
                            leading: Icon(widget.role == 'seller'
                                ? Icons.storefront
                                : Icons.person),
                            title: Text(party.name),
                            subtitle: Text('${party.phone} · ${party.id}'),
                            onTap: () => onSelected(party));
                      })))));
  Future<void> _handleExit(String value) async {
    final query = value.trim();
    if (query.isEmpty ||
        widget.parties.any((party) =>
            party.name.trim().toLowerCase() == query.toLowerCase() ||
            party.id.toLowerCase() == query.toLowerCase())) return;
    final shouldCreate = await showDialog<bool>(
            context: context,
            builder: (dialogContext) => AlertDialog(
                    title: const Text('حساب غير موجود'),
                    content: Text(
                        'لا يوجد حساب مطابق لـ «$query». هل تريد إضافة هذا الحساب؟'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(dialogContext, false),
                          child: const Text('إلغاء')),
                      FilledButton(
                          onPressed: () => Navigator.pop(dialogContext, true),
                          child: const Text('نعم، إضافة'))
                    ])) ??
        false;
    if (shouldCreate && mounted) await widget.onCreate(query);
  }
}

class ReportsPage extends StatefulWidget {
  const ReportsPage({super.key});
  @override
  State<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<ReportsPage> {
  DateTime? from;
  DateTime? to;
  String? partyId;
  String? cashBoxId;
  String movementType = 'الكل';
  late final TextEditingController queryController;
  late final TextEditingController minAmountController;
  late final TextEditingController maxAmountController;
  Future<List<ReportTable>>? _reportsFuture;
  String _reportsFutureKey = '';
  bool _reportSearchScenarioRecorded = false;
  String _summaryKey = '';
  double _filteredGross = 0;
  double _filteredExpenses = 0;
  Timer? _filterDebounce;
  @override
  void initState() {
    super.initState();
    unawaited(FirebaseUsageMeter.instance.recordScenario('فتح التقارير'));
    queryController = TextEditingController();
    minAmountController = TextEditingController();
    maxAmountController = TextEditingController();
    SalesUpdateHub.instance.addListener(_onDataChanged);
    PaymentUpdateHub.instance.addListener(_onDataChanged);
  }

  void _onDataChanged() {
    if (mounted) setState(() {});
  }

  void _onTextFilterChanged() {
    final hasQuery = queryController.text.trim().isNotEmpty;
    if (hasQuery && !_reportSearchScenarioRecorded) {
      _reportSearchScenarioRecorded = true;
      unawaited(FirebaseUsageMeter.instance.recordScenario(
        'البحث داخل التقارير',
        reason: 'فلترة محلية للتقارير',
      ));
    } else if (!hasQuery) {
      _reportSearchScenarioRecorded = false;
    }
    _filterDebounce?.cancel();
    _filterDebounce = Timer(const Duration(milliseconds: 280), () {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    SalesUpdateHub.instance.removeListener(_onDataChanged);
    PaymentUpdateHub.instance.removeListener(_onDataChanged);
    _filterDebounce?.cancel();
    queryController.dispose();
    minAmountController.dispose();
    maxAmountController.dispose();
    super.dispose();
  }

  String _filterKey(ReportFilter filter) => [
        ReportCacheRevision.value,
        filter.from?.toIso8601String() ?? '',
        filter.to?.toIso8601String() ?? '',
        filter.query.trim().toLowerCase(),
        filter.partyId ?? '',
        filter.cashBoxId ?? '',
        filter.productType ?? '',
        filter.productSubtype ?? '',
        filter.movementType,
        filter.minAmount?.toString() ?? '',
        filter.maxAmount?.toString() ?? '',
      ].join('|');

  void _updateSummaryIfNeeded(AppStore store, ReportFilter filter, String key) {
    if (_summaryKey == key) return;
    _summaryKey = key;
    _filteredGross = store.sales
        .where((s) => filter.includes(s.createdAt))
        .fold(0.0, (sum, sale) => sum + sale.gross);
    _filteredExpenses = AdvancedStore.instance.expenses
        .where((e) => filter.includes(e.createdAt))
        .fold(0.0, (sum, expense) => sum + expense.amount);
  }

  @override
  Widget build(BuildContext context) {
    final store = AppStoreScope.of(context);
    final filter = ReportFilter(
        from: from,
        to: to,
        query: queryController.text,
        partyId: partyId,
        cashBoxId: cashBoxId,
        movementType: movementType,
        minAmount: double.tryParse(minAmountController.text),
        maxAmount: double.tryParse(maxAmountController.text));
    final key = _filterKey(filter);
    _updateSummaryIfNeeded(store, filter, key);
    final reportsFuture = _reportsFuture;
    if (reportsFuture == null || _reportsFutureKey != key) {
      _reportsFutureKey = key;
      _reportsFuture = ReportExportService.buildReportAsync(store, filter);
    }
    return FutureBuilder<List<ReportTable>>(
      future: _reportsFuture,
      builder: (context, snapshot) {
        final reports = snapshot.data ?? const <ReportTable>[];
        final gross = _filteredGross;
        final expenses = _filteredExpenses;
        return Scaffold(
            appBar: AppBar(title: const Text('مركز التقارير')),
            body: ListView(padding: const EdgeInsets.all(20), children: [
              Card(
                  child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ReportPeriodFilter(
                              from: from,
                              to: to,
                              onChanged: (start, end) => setState(() {
                                from = start;
                                to = end;
                              }),
                            ),
                            const SizedBox(height: 8),
                            Row(children: [
                              Expanded(
                                  child: OutlinedButton.icon(
                                      onPressed: () => _pickDate(true),
                                      icon: const Icon(Icons.date_range),
                                      label: Text(from == null
                                          ? 'من تاريخ'
                                          : '${from!.year}-${from!.month}-${from!.day}'))),
                              const SizedBox(width: 8),
                              Expanded(
                                  child: OutlinedButton.icon(
                                      onPressed: () => _pickDate(false),
                                      icon: const Icon(Icons.event),
                                      label: Text(to == null
                                          ? 'إلى تاريخ'
                                          : '${to!.year}-${to!.month}-${to!.day}')))
                            ]),
                            TextButton(
                                onPressed: () => setState(() {
                                      from = null;
                                      to = null;
                                      queryController.clear();
                                      partyId = null;
                                      cashBoxId = null;
                                      movementType = 'الكل';
                                      minAmountController.clear();
                                      maxAmountController.clear();
                                    }),
                                child: const Text('مسح كل الفلاتر')),
                            TextField(
                                controller: queryController,
                                onChanged: (_) => _onTextFilterChanged(),
                                decoration: const InputDecoration(
                                    labelText: 'بحث بالنص أو المرجع أو البيان',
                                    prefixIcon: Icon(Icons.search))),
                            const SizedBox(height: 8),
                            DropdownButtonFormField<String>(
                                initialValue: partyId,
                                decoration: const InputDecoration(
                                    labelText: 'الحساب أو الطرف'),
                                items: [
                                  const DropdownMenuItem<String>(
                                      value: null, child: Text('كل الحسابات')),
                                  ...store.parties.map((party) =>
                                      DropdownMenuItem(
                                          value: party.id,
                                          child: Text(party.name)))
                                ],
                                onChanged: (value) =>
                                    setState(() => partyId = value)),
                            const SizedBox(height: 8),
                            DropdownButtonFormField<String>(
                                initialValue: cashBoxId,
                                decoration:
                                    const InputDecoration(labelText: 'الصندوق'),
                                items: [
                                  const DropdownMenuItem<String>(
                                      value: null, child: Text('كل الصناديق')),
                                  ...store.cashBoxes.map((box) =>
                                      DropdownMenuItem(
                                          value: box.id, child: Text(box.name)))
                                ],
                                onChanged: (value) =>
                                    setState(() => cashBoxId = value)),
                            const SizedBox(height: 8),
                            DropdownButtonFormField<String>(
                                initialValue: movementType,
                                decoration: const InputDecoration(
                                    labelText: 'نوع الحركة'),
                                items: [
                                  DropdownMenuItem(
                                      value: 'الكل',
                                      child: const Text('كل الحركات')),
                                  DropdownMenuItem(
                                      value: 'بيع',
                                      child: const Text('مبيعات')),
                                  DropdownMenuItem(
                                      value: 'قبض',
                                      child: Text(
                                          AppStore.instance.term('receipt'))),
                                  DropdownMenuItem(
                                      value: 'مسلمات',
                                      child: Text(
                                          AppStore.instance.term('delivery'))),
                                  DropdownMenuItem(
                                      value: 'مصروف',
                                      child: Text(AppStore.instance
                                          .term('expensePlural'))),
                                  DropdownMenuItem(
                                      value: 'دفع', child: Text('دفع')),
                                  DropdownMenuItem(
                                      value: 'تحويل', child: Text('تحويل'))
                                ],
                                onChanged: (value) => setState(
                                    () => movementType = value ?? 'الكل')),
                            const SizedBox(height: 8),
                            Row(children: [
                              Expanded(
                                  child: TextField(
                                      controller: minAmountController,
                                      onChanged: (_) => _onTextFilterChanged(),
                                      keyboardType: TextInputType.number,
                                      decoration: const InputDecoration(
                                          labelText: 'من مبلغ'))),
                              const SizedBox(width: 8),
                              Expanded(
                                  child: TextField(
                                      controller: maxAmountController,
                                      onChanged: (_) => _onTextFilterChanged(),
                                      keyboardType: TextInputType.number,
                                      decoration: const InputDecoration(
                                          labelText: 'إلى مبلغ'))),
                            ]),
                          ]))),
              const SizedBox(height: 12),
              if (snapshot.connectionState != ConnectionState.done)
                const LinearProgressIndicator(minHeight: 3),
              if (snapshot.hasError)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'تعذر تجهيز بيانات التقارير: ${snapshot.error}',
                    style: const TextStyle(color: Colors.red),
                  ),
                ),
              Row(children: [
                Expanded(
                    child: FilledButton.icon(
                        onPressed: () => _previewPdf(filter),
                        icon: const Icon(Icons.preview),
                        label: const Text('اختيار تقرير للمعاينة'))),
                const SizedBox(width: 8),
                Expanded(
                    child: FilledButton.icon(
                        onPressed: () => _exportExcel(filter),
                        icon: const Icon(Icons.table_chart),
                        label: const Text('Excel')))
              ]),
              const SizedBox(height: 8),
              FilledButton.icon(
                  onPressed: () => _exportPdf(filter),
                  icon: const Icon(Icons.share),
                  label: const Text('مشاركة PDF')),
              const SizedBox(height: 16),
              Card(
                  child: ListTile(
                      leading:
                          const CircleAvatar(child: Icon(Icons.calendar_month)),
                      title: const Text('التقرير المالي الشهري'),
                      subtitle: const Text(
                          'المبيعات والدفعات والمصروفات والضرائب وصافي النتيجة حسب الشهر'),
                      trailing: const Icon(Icons.chevron_left),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) =>
                              const MonthlyFinancialReportPage())))),
              const SizedBox(height: 8),
              Card(
                  child: ListTile(
                      leading: const CircleAvatar(
                          child: Icon(Icons.account_balance_wallet_outlined)),
                      title: const Text('تقرير المديونيات لجميع الأطراف'),
                      subtitle: const Text(
                          'الأرصدة القائمة للعملاء والموردين والحسابات العامة حتى نهاية الشهر المختار'),
                      trailing: const Icon(Icons.chevron_left),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => const PartyDebtsReportPage())))),
              const SizedBox(height: 8),
              Card(
                  child: ListTile(
                      leading: const CircleAvatar(
                          child: Icon(Icons.account_tree_outlined)),
                      title: const Text('دفتر الأستاذ'),
                      subtitle: const Text(
                          'حركة الحساب، الرصيد السابق، المدين والدائن والرصيد الجاري مع التصفية والتصدير'),
                      trailing: const Icon(Icons.chevron_left),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => const GeneralLedgerPage())))),
              const SizedBox(height: 8),
              Card(
                  child: ListTile(
                      leading: const CircleAvatar(
                          child: Icon(Icons.fact_check_outlined)),
                      title: const Text('مطابقة الصندوق مع دفتر القيود'),
                      subtitle: const Text(
                          'فحص حركات الصناديق مقابل حساباتها في دفتر الأستاذ، وعرض الفروق دون تعديل البيانات'),
                      trailing: const Icon(Icons.chevron_left),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => const CashLedgerReconciliationPage())))),
              const SizedBox(height: 8),
              _ReportCard(
                  label: 'إجمالي المبيعات',
                  value: money(gross),
                  icon: Icons.trending_up),
              _ReportCard(
                  label: 'دخل المصلح',
                  value: money(store.brokerIncome),
                  icon: Icons.account_balance_wallet),
              _ReportCard(
                  label: 'إجمالي الضرائب',
                  value: money(store.totalTax),
                  icon: Icons.account_balance),
              _ReportCard(
                  label: 'المصروفات',
                  value: money(expenses),
                  icon: Icons.money_off),
              const SizedBox(height: 12),
              Card(
                  child: ListTile(
                      leading:
                          const CircleAvatar(child: Icon(Icons.person_search)),
                      title: const Text('كشف حساب عميل مخصص'),
                      subtitle: const Text(
                          'اختيار العميل، الفترة، نوع الحركة، الرصيد السابق، المشتريات والمدفوعات'),
                      trailing: const Icon(Icons.chevron_left),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => CurrentAccountPartyPage(
                              accountId: '', name: 'كشف حساب عميل'))))),
              const SizedBox(height: 8),
              Card(
                  child: ListTile(
                      leading: const CircleAvatar(
                          child: Icon(Icons.calendar_view_day)),
                      title: Text(
                          'البطاقات اليومية لـ${AppStore.instance.term('customerPlural')} و${AppStore.instance.term('sellerPlural')}'),
                      subtitle: const Text(
                          'بطاقة مستقلة لكل يوم مع تفاصيل الأطراف والأنواع والكميات والإجماليات'),
                      trailing: const Icon(Icons.chevron_left),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => const DailyPartyCardsPage())))),
              const SizedBox(height: 8),
              Card(
                  child: ListTile(
                      leading:
                          const CircleAvatar(child: Icon(Icons.lock_clock)),
                      title: const Text('الإقفال اليومي'),
                      subtitle: const Text(
                          'مبيعات اليوم والصناديق والضرائب والمصروفات والتوازن المحاسبي'),
                      trailing: const Icon(Icons.chevron_left),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => const DailyClosingPage())))),
              const SizedBox(height: 8),
              Text('التقارير المتاحة: ${reports.length}',
                  style: const TextStyle(fontWeight: FontWeight.w800)),
              ...reports.map((report) => Card(
                  child: ListTile(
                      leading: const Icon(Icons.description_outlined),
                      title: Text(report.title),
                      subtitle: Text(
                          '${report.rows.length} سجل · ${report.headers.length} أعمدة'),
                      trailing: const Icon(Icons.chevron_left),
                      onTap: () {
                        Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => ReportDetailPage(
                                title: report.title,
                                initialFrom: from,
                                initialTo: to)));
                      }))),
            ]));
      },
    );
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

  Future<void> _previewPdf(ReportFilter filter) async {
    final store = AppStoreScope.of(context);
    final key = _filterKey(filter);
    if (_reportsFuture == null || _reportsFutureKey != key) {
      _reportsFutureKey = key;
      _reportsFuture = ReportExportService.buildReportAsync(store, filter);
    }
    final reports = await _reportsFuture!;
    if (!mounted) return;
    final selected = await showModalBottomSheet<ReportTable>(
        context: context,
        isScrollControlled: true,
        builder: (sheetContext) => SafeArea(
                child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.all(16),
                    children: [
                  const Text('اختر تقريرًا واحدًا للمعاينة',
                      style:
                          TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
                  const SizedBox(height: 8),
                  ...reports.map((report) => Card(
                      child: ListTile(
                          leading: const Icon(Icons.picture_as_pdf_outlined),
                          title: Text(report.title),
                          subtitle: Text(
                              '${report.rows.length} سجل · ${report.headers.length} أعمدة'),
                          trailing: const Icon(Icons.chevron_left),
                          onTap: () => Navigator.pop(sheetContext, report))))
                ])));
    if (!mounted || selected == null) return;
    if (selected.rows.length > 8000) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text(
            'التقرير كبير جدًا للمعاينة الآمنة. حدد فترة أصغر أو استخدم البحث.'),
      ));
      return;
    }
    await UnifiedPdfService.preview(
      context,
      PdfRequest(
        kind: PdfReportKind.singleTable,
        title: selected.title,
        store: store,
        report: selected,
        fileName: 'market_accounting_report.pdf',
      ),
    );
  }

  Future<void> _exportPdf(ReportFilter filter) async {
    try {
      final store = AppStoreScope.of(context);
      await UnifiedPdfService.share(PdfRequest(
        kind: PdfReportKind.generalReport,
        title: 'تقرير Market Accounting',
        store: store,
        filter: filter,
        fileName: 'market_accounting_report.pdf',
      ));
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('تعذر تصدير PDF: $e')));
    }
  }

  Future<void> _exportExcel(ReportFilter filter) async {
    try {
      await ReportExportService.shareExcel(AppStoreScope.of(context), filter);
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('تعذر تصدير Excel: $e')));
    }
  }
}

class MessagingLogPage extends StatefulWidget {
  const MessagingLogPage({super.key});

  @override
  State<MessagingLogPage> createState() => _MessagingLogPageState();
}

class _MessagingLogPageState extends State<MessagingLogPage> {
  late Future<List<Map<String, dynamic>>> attempts;

  @override
  void initState() {
    super.initState();
    attempts = CustomerMessagingService.getAttempts();
  }

  void refresh() {
    setState(() => attempts = CustomerMessagingService.getAttempts());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('سجل الرسائل المرسلة'),
        actions: [
          IconButton(
            tooltip: 'مسح السجل',
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: _clearLog,
          ),
        ],
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: attempts,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final rows = snapshot.data ?? <Map<String, dynamic>>[];
          if (rows.isEmpty) {
            return const _EmptyState(label: 'لا توجد محاولات إرسال مسجلة بعد.');
          }
          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: rows.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final row = rows[index];
              final opened = row['opened'] == true ||
                  (row['opened'] == null && row['success'] == true);
              final date = DateTime.tryParse('${row['createdAt']}');
              final channel = '${row['channel'] ?? 'غير معروف'}';
              final error = '${row['error'] ?? ''}'.trim();
              return Card(
                child: ListTile(
                  leading: CircleAvatar(
                    backgroundColor: opened ? Colors.green : Colors.red,
                    child: Icon(
                        channel == 'SMS'
                            ? Icons.sms_outlined
                            : Icons.chat_outlined,
                        color: Colors.white),
                  ),
                  title: Text('$channel · ${row['phone'] ?? ''}'),
                  subtitle: Text([
                    date == null ? 'وقت غير معروف' : _formatDate(date),
                    if (opened) 'تم فتح شاشة الإنشاء فقط — لم يؤكد الإرسال',
                    if (!opened && error.isNotEmpty) 'السبب: $error',
                  ].join('\n')),
                  trailing: Text(opened ? 'تم فتح الشاشة' : 'تعذر الفتح',
                      style: TextStyle(
                          color: opened ? Colors.green : Colors.red,
                          fontWeight: FontWeight.w800)),
                ),
              );
            },
          );
        },
      ),
    );
  }

  String _formatDate(DateTime date) =>
      '${date.year}/${date.month.toString().padLeft(2, '0')}/${date.day.toString().padLeft(2, '0')} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';

  Future<void> _clearLog() async {
    final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('مسح سجل الرسائل'),
            content: const Text(
                'سيتم حذف السجل المحلي فقط، ولن يؤثر ذلك على الرسائل أو التقارير.'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('إلغاء')),
              FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: const Text('مسح')),
            ],
          ),
        ) ??
        false;
    if (!confirmed) return;
    await CustomerMessagingService.clearAttempts();
    if (mounted) refresh();
  }
}

class _GlobalAdminManagementLink extends StatelessWidget {
  const _GlobalAdminManagementLink();

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
        future: TenantAccessService().isSuperAdmin(),
        builder: (context, snapshot) {
          if (snapshot.data != true) return const SizedBox.shrink();
          return _SettingsLink(
            icon: Icons.admin_panel_settings_outlined,
            title: 'مركز إدارة المؤسسات والمستخدمين',
            subtitle: 'إنشاء المؤسسات وربط المستخدمين بحسابات Firebase الحقيقية',
            page: const AdminManagementPage(),
          );
        },
      );
}

class _GlobalFirebaseUsageDiagnosticsLink extends StatelessWidget {
  const _GlobalFirebaseUsageDiagnosticsLink();

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
        future: TenantAccessService().isSuperAdmin(),
        builder: (context, snapshot) {
          if (snapshot.data != true) return const SizedBox.shrink();
          return _SettingsLink(
            icon: Icons.query_stats_outlined,
            title: 'تشخيص استهلاك Firebase',
            subtitle: 'قياسات محلية للقراءات والكتابات والمزامنة على هذا الجهاز',
            page: const FirebaseUsageDiagnosticsPage(),
          );
        },
      );
}

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});
  @override
  Widget build(BuildContext context) {
    final store = AppStoreScope.of(context);
    return Scaffold(
        appBar: AppBar(title: const Text('الإعدادات')),
        body: ListView(padding: const EdgeInsets.all(20), children: [
          _SettingsActionCard(
              icon: Icons.percent,
              title: 'الرسوم والعملة',
              subtitle:
                  "صلحة ${store.term('seller')} ${store.feeRate}% · صلحة ${store.term('customer')} ${store.customerFeeRate}% · الضريبة ${store.taxRate}% · العملة ${store.currency}",
              onTap: () => _showSettings(context)),
          _SettingsActionCard(
              icon: Icons.tune_outlined,
              title: 'حقول فورم البيع',
              subtitle:
                  'نوع المنتج: ${store.showSaleProductType ? 'مفعّل' : 'معطّل'} · التقسيم الفرعي: ${store.showSaleProductSubtype ? 'مفعّل' : 'معطّل'}',
              onTap: () => _showSaleFormSettings(context)),
          _SettingsActionCard(
              icon: Icons.sms_outlined,
              title: 'قالب ملخص الحساب',
              subtitle:
                  'قالب ${store.messageTemplate.trim().isEmpty ? 'أساسي' : 'مخصص'} · الحبات: ${store.messageIncludeQuantity ? 'مفعّلة' : 'مخفية'} · السعر: ${store.messageIncludeUnitPrice ? 'مفعّل' : 'مخفي'} · الحد ${store.messageMaxLength} حرف',
              onTap: () => _showMessageTemplateSettings(context)),
          _SettingsLink(
              icon: Icons.palette_outlined,
              title: 'المظهر والمصطلحات',
              subtitle: 'تغيير المصطلحات والألوان والثيم البصري',
              page: const CustomizationPage()),
          _SettingsLink(
              icon: Icons.picture_as_pdf_outlined,
              title: 'قوالب التقارير والطباعة',
              subtitle: 'اختيار قالب التقارير والمعاينات والطباعة',
              page: const PdfTemplatesPage()),
          _SettingsLink(
              icon: Icons.business_outlined,
              title: 'هوية الشركة',
              subtitle: 'الشعار والترويسة وبيانات الشركة في التقارير',
              page: const CompanyProfilePage()),
          _SettingsLink(
              icon: Icons.backup_outlined,
              title: 'النسخ والاستعادة المحلية',
              subtitle: 'حفظ واستعادة بيانات التطبيق محليًا بصيغة JSON',
              page: const LocalBackupPage()),
          _SettingsLink(
              icon: Icons.cloud_outlined,
              title: 'نسخ Google Drive',
              subtitle: 'رفع واستعادة النسخ الاحتياطية من حساب Google',
              page: const GoogleDriveBackupPage()),
          _SettingsLink(
              icon: Icons.event_repeat,
              title: 'السنوات المالية والإقفال السنوي',
              subtitle: 'أرشفة السنة وفتح قاعدة جديدة بالأرصدة المرحلة',
              page: const FiscalYearPage()),
          _SettingsLink(
              icon: Icons.inventory_2_outlined,
              title: 'أرشيف السنوات المالية',
              subtitle: 'استعراض كشوف السنوات المغلقة للقراءة فقط',
              page: const FiscalArchiveViewerPage()),
          const Padding(
              padding: EdgeInsets.only(top: 14, bottom: 6),
              child: Text('الحماية والوصول',
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16))),
          const _GlobalAdminManagementLink(),
          const _GlobalFirebaseUsageDiagnosticsLink(),
          _SettingsActionCard(
              icon: Icons.security_outlined,
              title: 'حماية التطبيق',
              subtitle: 'تسجيل دخول Firebase مرة واحدة وPIN اختياري',
              onTap: () => _showPinSettings(context)),
          const Padding(
              padding: EdgeInsets.only(top: 14, bottom: 6),
              child: Text('سجلات النظام',
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16))),
          _SettingsLink(
              icon: Icons.history,
              title: 'سجل العمليات',
              subtitle: 'Audit Log للعمليات الحساسة',
              page: const AuditLogsPage()),
          _SettingsLink(
              icon: Icons.mark_email_read_outlined,
              title: 'سجل الرسائل المرسلة',
              subtitle: 'محاولات SMS وWhatsApp الأخيرة',
              page: const MessagingLogPage()),
          _SettingsActionCard(
              icon: Icons.logout,
              iconColor: Colors.red,
              title: 'تسجيل الخروج الكامل',
              subtitle:
                  'سيطلب البريد الإلكتروني وكلمة المرور عند الدخول القادم',
              onTap: () => _signOut(context)),
        ]));
  }

  Future<void> _showPinSettings(BuildContext context) async {
    final session = LocalAuthSession();
    final hasPin = await session.hasPin();
    final biometricEnabled = await session.isBiometricEnabled();
    if (!context.mounted) return;
    final action = await showModalBottomSheet<String>(
        context: context,
        builder: (sheetContext) => SafeArea(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              ListTile(
                  leading: const Icon(Icons.password),
                  title: Text(hasPin ? 'تغيير رمز PIN' : 'إنشاء رمز PIN'),
                  onTap: () => Navigator.pop(sheetContext, 'set')),
              ListTile(
                  leading: const Icon(Icons.fingerprint),
                  title: Text(biometricEnabled
                      ? 'تعطيل البصمة أو الوجه'
                      : 'تفعيل البصمة أو الوجه'),
                  onTap: () => Navigator.pop(sheetContext,
                      biometricEnabled ? 'disable_bio' : 'enable_bio')),
              if (hasPin)
                ListTile(
                    leading:
                        const Icon(Icons.delete_outline, color: Colors.red),
                    title: const Text('حذف رمز PIN'),
                    onTap: () => Navigator.pop(sheetContext, 'delete'))
            ])));
    if (action == 'delete') {
      await session.clearPin();
      if (context.mounted)
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content:
                Text('تم حذف PIN، وسيتم فتح التطبيق مباشرة بعد تسجيل الدخول')));
    } else if (action == 'set' && context.mounted) {
      await _setPin(context, session);
    } else if (action == 'disable_bio') {
      await session.setBiometricEnabled(false);
      if (context.mounted)
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('تم تعطيل المصادقة البيومترية')));
    } else if (action == 'enable_bio' && context.mounted) {
      final available = await session.isBiometricAvailable();
      if (!context.mounted) return;
      if (!available) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'الجهاز لا يدعم البصمة أو الوجه أو لم يتم إعدادها في النظام')));
        return;
      }
      final verified = await session.authenticate();
      if (!context.mounted) return;
      if (verified) {
        await session.setBiometricEnabled(true);
        if (context.mounted)
          ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('تم تفعيل المصادقة البيومترية')));
      }
    }
  }

  Future<void> _setPin(BuildContext context, LocalAuthSession session) async {
    final pin = TextEditingController();
    final confirm = TextEditingController();
    await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
                title: const Text('إعداد رمز PIN'),
                content: Column(mainAxisSize: MainAxisSize.min, children: [
                  TextField(
                      controller: pin,
                      obscureText: true,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      decoration: const InputDecoration(
                          labelText: 'PIN من 4 إلى 6 أرقام')),
                  TextField(
                      controller: confirm,
                      obscureText: true,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      decoration: const InputDecoration(labelText: 'تأكيد PIN'))
                ]),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dialogContext),
                      child: const Text('إلغاء')),
                  FilledButton(
                      onPressed: () async {
                        if (pin.text != confirm.text) {
                          ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                  content: Text('رمزا PIN غير متطابقين')));
                          return;
                        }
                        try {
                          await session.savePin(pin.text);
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
    pin.dispose();
    confirm.dispose();
  }

  Future<void> _signOut(BuildContext context) async {
    final yes = await showDialog<bool>(
            context: context,
            builder: (dialogContext) => AlertDialog(
                    title: const Text('تسجيل الخروج'),
                    content: const Text(
                        'سيتم إنهاء جلسة Firebase وحذف الوصول السريع من هذا الجهاز. هل تريد المتابعة؟'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(dialogContext, false),
                          child: const Text('إلغاء')),
                      FilledButton(
                          onPressed: () => Navigator.pop(dialogContext, true),
                          child: const Text('تسجيل الخروج'))
                    ])) ??
        false;
    if (!yes || !context.mounted) return;
    await SyncRuntime.instance.dispose();
    await TenantContext().clear();
    await FirebaseAuthService().signOut();
    if (!context.mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(
            builder: (_) =>
                LoginPage(firebaseReady: true, onToggleTheme: () {})),
        (_) => false);
  }

  Future<void> _showSaleFormSettings(BuildContext context) async {
    final store = AppStoreScope.of(context);
    var showProductType = store.showSaleProductType;
    var showProductSubtype = store.showSaleProductSubtype;
    await showDialog<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
            builder: (dialogContext, setDialogState) => AlertDialog(
                  title: const Text('حقول فورم البيع الجديد'),
                  content: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'اختر الحقول التي تريد ظهورها داخل نموذج بيع جديد. إخفاء الحقل لا يحذف بيانات المبيعات السابقة.',
                        textAlign: TextAlign.right,
                      ),
                      const SizedBox(height: 12),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('إظهار قائمة نوع المنتج'),
                        subtitle: const Text('إظهار أو إخفاء حقل نوع المنتج'),
                        value: showProductType,
                        onChanged: (value) =>
                            setDialogState(() => showProductType = value),
                      ),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('إظهار قائمة التقسيم الفرعي'),
                        subtitle:
                            const Text('إظهار أو إخفاء حقل التقسيم الفرعي'),
                        value: showProductSubtype,
                        onChanged: (value) =>
                            setDialogState(() => showProductSubtype = value),
                      ),
                    ],
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialogContext),
                      child: const Text('إلغاء'),
                    ),
                    FilledButton(
                      onPressed: () async {
                        try {
                          await store.updateSettings(
                            newFeeRate: store.feeRate,
                            newCustomerFeeRate: store.customerFeeRate,
                            newTaxRate: store.taxRate,
                            newCurrency: store.currency,
                            showSaleProductType: showProductType,
                            showSaleProductSubtype: showProductSubtype,
                          );
                          if (dialogContext.mounted) {
                            Navigator.pop(dialogContext);
                          }
                        } catch (error) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                  content: Text(
                                      'تعذر حفظ إعدادات فورم البيع: $error')),
                            );
                          }
                        }
                      },
                      child: const Text('حفظ'),
                    ),
                  ],
                )));
  }

  Future<void> _showMessageTemplateSettings(BuildContext context) async {
    final store = AppStoreScope.of(context);
    var includeQuantity = store.messageIncludeQuantity;
    var includeUnitPrice = store.messageIncludeUnitPrice;
    final maxLengthController =
        TextEditingController(text: store.messageMaxLength.toString());
    final smsMaxLengthController =
        TextEditingController(text: store.messageSmsMaxLength.toString());
    final templateController = TextEditingController(
        text: store.messageTemplate.trim().isEmpty
            ? customerSummaryDefaultTemplate
            : store.messageTemplate);
    final smsTemplateController = TextEditingController(
        text: store.messageSmsTemplate.trim().isEmpty
            ? customerSummarySmsTemplate
            : store.messageSmsTemplate);
    TextEditingController activeTemplateController = templateController;
    var activeChannel = 'WhatsApp';
    final previewParties = store.parties
        .where((party) => party.active && party.phone.trim().isNotEmpty)
        .toList();
    Party? previewParty = previewParties.firstOrNull;
    const fields = <Map<String, String>>[
      {
        'label': 'اسم العميل أو الطرف',
        'note': 'يعرض اسم الشخص الذي سيستلم الرسالة، حتى يعرف أن الملخص يخصه.',
        'token': '{{customerName}}'
      },
      {
        'label': 'الفترة الزمنية',
        'note':
            'يعرض الأيام أو المدة التي يغطيها التقرير، لتجنب الخلط بين الفترات.',
        'token': '{{dateLabel}}'
      },
      {
        'label': 'إجمالي المبيعات أو المشتريات',
        'note': 'يعرض قيمة العمليات خلال الفترة، وهو أساس معرفة إجمالي الحساب.',
        'token': '{{purchases}}'
      },
      {
        'label': 'إجمالي المدفوعات',
        'note':
            'يعرض ما تم دفعه أو تسليمه خلال الفترة حتى يعرف الطرف ما سددَه.',
        'token': '{{paid}}'
      },
      {
        'label': 'الرصيد السابق',
        'note':
            'يعرض المبلغ المتبقي قبل بداية الفترة، لربط التقرير بالحساب السابق.',
        'token': '{{previousBalance}}'
      },
      {
        'label': 'الرصيد النهائي',
        'note':
            'يعرض النتيجة بعد إضافة العمليات وطرح المدفوعات، وهو أهم رقم في الملخص.',
        'token': '{{balance}}'
      },
      {
        'label': 'حالة الحساب',
        'note':
            'يوضح بصورة مباشرة هل على الطرف مبلغ، أم له مبلغ، أم أن الحساب متوازن.',
        'token': '{{status}}'
      },
      {
        'label': 'إجمالي الكمية',
        'note':
            'يعرض مجموع عدد الحبات أو الوحدات، ويُستخدم عندما يحتاج الطرف لمعرفة الكمية.',
        'token': '{{totalQuantity}}'
      },
      {
        'label': 'سعر الوحدة',
        'note':
            'يعرض سعر الوحدة في العمليات، أو يوضح أن الأسعار متعددة عند اختلافها.',
        'token': '{{unitPrice}}'
      },
      {
        'label': 'اسم العملة',
        'note':
            'يضيف رمز العملة بجانب المبالغ حتى لا يحدث التباس في قيمة الحساب.',
        'token': '{{currency}}'
      },
      {
        'label': 'تفاصيل المنتجات والكميات',
        'note': 'يعرض كل منتج مع الكمية والسعر عند تفعيل الخيارات الخاصة بها.',
        'token': '{{itemDetails}}'
      },
      {
        'label': 'تفاصيل الدفعات',
        'note':
            'يعرض تواريخ الدفعات وقيمها، ليسهل مراجعة ما تم دفعه خلال الفترة.',
        'token': '{{paymentDetails}}'
      },
    ];
    await showDialog<void>(
        context: context,
        builder: (dialogContext) =>
            StatefulBuilder(builder: (dialogContext, setDialogState) {
              void selectChannel(String channel) {
                setDialogState(() {
                  activeChannel = channel;
                  activeTemplateController = channel == 'SMS'
                      ? smsTemplateController
                      : templateController;
                });
              }

              CustomerMessageSummary? buildPreview() {
                final party = previewParty;
                if (party == null) return null;
                final maxLength = int.tryParse((activeChannel == 'SMS'
                        ? smsMaxLengthController
                        : maxLengthController)
                    .text
                    .trim());
                return CustomerMessagingService.buildSummary(
                  store: store,
                  party: party,
                  from: DateTime.now(),
                  to: DateTime.now(),
                  channel: activeChannel,
                  templateOverride: activeChannel == 'SMS'
                      ? smsTemplateController.text
                      : templateController.text,
                  maxLengthOverride: maxLength,
                  includeQuantityOverride: includeQuantity,
                  includeUnitPriceOverride: includeUnitPrice,
                );
              }

              String buildTemplatePreset(
                  {required bool sms, required String mode}) {
                final seller = store.term('seller');
                final customer = store.term('customer');
                final salePlural = store.term('salePlural');
                final receiptPlural = store.term('receiptPlural');
                final lines = <String>[
                  'ملخص حساب $customer',
                  'اسم الطرف: {{customerName}}',
                  'الفترة: {{dateLabel}}',
                  if (mode != 'short')
                    'الرصيد السابق: {{previousBalance}} {{currency}}',
                  '$salePlural: {{purchases}} {{currency}}',
                  "${store.term('receipt')}: {{paid}} {{currency}}",
                  'الرصيد النهائي: {{balance}} {{currency}}',
                  'حالة الرصيد: {{status}}',
                  if (mode == 'detailed') '{{itemDetails}}',
                  if (mode == 'detailed') '$receiptPlural:',
                  if (mode == 'detailed') '{{paymentDetails}}',
                  if (!sms) 'تم إعداد الملخص من النظام.',
                ];
                return lines.join('\n');
              }

              void insertToken(String token) {
                final value = activeTemplateController.value;
                final selection = value.selection;
                final start = selection.start < 0
                    ? value.text.length
                    : selection.start.clamp(0, value.text.length).toInt();
                final end = selection.end < 0
                    ? start
                    : selection.end.clamp(start, value.text.length).toInt();
                final text = value.text.replaceRange(start, end, token);
                activeTemplateController.value = TextEditingValue(
                    text: text,
                    selection:
                        TextSelection.collapsed(offset: start + token.length));
                setDialogState(() {});
              }

              final preview = buildPreview();
              return AlertDialog(
                title: const Text('قالب ملخص الحساب'),
                content: SizedBox(
                  width: double.maxFinite,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'عدّل النص بسهولة: اختر القناة، ثم اضغط على أي حقل لإدراجه تلقائيًا في مكان المؤشر. لا تحتاج إلى كتابة الرموز البرمجية يدويًا.',
                          textAlign: TextAlign.right,
                        ),
                        const SizedBox(height: 10),
                        const Text('1) اختر القالب الذي تريد تعديله',
                            style: TextStyle(fontWeight: FontWeight.w800)),
                        const SizedBox(height: 6),
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Wrap(
                            spacing: 8,
                            children: [
                              ChoiceChip(
                                label: const Text('WhatsApp طويل'),
                                selected: activeChannel == 'WhatsApp',
                                onSelected: (_) => selectChannel('WhatsApp'),
                              ),
                              ChoiceChip(
                                label: const Text('SMS مختصر'),
                                selected: activeChannel == 'SMS',
                                onSelected: (_) => selectChannel('SMS'),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const Text('مساعد بناء الملخص',
                                    style:
                                        TextStyle(fontWeight: FontWeight.w900)),
                                const SizedBox(height: 4),
                                const Text(
                                    'اختر شكلًا جاهزًا ثم عدّل النص أو أضف الحقول المطلوبة. لا تحتاج لمعرفة أي رموز تقنية.'),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: [
                                    OutlinedButton.icon(
                                      icon: const Icon(Icons.short_text),
                                      label: const Text('مختصر'),
                                      onPressed: () => setDialogState(() {
                                        activeTemplateController.text =
                                            buildTemplatePreset(
                                                sms: activeChannel == 'SMS',
                                                mode: 'short');
                                      }),
                                    ),
                                    OutlinedButton.icon(
                                      icon: const Icon(
                                          Icons.view_agenda_outlined),
                                      label: const Text('متوازن'),
                                      onPressed: () => setDialogState(() {
                                        activeTemplateController.text =
                                            buildTemplatePreset(
                                                sms: activeChannel == 'SMS',
                                                mode: 'balanced');
                                      }),
                                    ),
                                    OutlinedButton.icon(
                                      icon: const Icon(Icons.notes_outlined),
                                      label: const Text('تفصيلي'),
                                      onPressed: () => setDialogState(() {
                                        activeTemplateController.text =
                                            buildTemplatePreset(
                                                sms: activeChannel == 'SMS',
                                                mode: 'detailed');
                                      }),
                                    ),
                                    OutlinedButton.icon(
                                      icon: const Icon(Icons.add),
                                      label: const Text('إضافة سطر'),
                                      onPressed: () => setDialogState(() {
                                        final c = activeTemplateController;
                                        c.text = c.text.trimRight() + '\n';
                                        c.selection = TextSelection.collapsed(
                                            offset: c.text.length);
                                      }),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        if (activeChannel == 'WhatsApp') ...[
                          const Text('قالب WhatsApp الطويل',
                              style: TextStyle(fontWeight: FontWeight.w800)),
                          const SizedBox(height: 6),
                          TextField(
                            controller: templateController,
                            minLines: 7,
                            maxLines: 12,
                            textDirection: TextDirection.rtl,
                            textAlign: TextAlign.right,
                            onTap: () => selectChannel('WhatsApp'),
                            onChanged: (_) => setDialogState(() {}),
                            decoration: const InputDecoration(
                              labelText: 'نص رسالة WhatsApp',
                              hintText: 'اكتب الرسالة الطويلة هنا...',
                              alignLabelWithHint: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 6),
                          TextField(
                            controller: maxLengthController,
                            keyboardType: TextInputType.number,
                            onChanged: (_) => setDialogState(() {}),
                            decoration: const InputDecoration(
                              labelText: 'الحد الأقصى لرسالة WhatsApp',
                              suffixText: 'حرف',
                              helperText: 'من 300 إلى 5000 حرف',
                            ),
                          ),
                        ] else ...[
                          const Text('قالب SMS المختصر',
                              style: TextStyle(fontWeight: FontWeight.w800)),
                          const SizedBox(height: 6),
                          TextField(
                            controller: smsTemplateController,
                            minLines: 4,
                            maxLines: 8,
                            textDirection: TextDirection.rtl,
                            textAlign: TextAlign.right,
                            onTap: () => selectChannel('SMS'),
                            onChanged: (_) => setDialogState(() {}),
                            decoration: const InputDecoration(
                              labelText: 'نص رسالة SMS',
                              hintText: 'اكتب الرسالة المختصرة هنا...',
                              alignLabelWithHint: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 6),
                          TextField(
                            controller: smsMaxLengthController,
                            keyboardType: TextInputType.number,
                            onChanged: (_) => setDialogState(() {}),
                            decoration: const InputDecoration(
                              labelText: 'الحد الأقصى لرسالة SMS',
                              suffixText: 'حرف',
                              helperText: 'من 70 إلى 1000 حرف',
                            ),
                          ),
                        ],
                        const SizedBox(height: 8),
                        const Text('إعادة القالب الجاهز للقناة المحددة',
                            style: TextStyle(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 8,
                          children: [
                            OutlinedButton.icon(
                              onPressed: () => setDialogState(() {
                                templateController.text =
                                    customerSummaryDefaultTemplate;
                              }),
                              icon: const Icon(Icons.restore),
                              label: const Text('إعادة WhatsApp'),
                            ),
                            OutlinedButton.icon(
                              onPressed: () => setDialogState(() {
                                smsTemplateController.text =
                                    customerSummarySmsTemplate;
                              }),
                              icon: const Icon(Icons.restore),
                              label: const Text('إعادة SMS'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        const Text(
                            '2) اختر البيانات التي تريد ظهورها في التقرير',
                            style: TextStyle(fontWeight: FontWeight.w800)),
                        const SizedBox(height: 4),
                        const Text(
                          'كل بطاقة تشرح وظيفة البيان وسبب إضافته. اضغط زر الإضافة لوضعه تلقائيًا داخل القالب، ولا تحتاج إلى معرفة أي رموز تقنية.',
                          textAlign: TextAlign.right,
                        ),
                        const SizedBox(height: 6),
                        Card(
                          margin: EdgeInsets.zero,
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: fields
                                  .map((field) => Tooltip(
                                        message: field['note']!,
                                        child: OutlinedButton.icon(
                                          onPressed: () =>
                                              insertToken(field['token']!),
                                          icon: const Icon(Icons.add, size: 17),
                                          label: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(field['label']!),
                                              Text(
                                                field['token']!,
                                                style: const TextStyle(
                                                    fontSize: 10,
                                                    fontFamily: 'monospace'),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ))
                                  .toList(),
                            ),
                          ),
                        ),
                        if (previewParties.isNotEmpty) ...[
                          DropdownButtonFormField<String>(
                            value: previewParty?.id,
                            decoration: const InputDecoration(
                              labelText: '3) اختر عميلًا حقيقيًا للمعاينة',
                              border: OutlineInputBorder(),
                            ),
                            items: previewParties
                                .map((party) => DropdownMenuItem<String>(
                                      value: party.id,
                                      child: Text(party.name),
                                    ))
                                .toList(),
                            onChanged: (id) => setDialogState(() {
                              previewParty = previewParties
                                  .where((party) => party.id == id)
                                  .firstOrNull;
                            }),
                          ),
                          const SizedBox(height: 8),
                          Card(
                            color: Theme.of(context)
                                .colorScheme
                                .surfaceContainerHighest,
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  const Text('المعاينة الفورية',
                                      style: TextStyle(
                                          fontWeight: FontWeight.w800)),
                                  const SizedBox(height: 6),
                                  Text(
                                    preview?.message ??
                                        'لا توجد بيانات للمعاينة.',
                                    textDirection: TextDirection.rtl,
                                    textAlign: TextAlign.right,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                        ],
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('إظهار تفاصيل عدد الحبات'),
                          subtitle: const Text(
                              'يُستخدم عند إدراج حقل تفاصيل المنتجات'),
                          value: includeQuantity,
                          onChanged: (value) =>
                              setDialogState(() => includeQuantity = value),
                        ),
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('إظهار تفاصيل سعر الوحدة'),
                          subtitle: const Text(
                              'يُستخدم عند إدراج حقل تفاصيل المنتجات'),
                          value: includeUnitPrice,
                          onChanged: (value) =>
                              setDialogState(() => includeUnitPrice = value),
                        ),
                      ],
                    ),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(dialogContext),
                    child: const Text('إلغاء'),
                  ),
                  FilledButton(
                    onPressed: () async {
                      final parsed =
                          int.tryParse(maxLengthController.text.trim());
                      final parsedSms =
                          int.tryParse(smsMaxLengthController.text.trim());
                      if (parsed == null || parsed < 300 || parsed > 5000) {
                        ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                                content: Text(
                                    'أدخل طول WhatsApp بين 300 و5000 حرف')));
                        return;
                      }
                      if (parsedSms == null ||
                          parsedSms < 70 ||
                          parsedSms > 1000) {
                        ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                                content:
                                    Text('أدخل طول SMS بين 70 و1000 حرف')));
                        return;
                      }
                      if (templateController.text.trim().isEmpty ||
                          smsTemplateController.text.trim().isEmpty) {
                        ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                                content:
                                    Text('اكتب قالب WhatsApp وSMS أولًا')));
                        return;
                      }
                      try {
                        await store.updateSettings(
                          newFeeRate: store.feeRate,
                          newCustomerFeeRate: store.customerFeeRate,
                          newTaxRate: store.taxRate,
                          newCurrency: store.currency,
                          messageIncludeQuantity: includeQuantity,
                          messageIncludeUnitPrice: includeUnitPrice,
                          messageMaxLength: parsed,
                          messageTemplate: templateController.text.trim(),
                          messageSmsMaxLength: parsedSms,
                          messageSmsTemplate: smsTemplateController.text.trim(),
                        );
                        if (dialogContext.mounted) {
                          Navigator.pop(dialogContext);
                        }
                      } catch (error) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                              content:
                                  Text('تعذر حفظ قالب ملخص الحساب: $error')));
                        }
                      }
                    },
                    child: const Text('حفظ'),
                  ),
                ],
              );
            }));
    maxLengthController.dispose();
    smsMaxLengthController.dispose();
    templateController.dispose();
    smsTemplateController.dispose();
  }

  Future<void> _showSettings(BuildContext context) async {
    final store = AppStoreScope.of(context);
    final fee = TextEditingController(text: store.feeRate.toString());
    final buyerFee =
        TextEditingController(text: store.customerFeeRate.toString());
    final tax = TextEditingController(text: store.taxRate.toString());
    final currency = TextEditingController(text: store.currency);
    await showDialog<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
            builder: (dialogContext, setDialogState) => AlertDialog(
                    title: const Text('إعدادات الرسوم والضرائب والعملة'),
                    content: SingleChildScrollView(
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                      TextField(
                          controller: fee,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                              labelText: 'صلحة الرعوي %')),
                      TextField(
                          controller: buyerFee,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                              labelText: 'صلحة العميل %')),
                      TextField(
                          controller: tax,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                              labelText: 'الضريبة الافتراضية %')),
                      TextField(
                          controller: currency,
                          decoration: const InputDecoration(
                              labelText: 'رمز أو اسم العملة',
                              hintText: 'ر.س، \$, ريال يمني')),
                      const Divider(height: 24),
                    ])),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(dialogContext),
                          child: const Text('إلغاء')),
                      FilledButton(
                          onPressed: () async {
                            try {
                              await store.updateSettings(
                                newFeeRate: double.parse(fee.text),
                                newCustomerFeeRate: double.parse(buyerFee.text),
                                newTaxRate: double.parse(tax.text),
                                newCurrency: currency.text,
                              );
                              if (dialogContext.mounted)
                                Navigator.pop(dialogContext);
                            } catch (e) {
                              if (context.mounted)
                                ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                        content: Text(e is FormatException
                                            ? e.message
                                            : 'تعذر الحفظ')));
                            }
                          },
                          child: const Text('حفظ'))
                    ])));
    fee.dispose();
    buyerFee.dispose();
    tax.dispose();
    currency.dispose();
  }
}

class LocalBackupPage extends StatefulWidget {
  const LocalBackupPage({super.key});

  @override
  State<LocalBackupPage> createState() => _LocalBackupPageState();
}

class _LocalBackupPageState extends State<LocalBackupPage> {
  bool _restoring = false;
  double _restoreProgress = 0;
  String _restoreMessage = 'جاهز للاستعادة';
  final List<String> _restoreDiagnostics = <String>[];

  void _recordDiagnostic(String message) {
    if (!mounted) return;
    final stamp = DateTime.now().toIso8601String().substring(11, 19);
    setState(() {
      _restoreDiagnostics.add('[$stamp] $message');
      if (_restoreDiagnostics.length > 80) {
        _restoreDiagnostics.removeRange(0, _restoreDiagnostics.length - 80);
      }
    });
  }

  Future<void> _showRestoreDiagnostics() async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('تشخيص آخر استعادة'),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: SelectableText(_restoreDiagnostics.isEmpty
                ? 'لا يوجد سجل استعادة حتى الآن.'
                : _restoreDiagnostics.join('\n')),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('إغلاق'),
          ),
        ],
      ),
    );
  }

  Future<void> _backup(BuildContext context) async {
    final path = await LocalBackupService.exportBackup();
    if (!context.mounted || path == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تم حفظ النسخة الاحتياطية في: $path')));
  }

  Future<void> _restore(BuildContext context) async {
    final confirmed = await showDialog<bool>(
            context: context,
            builder: (dialogContext) => AlertDialog(
                    title: const Text('استعادة البيانات'),
                    content: const Text(
                        'سيتم استبدال البيانات المحلية الحالية بالبيانات الموجودة في ملف JSON. يُنصح بأخذ نسخة احتياطية أولًا.'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(dialogContext, false),
                          child: const Text('إلغاء')),
                      FilledButton(
                          onPressed: () => Navigator.pop(dialogContext, true),
                          child: const Text('اختيار الملف'))
                    ])) ??
        false;
    if (!confirmed || !context.mounted) return;
    setState(() {
      _restoring = true;
      _restoreProgress = 0;
      _restoreMessage = 'بدء الاستعادة';
      _restoreDiagnostics.clear();
    });
    _recordDiagnostic('بدء محاولة الاستعادة');
    final result = await LocalBackupService.importBackup(
      onProgress: (progress, message) {
        _recordDiagnostic('$message (${formatWholeDown(progress * 100)}%)');
        if (!mounted) return;
        setState(() {
          _restoreProgress = progress;
          _restoreMessage = message;
        });
      },
    );
    if (!context.mounted || result.cancelled) {
      _recordDiagnostic('ألغى المستخدم اختيار الملف');
      if (mounted) setState(() => _restoring = false);
      return;
    }
    _recordDiagnostic(result.ok
        ? 'نجحت الاستعادة: ${result.count} عنصرًا'
        : 'فشلت الاستعادة: ${result.message ?? 'سبب غير محدد'}');
    if (result.ok) {
      if (mounted) {
        setState(() {
          _restoreProgress = 0.90;
          _restoreMessage = 'تحديث بيانات الحسابات والحركات';
        });
      }
      await LedgerStore.instance.reloadFromStorage();
      await AdvancedStore.instance.reloadFromStorage();
      await AppStore.instance.reloadFromStorage();
      if (mounted) {
        setState(() {
          _restoreProgress = 1;
          _restoreMessage = 'اكتملت الاستعادة بنجاح';
        });
      }
    }
    if (!context.mounted) return;
    final restoreMessage = result.ok
        ? 'اكتملت الاستعادة بنجاح'
        : (result.message ?? 'تعذرت الاستعادة');
    if (mounted) setState(() => _restoring = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(result.ok
            ? 'تمت استعادة ${result.count} عنصرًا وتحديث جميع الشاشات.'
            : restoreMessage)));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('النسخ والاستعادة المحلية')),
      body: ListView(padding: const EdgeInsets.all(18), children: [
        Card(
            child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Icon(Icons.shield_outlined, size: 48),
                      const SizedBox(height: 12),
                      const Text('نسخة محلية آمنة',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontSize: 20, fontWeight: FontWeight.w900)),
                      const SizedBox(height: 8),
                      const Text(
                          'يتم حفظ الحسابات والمبيعات والدفعات والصناديق والقيود والإعدادات في ملف JSON يمكنك الاحتفاظ به خارج الهاتف.',
                          textAlign: TextAlign.center),
                      const SizedBox(height: 18),
                      FilledButton.icon(
                          onPressed: () => _backup(context),
                          icon: const Icon(Icons.download),
                          label: const Text('إنشاء نسخة احتياطية JSON')),
                      const SizedBox(height: 10),
                      if (!_restoring)
                        OutlinedButton.icon(
                          onPressed: _restoreDiagnostics.isEmpty
                              ? null
                              : _showRestoreDiagnostics,
                          icon: const Icon(Icons.bug_report_outlined),
                          label: const Text('عرض تشخيص آخر استعادة'),
                        ),
                      if (_restoring) ...[
                        const SizedBox(height: 16),
                        Card(
                          color: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHighest,
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    const Text('جاري استعادة البيانات',
                                        style: TextStyle(
                                            fontWeight: FontWeight.w800)),
                                    Text(
                                        '${formatWholeDown(_restoreProgress * 100)}%',
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w900)),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                LinearProgressIndicator(
                                    value: _restoreProgress),
                                const SizedBox(height: 8),
                                Text(_restoreMessage,
                                    textAlign: TextAlign.center),
                                const SizedBox(height: 6),
                                const Text(
                                    'لا تغلق التطبيق ولا تضغط زر الاستعادة مرة أخرى',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(fontSize: 12)),
                              ],
                            ),
                          ),
                        ),
                      ] else
                        OutlinedButton.icon(
                            onPressed: () => _restore(context),
                            icon: const Icon(Icons.restore),
                            label: const Text('استعادة من ملف JSON'))
                    ]))),
        const SizedBox(height: 12),
        const Card(
            child: Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                    'بعد الاستعادة يتم تحديث الحسابات والقيود والمصروفات والشاشات تلقائيًا. يُنصح بإعادة فتح التطبيق فقط عند استعادة ملف كبير أو إذا طلب النظام ذلك.')))
      ]));
}

class CompanyProfilePage extends StatefulWidget {
  const CompanyProfilePage({super.key});
  @override
  State<CompanyProfilePage> createState() => _CompanyProfilePageState();
}

class _CompanyProfilePageState extends State<CompanyProfilePage> {
  late final TextEditingController nameController;
  late final TextEditingController subtitleController;
  late final TextEditingController phoneController;
  late final TextEditingController addressController;
  late final TextEditingController emailController;
  late final TextEditingController taxController;
  String logoBase64 = AppStore.instance.companyLogoBase64;
  Uint8List? get logoBytes {
    try {
      return logoBase64.isEmpty
          ? null
          : Uint8List.fromList(base64Decode(logoBase64));
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    final store = AppStore.instance;
    nameController = TextEditingController(text: store.companyName);
    subtitleController = TextEditingController(text: store.companySubtitle);
    phoneController = TextEditingController(text: store.companyPhone);
    addressController = TextEditingController(text: store.companyAddress);
    emailController = TextEditingController(text: store.companyEmail);
    taxController = TextEditingController(text: store.companyTaxNumber);
  }

  @override
  void dispose() {
    nameController.dispose();
    subtitleController.dispose();
    phoneController.dispose();
    addressController.dispose();
    emailController.dispose();
    taxController.dispose();
    super.dispose();
  }

  Future<void> _pickLogo() async {
    try {
      final result = await FilePicker.platform
          .pickFiles(type: FileType.image, withData: true);
      final picked = result?.files.single;
      if (picked == null || !mounted) return;
      // بعض إصدارات Android لا تعيد bytes مع Scoped Storage، لذلك نستخدم
      // المسار كخطة بديلة بدل إنهاء الشاشة أو حفظ شعار فارغ.
      Uint8List? bytes = picked.bytes;
      if ((bytes == null || bytes.isEmpty) &&
          picked.path != null &&
          picked.path!.trim().isNotEmpty) {
        bytes = await File(picked.path!).readAsBytes();
      }
      if (bytes == null || bytes.isEmpty || !mounted) return;
      if (bytes.length > 8 * 1024 * 1024) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('حجم الشعار الأصلي يجب ألا يتجاوز 8 ميجابايت')));
        return;
      }
      final decoded = img.decodeImage(bytes);
      if (decoded == null) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('تعذر قراءة صورة الشعار')));
        return;
      }
      final largestSide = decoded.width > decoded.height
          ? decoded.width
          : decoded.height;
      final resized = largestSide > 640
          ? img.copyResize(decoded,
              width: (decoded.width * 640 / largestSide).round(),
              height: (decoded.height * 640 / largestSide).round())
          : decoded;
      // JPG أصغر كثيرًا من PNG في SharedPreferences، مع خفض الجودة تدريجيًا
      // حتى لا يفشل حفظ الإعدادات بسبب حد حجم القيمة.
      Uint8List optimized = Uint8List.fromList(img.encodeJpg(resized, quality: 82));
      if (optimized.length > 768 * 1024) {
        optimized = Uint8List.fromList(img.encodeJpg(resized, quality: 65));
      }
      if (optimized.length > 1024 * 1024) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('تعذر ضغط الشعار إلى حجم مناسب')));
        return;
      }
      if (mounted) setState(() => logoBase64 = base64Encode(optimized));
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('تعذر إضافة الشعار. اختر صورة PNG أو JPG صالحة')));
    }
  }

  Future<void> _save() async {
    try {
      await AppStore.instance.updateCompanyProfile(
          newCompanyName: nameController.text,
          newCompanySubtitle: subtitleController.text,
          newCompanyPhone: phoneController.text,
          newCompanyAddress: addressController.text,
          newCompanyEmail: emailController.text,
          newCompanyTaxNumber: taxController.text,
          newCompanyLogoBase64: logoBase64);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
              'تم الحفظ بنجاح: ستظهر بيانات الشركة في التقارير والفواتير')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: Colors.red.shade700,
          content: Text('فشل الحفظ: $error')));
    }
  }

  InputDecoration _decoration(String label, IconData icon, {String? hint}) =>
      InputDecoration(labelText: label, hintText: hint, prefixIcon: Icon(icon));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
        appBar: AppBar(title: const Text('هوية الشركة')),
        body: ListView(padding: const EdgeInsets.all(18), children: [
          Card(
              child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text('هوية الشركة',
                            style: TextStyle(
                                fontSize: 18, fontWeight: FontWeight.w900)),
                        const SizedBox(height: 12),
                        Center(
                            child: Stack(children: [
                          CircleAvatar(
                              radius: 48,
                              backgroundColor: Theme.of(context)
                                  .colorScheme
                                  .primaryContainer,
                              backgroundImage: logoBytes == null
                                  ? null
                                  : MemoryImage(logoBytes!),
                              child: logoBase64.isEmpty
                                  ? const Icon(Icons.business, size: 42)
                                  : null),
                          Positioned(
                              bottom: 0,
                              right: 0,
                              child: IconButton.filled(
                                  onPressed: _pickLogo,
                                  icon: const Icon(Icons.photo_camera)))
                        ])),
                        const SizedBox(height: 8),
                        Center(
                            child: TextButton.icon(
                                onPressed: _pickLogo,
                                icon: const Icon(Icons.upload_file),
                                label: Text(logoBase64.isEmpty
                                    ? 'رفع شعار الشركة'
                                    : 'تغيير الشعار'))),
                        if (logoBase64.isNotEmpty)
                          Center(
                              child: TextButton.icon(
                                  onPressed: () =>
                                      setState(() => logoBase64 = ''),
                                  icon: const Icon(Icons.delete_outline,
                                      color: Colors.red),
                                  label: const Text('حذف الشعار'))),
                        TextField(
                            controller: nameController,
                            decoration:
                                _decoration('اسم الشركة', Icons.business)),
                        TextField(
                            controller: subtitleController,
                            decoration: _decoration(
                                'الاسم التجاري أو الوصف المختصر',
                                Icons.badge_outlined)),
                        TextField(
                            controller: phoneController,
                            keyboardType: TextInputType.phone,
                            decoration: _decoration(
                                'هاتف الشركة', Icons.phone_outlined)),
                        TextField(
                            controller: addressController,
                            decoration: _decoration(
                                'العنوان', Icons.location_on_outlined)),
                        TextField(
                            controller: emailController,
                            keyboardType: TextInputType.emailAddress,
                            decoration: _decoration(
                                'البريد الإلكتروني', Icons.email_outlined)),
                        TextField(
                            controller: taxController,
                            decoration: _decoration(
                                'الرقم الضريبي', Icons.receipt_long_outlined)),
                      ]))),
          const SizedBox(height: 12),
          Card(
              child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text('معاينة الترويسة',
                            style: TextStyle(
                                fontSize: 17, fontWeight: FontWeight.w900)),
                        const SizedBox(height: 10),
                        Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                                color: Theme.of(context).colorScheme.primary,
                                borderRadius: BorderRadius.circular(14)),
                            child: Row(children: [
                              if (logoBytes != null)
                                Padding(
                                    padding: const EdgeInsetsDirectional.only(
                                        end: 10),
                                    child: Image.memory(logoBytes!,
                                        width: 48,
                                        height: 48,
                                        fit: BoxFit.contain,
                                        errorBuilder: (_, __, ___) =>
                                            const Icon(Icons.business,
                                                color: Colors.white))),
                              Expanded(
                                  child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                    Text(
                                        nameController.text.isEmpty
                                            ? 'Market Accounting'
                                            : nameController.text,
                                        style: const TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w900,
                                            fontSize: 17)),
                                    if (subtitleController.text.isNotEmpty)
                                      Text(subtitleController.text,
                                          style: const TextStyle(
                                              color: Colors.white70)),
                                    if (phoneController.text.isNotEmpty ||
                                        addressController.text.isNotEmpty)
                                      Text(
                                          '${phoneController.text} · ${addressController.text}',
                                          style: const TextStyle(
                                              color: Colors.white70,
                                              fontSize: 11))
                                  ]))
                            ]))
                      ]))),
          const SizedBox(height: 14),
          FilledButton.icon(
              onPressed: _save,
              icon: const Icon(Icons.save),
              label: const Text('حفظ بيانات الشركة والترويسة')),
        ]));
  }
}

class CustomizationPage extends StatefulWidget {
  const CustomizationPage({super.key});
  @override
  State<CustomizationPage> createState() => _CustomizationPageState();
}

class _CustomizationPageState extends State<CustomizationPage> {
  final keys = const {
    'seller': 'المسمى المفرد للرعوي',
    'sellerPlural': 'المسمى الجمع للرعوي',
    'customer': 'المسمى المفرد للعميل',
    'customerPlural': 'المسمى الجمع للعميل',
    'sale': 'مسمى البيع',
    'salePlural': 'مسمى المبيعات',
    'delivery': 'مسمى التسليم / المسلمات',
    'deliveryPlural': 'مسمى المسلمات',
    'receipt': 'مسمى القبض',
    'receiptPlural': 'مسمى الدفعات',
    'expense': 'مسمى المصروف',
    'expensePlural': 'مسمى المصروفات',
    'cashBox': 'مسمى الصندوق',
    'cashBoxPlural': 'مسمى الصناديق',
  };
  final controllers = <String, TextEditingController>{};
  String preset = 'future';
  int colorValue = AppColors.electric.toARGB32();
  bool showReferences = false;
  @override
  void initState() {
    super.initState();
    final store = AppStore.instance;
    preset = store.themePreset;
    colorValue = store.accentColorValue;
    showReferences = store.showReportReferences;
    for (final key in keys.keys) {
      controllers[key] = TextEditingController(text: store.term(key));
    }
  }

  @override
  void dispose() {
    for (final controller in controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = [
      AppColors.electric,
      const Color(0xFF087EA4),
      const Color(0xFF16805B),
      const Color(0xFFE06B35),
      const Color(0xFFB04B9B),
      const Color(0xFF263B80)
    ];
    return Scaffold(
        appBar: AppBar(title: const Text('تخصيص التطبيق')),
        body: ListView(
          padding: const EdgeInsets.all(18),
          children: [
            Card(
                child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text('الثيم والألوان',
                              style: TextStyle(
                                  fontWeight: FontWeight.w900, fontSize: 17)),
                          const SizedBox(height: 12),
                          DropdownButtonFormField<String>(
                              initialValue: preset,
                              decoration: const InputDecoration(
                                  labelText: 'النمط البصري'),
                              items: const [
                                DropdownMenuItem(
                                    value: 'future', child: Text('مستقبلي')),
                                DropdownMenuItem(
                                    value: 'ocean', child: Text('محيطي')),
                                DropdownMenuItem(
                                    value: 'forest', child: Text('غابة')),
                                DropdownMenuItem(
                                    value: 'sunset', child: Text('غروب'))
                              ],
                              onChanged: (value) {
                                if (value == null) return;
                                setState(() {
                                  preset = value;
                                  colorValue = {
                                    'future': AppColors.electric.toARGB32(),
                                    'ocean': 0xFF087EA4,
                                    'forest': 0xFF16805B,
                                    'sunset': 0xFFE06B35
                                  }[value]!;
                                });
                              }),
                          const SizedBox(height: 14),
                          const Text('اللون الأساسي'),
                          const SizedBox(height: 8),
                          Wrap(
                              spacing: 10,
                              runSpacing: 10,
                              children: colors
                                  .map((color) => InkWell(
                                      onTap: () => setState(
                                          () => colorValue = color.toARGB32()),
                                      borderRadius: BorderRadius.circular(30),
                                      child: CircleAvatar(
                                          backgroundColor: color,
                                          radius: 21,
                                          child: color.toARGB32() == colorValue
                                              ? const Icon(Icons.check,
                                                  color: Colors.white)
                                              : null)))
                                  .toList()),
                          const Divider(height: 26),
                          SwitchListTile.adaptive(
                              contentPadding: EdgeInsets.zero,
                              value: showReferences,
                              onChanged: (value) =>
                                  setState(() => showReferences = value),
                              title: const Text(
                                  'إظهار أرقام العمليات والمراجع والحسابات'),
                              subtitle: const Text(
                                  'معطل افتراضيًا؛ عند تفعيله تظهر الأرقام والمراجع في العرض وPDF وExcel والطباعة.'),
                              secondary: const Icon(Icons.tag_outlined)),
                        ]))),
            const SizedBox(height: 14),
            Card(
                child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text('مصطلحات التطبيق',
                              style: TextStyle(
                                  fontWeight: FontWeight.w900, fontSize: 17)),
                          const SizedBox(height: 6),
                          const Text(
                              'غيّر الاسم الظاهر للبنود بما يناسب نشاطك، وسيتم حفظها على هذا الجهاز.',
                              style: TextStyle(fontSize: 12)),
                          const SizedBox(height: 12),
                          ...keys.entries.map((entry) => Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: TextField(
                                  controller: controllers[entry.key],
                                  decoration: InputDecoration(
                                      labelText: entry.value,
                                      prefixIcon:
                                          const Icon(Icons.edit_outlined))))),
                        ]))),
            const SizedBox(height: 12),
            FilledButton.icon(
                onPressed: () async {
                  try {
                    final values = {
                      for (final key in keys.keys)
                        key: controllers[key]!.text.trim().isEmpty
                            ? AppStore.instance.term(key)
                            : controllers[key]!.text.trim()
                    };
                    await AppStore.instance.updateAppearance(
                      newThemePreset: preset,
                      newAccentColorValue: colorValue,
                      newTerms: values,
                      newShowReportReferences: showReferences,
                    );
                    if (context.mounted)
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                          behavior: SnackBarBehavior.floating,
                          content: Text(
                              'تم الحفظ بنجاح: تم تطبيق التخصيص والمصطلحات')));
                  } catch (error) {
                    if (context.mounted)
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                          behavior: SnackBarBehavior.floating,
                          backgroundColor: Colors.red,
                          content: Text('فشل الحفظ: $error')));
                  }
                },
                icon: const Icon(Icons.save),
                label: const Text('حفظ وتطبيق')),
          ],
        ));
  }
}

class PdfTemplatesPage extends StatefulWidget {
  const PdfTemplatesPage({super.key});
  @override
  State<PdfTemplatesPage> createState() => _PdfTemplatesPageState();
}

class _PdfTemplatesPageState extends State<PdfTemplatesPage> {
  String selected = AppStore.instance.pdfTemplate;
  final templates = const {
    'aurora': ('Aurora Modern', 'بنفسجي كهربائي مع لمسات سماوية وترويسة حديثة'),
    'noir': ('Noir Executive', 'كحلي احترافي مع ذهبي وتقسيم رسمي'),
    'emerald': ('Emerald Ledger', 'أخضر محاسبي هادئ مع إبراز الأرقام المهمة')
  };
  Color colorFor(String key) => {
        'aurora': const Color(0xFF5B5FEF),
        'noir': const Color(0xFF202A44),
        'emerald': const Color(0xFF087F73)
      }[key]!;
  @override
  Widget build(BuildContext context) {
    return Scaffold(
        appBar: AppBar(title: const Text('قوالب التقارير والطباعة')),
        body: ListView(
          padding: const EdgeInsets.all(18),
          children: [
            const Text(
                'اختر القالب الافتراضي لجميع المعاينات والتقارير والطباعة.',
                style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            ...templates.entries.map((entry) {
              final color = colorFor(entry.key);
              final active = selected == entry.key;
              return Card(
                  child: InkWell(
                      onTap: () => setState(() => selected = entry.key),
                      borderRadius: BorderRadius.circular(20),
                      child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Container(
                                    height: 70,
                                    decoration: BoxDecoration(
                                        color: color,
                                        borderRadius:
                                            BorderRadius.circular(14)),
                                    child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          Padding(
                                              padding: const EdgeInsets.all(14),
                                              child: Text(entry.value.$1,
                                                  style: const TextStyle(
                                                      color: Colors.white,
                                                      fontWeight:
                                                          FontWeight.w900,
                                                      fontSize: 18))),
                                          Padding(
                                              padding: const EdgeInsets.all(14),
                                              child: Icon(
                                                  active
                                                      ? Icons.check_circle
                                                      : Icons.picture_as_pdf,
                                                  color: Colors.white))
                                        ])),
                                const SizedBox(height: 10),
                                Text(entry.value.$2),
                                CheckboxListTile(
                                    value: active,
                                    contentPadding: EdgeInsets.zero,
                                    onChanged: (_) =>
                                        setState(() => selected = entry.key),
                                    title: Text(active
                                        ? 'القالب المحدد'
                                        : 'اختيار هذا القالب')),
                              ]))));
            }),
            const SizedBox(height: 12),
            FilledButton.icon(
                onPressed: () async {
                  try {
                    final store = AppStore.instance;
                    await store.updateAppearance(
                        newThemePreset: store.themePreset,
                        newAccentColorValue: store.accentColorValue,
                        newTerms: Map<String, String>.from(store.terms),
                        newPdfTemplate: selected);
                    if (context.mounted)
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                          behavior: SnackBarBehavior.floating,
                          content: Text(
                              'تم الحفظ بنجاح: سيظهر قالب PDF في المعاينات القادمة')));
                  } catch (error) {
                    if (context.mounted)
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                          behavior: SnackBarBehavior.floating,
                          backgroundColor: Colors.red,
                          content: Text('فشل الحفظ: $error')));
                  }
                },
                icon: const Icon(Icons.save),
                label: const Text('حفظ القالب')),
          ],
        ));
  }
}

class _SettingsActionCard extends StatelessWidget {
  const _SettingsActionCard(
      {required this.icon,
      required this.title,
      required this.subtitle,
      required this.onTap,
      this.iconColor});
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final Color? iconColor;
  @override
  Widget build(BuildContext context) {
    return Card(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Icon(icon, color: iconColor),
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
                const Icon(Icons.chevron_left),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsLink extends StatelessWidget {
  const _SettingsLink(
      {required this.icon,
      required this.title,
      required this.subtitle,
      required this.page});
  final IconData icon;
  final String title;
  final String subtitle;
  final Widget page;
  @override
  Widget build(BuildContext context) => _SettingsActionCard(
      icon: icon,
      title: title,
      subtitle: subtitle,
      onTap: () =>
          Navigator.of(context).push(MaterialPageRoute(builder: (_) => page)));
}

class ReportDetailPage extends StatelessWidget {
  const ReportDetailPage(
      {super.key, required this.title, this.initialFrom, this.initialTo});
  final String title;
  final DateTime? initialFrom;
  final DateTime? initialTo;

  @override
  Widget build(BuildContext context) {
    final store = AppStoreScope.of(context);
    final filter = ReportFilter(from: initialFrom, to: initialTo);
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: FutureBuilder<List<ReportTable>>(
        future: ReportExportService.buildReportAsync(store, filter),
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final report = (snapshot.data ?? const <ReportTable>[])
              .where((item) => item.title == title)
              .firstOrNull;
          if (report == null) {
            return const _EmptyState(label: 'لا توجد بيانات لهذا التقرير');
          }
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text('${report.rows.length} سجل',
                  style: const TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  columns: [
                    for (final header in report.headers)
                      DataColumn(label: Text(header)),
                  ],
                  rows: [
                    for (final row in report.rows)
                      DataRow(cells: [
                        for (var i = 0; i < report.headers.length; i++)
                          DataCell(Text(i < row.length ? row[i] : '')),
                      ]),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => ReportExportService.shareSinglePdf(report),
                icon: const Icon(Icons.picture_as_pdf),
                label: const Text('تصدير PDF'),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _ReportCard extends StatelessWidget {
  const _ReportCard(
      {required this.label, required this.value, required this.icon});
  final String label;
  final String value;
  final IconData icon;
  @override
  Widget build(BuildContext context) => Card(
      child: ListTile(
          leading: CircleAvatar(child: Icon(icon)),
          title: Text(label),
          trailing: Text(value,
              style: const TextStyle(fontWeight: FontWeight.w800))));
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.label});
  final String label;
  @override
  Widget build(BuildContext context) => Card(
      child: Padding(
          padding: const EdgeInsets.all(30),
          child: Column(children: [
            const Icon(Icons.inbox_outlined, size: 48),
            const SizedBox(height: 12),
            Text(label, textAlign: TextAlign.center)
          ])));
}

class SaleDetailsPage extends StatelessWidget {
  const SaleDetailsPage({super.key, required this.saleId});
  final String saleId;

  @override
  Widget build(BuildContext context) {
    final store = AppStoreScope.of(context);
    final sale = store.sales.firstWhere((e) => e.id == saleId);
    final customer = store.customers.firstWhere((e) => e.id == sale.customerId,
        orElse: () => Party(
            id: '',
            name: 'غير معروف',
            phone: '',
            address: '',
            type: 'customer'));
    final seller = store.sellers.firstWhere((e) => e.id == sale.sellerId,
        orElse: () => Party(
            id: '', name: 'غير معروف', phone: '', address: '', type: 'seller'));
    return Scaffold(
      appBar: AppBar(title: const Text('تفاصيل البيع')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        Card(
            child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(sale.id,
                          style: Theme.of(context)
                              .textTheme
                              .titleLarge
                              ?.copyWith(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 12),
                      Text(
                          '${AppStore.instance.term('customer')}: ${customer.name}'),
                      Text(
                          '${AppStore.instance.term('seller')}: ${seller.name}'),
                      Text(
                          'نوع المنتج: ${sale.productType} — ${displayProductSubtype(sale.productSubtype)}',
                          style: const TextStyle(fontWeight: FontWeight.w800)),
                      Text(
                          'الكمية: ${sale.quantity} — المرتجع: ${sale.returnedQuantity}'),
                      Text('سعر الوحدة: ${money(sale.unitPrice)}'),
                      const Divider(),
                      Text('الإجمالي الأساسي: ${money(sale.gross)}'),
                      Text(
                          'عمولة ${AppStore.instance.term('seller')}: ${money(sale.fees)}'),
                      Text(
                          "عمولة ${AppStore.instance.term('customer')}: ${money(sale.customerFee)}"),
                      Text('الضريبة: ${money(sale.taxes)}'),
                      Text(
                          'صافي حساب ${AppStore.instance.term('seller')}: ${money(sale.net)}',
                          style: const TextStyle(fontWeight: FontWeight.w800)),
                      Text(
                          "إجمالي حساب ${AppStore.instance.term('customer')}: ${money(sale.buyerTotal)}",
                          style: const TextStyle(fontWeight: FontWeight.w800)),
                      Text('المدفوع: ${money(sale.paid)}'),
                      Text('المتبقي: ${money(sale.remaining)}'),
                      Text(sale.voided ? 'الحالة: ملغى' : 'الحالة: نشط',
                          style: TextStyle(
                              color: sale.voided ? Colors.red : Colors.green,
                              fontWeight: FontWeight.w700)),
                    ]))),
        const SizedBox(height: 12),
        if (!sale.voided &&
            sale.paid == 0 &&
            sale.deliveredToSeller == 0 &&
            sale.returnedQuantity == 0)
          FilledButton.icon(
              onPressed: () => _edit(context, sale),
              icon: const Icon(Icons.edit_outlined),
              label: const Text('تعديل البيع')),
        if (!sale.voided && sale.remaining > 0)
          FilledButton.icon(
              onPressed: () => _payment(context, sale),
              icon: const Icon(Icons.payments),
              label: const Text('تسجيل دفعة')),
        if (!sale.voided && sale.sellableQuantity > 0)
          OutlinedButton.icon(
              onPressed: () => _return(context, sale),
              icon: const Icon(Icons.undo),
              label: const Text('إرجاع كمية')),
        if (!sale.voided)
          OutlinedButton.icon(
              onPressed: () => _void(context, sale),
              icon: const Icon(Icons.cancel_outlined),
              label: const Text('إلغاء البيع')),
      ]),
    );
  }

  Future<void> _edit(BuildContext context, SaleRecord sale) async {
    final quantity = TextEditingController(text: sale.quantity.toString());
    final price = TextEditingController(text: sale.unitPrice.toString());
    final sellerFee =
        TextEditingController(text: '${AppStore.instance.feeRate}');
    final customerFee =
        TextEditingController(text: '${AppStore.instance.customerFeeRate}');
    final manualFee = TextEditingController();
    String productType = saleProductTypes.contains(sale.productType)
        ? sale.productType
        : saleProductTypes.first;
    String productSubtype =
        saleProductSubtypes[productType]?.contains(sale.productSubtype) == true
            ? sale.productSubtype
            : saleProductSubtypes[productType]!.first;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('تعديل البيع'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButtonFormField<String>(
                initialValue: productType,
                decoration: const InputDecoration(labelText: 'نوع المنتج'),
                items: saleProductTypes
                    .map((type) =>
                        DropdownMenuItem(value: type, child: Text(type)))
                    .toList(),
                onChanged: (value) => setDialogState(() {
                  productType = value ?? productType;
                  productSubtype = saleProductSubtypes[productType]!.first;
                }),
              ),
              DropdownButtonFormField<String>(
                initialValue: productSubtype,
                decoration: const InputDecoration(labelText: 'التقسيم الفرعي'),
                items: (saleProductSubtypes[productType] ?? const <String>[])
                    .map((type) => DropdownMenuItem(
                        value: type, child: Text(displayProductSubtype(type))))
                    .toList(),
                onChanged: (value) => setDialogState(
                    () => productSubtype = value ?? productSubtype),
              ),
              TextField(
                  controller: quantity,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'الكمية')),
              TextField(
                  controller: price,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'سعر الوحدة')),
              TextField(
                  controller: sellerFee,
                  keyboardType: TextInputType.number,
                  decoration:
                      const InputDecoration(labelText: 'صلحة الرعوي %')),
              TextField(
                  controller: customerFee,
                  keyboardType: TextInputType.number,
                  decoration:
                      const InputDecoration(labelText: 'صلحة العميل %')),
              TextField(
                  controller: manualFee,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                      labelText: 'صلحة العميل اليدوية (اختياري)')),
            ]),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('إلغاء')),
            FilledButton(
              onPressed: () async {
                try {
                  unawaited(FirebaseUsageMeter.instance.recordScenario(
                    'تعديل عملية',
                    reason: 'حفظ تعديل سجل بيع محلي',
                  ));
                  await AppStore.instance.updateSale(
                      saleId: sale.id,
                      quantity: double.parse(quantity.text),
                      unitPrice: double.parse(price.text),
                      sellerFeeRate: double.parse(sellerFee.text),
                      customerFeeRate: double.parse(customerFee.text),
                      manualCustomerFee: double.tryParse(manualFee.text),
                      productType: productType,
                      productSubtype: productSubtype);
                  if (dialogContext.mounted) Navigator.pop(dialogContext);
                } catch (error) {
                  if (context.mounted)
                    ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(error.toString())));
                }
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
    quantity.dispose();
    price.dispose();
    sellerFee.dispose();
    customerFee.dispose();
    manualFee.dispose();
  }

  Future<void> _payment(BuildContext context, SaleRecord sale) async {
    final amount = TextEditingController();
    await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
                title: const Text('تسجيل دفعة'),
                content: TextField(
                    controller: amount,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'المبلغ')),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dialogContext),
                      child: const Text('إلغاء')),
                  FilledButton(
                      onPressed: () async {
                        try {
                          unawaited(FirebaseUsageMeter.instance.recordScenario(
                            'تسجيل دفعة أو قبض',
                            reason: 'حفظ دفعة على عملية بيع',
                          ));
                          await AppStoreScope.of(context).addPayment(
                              saleId: sale.id,
                              amount: double.parse(amount.text),
                              method: 'نقدي');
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
    amount.dispose();
  }

  Future<void> _return(BuildContext context, SaleRecord sale) async {
    final quantity = TextEditingController();
    await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
                title: const Text('إرجاع كمية'),
                content: TextField(
                    controller: quantity,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                        labelText: 'الحد الأقصى ${sale.sellableQuantity}')),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dialogContext),
                      child: const Text('إلغاء')),
                  FilledButton(
                      onPressed: () async {
                        try {
                          await AppStoreScope.of(context).returnSale(
                              saleId: sale.id,
                              quantity: double.parse(quantity.text));
                          if (dialogContext.mounted)
                            Navigator.pop(dialogContext);
                        } catch (e) {
                          if (context.mounted)
                            ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(e.toString())));
                        }
                      },
                      child: const Text('تأكيد'))
                ]));
    quantity.dispose();
  }

  Future<void> _void(BuildContext context, SaleRecord sale) async {
    final store = AppStoreScope.of(context);
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
                title: const Text('إلغاء البيع'),
                content: const Text(
                    'سيعاد كامل المتبقي إلى المخزون وتُسجل حركة عكسية في Ledger. هل تريد المتابعة؟'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dialogContext, false),
                      child: const Text('لا')),
                  FilledButton(
                      onPressed: () => Navigator.pop(dialogContext, true),
                      child: const Text('نعم، إلغاء'))
                ]));
    if (confirmed == true) {
      try {
        await store.voidSale(sale.id);
        if (context.mounted) Navigator.pop(context);
      } catch (e) {
        if (context.mounted)
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
  }
}

Future<void> showUnifiedPartyForm(BuildContext context) async {
  final formKey = GlobalKey<FormState>();
  final name = TextEditingController();
  final phone = TextEditingController();
  final address = TextEditingController();
  final roles = <String>{};
  await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
          builder: (context, setState) => AlertDialog(
                title: const Text('إضافة حساب جديد'),
                content: Form(
                    key: formKey,
                    child: SingleChildScrollView(
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                      TextFormField(
                          controller: name,
                          decoration:
                              const InputDecoration(labelText: 'اسم الطرف'),
                          validator: (v) => v == null || v.trim().isEmpty
                              ? 'الاسم مطلوب'
                              : null),
                      TextFormField(
                          controller: phone,
                          decoration:
                              const InputDecoration(labelText: 'رقم الهاتف'),
                          keyboardType: TextInputType.phone),
                      TextFormField(
                          controller: address,
                          decoration:
                              const InputDecoration(labelText: 'العنوان')),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                          initialValue: roles.isEmpty ? 'account' : roles.first,
                          decoration: const InputDecoration(
                              labelText: 'نوع الحساب (اختياري)'),
                          items: const [
                            DropdownMenuItem(
                                value: 'account',
                                child: Text('حساب عام — يحدد دوره عند البيع')),
                            DropdownMenuItem(
                                value: 'customer', child: Text('عميل افتراضي')),
                            DropdownMenuItem(
                                value: 'seller', child: Text('رعوي افتراضي'))
                          ],
                          onChanged: (value) => setState(() {
                                roles.clear();
                                if (value != 'account') roles.add(value!);
                              })),
                    ]))),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dialogContext),
                      child: const Text('إلغاء')),
                  FilledButton(
                      onPressed: () async {
                        if (!formKey.currentState!.validate()) return;
                        try {
                          await AppStoreScope.of(context).addParty(
                              name: name.text.trim(),
                              phone: phone.text.trim(),
                              address: address.text.trim(),
                              roles: roles);
                          if (dialogContext.mounted)
                            Navigator.pop(dialogContext);
                        } catch (e) {
                          if (context.mounted)
                            ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(e.toString())));
                        }
                      },
                      child: const Text('حفظ'))
                ],
              )));
  name.dispose();
  phone.dispose();
  address.dispose();
}

class AccountMovementsPage extends StatelessWidget {
  const AccountMovementsPage({super.key});
  @override
  Widget build(BuildContext context) {
    final store = AppStoreScope.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('الحسابات والحركات')),
      floatingActionButton: FloatingActionButton.extended(
          onPressed: () => _showMovementForm(context),
          icon: const Icon(Icons.swap_horiz),
          label: const Text('قيد يومي من وإلى')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        Card(
            child: ListTile(
                leading: const Icon(Icons.account_balance_wallet),
                title: const Text('دخل المصلح'),
                trailing: Text(money(store.brokerIncome),
                    style: const TextStyle(fontWeight: FontWeight.w800)))),
        Card(
            child: ListTile(
                leading: const Icon(Icons.percent),
                title: const Text('إجمالي الضرائب'),
                trailing: Text(money(store.totalTax)))),
        const SizedBox(height: 12),
        if (store.movements.isEmpty)
          const _EmptyState(label: 'لا توجد حركات من وإلى بعد.'),
        const _ManualMovementList(),
        const SizedBox(height: 20),
        const Text('القيود اليومية التلقائية',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
        const SizedBox(height: 6),
        const Text(
            'تظهر هنا المبيعات والدفعات والمصروفات والمرتجعات والقيود الافتتاحية دون إنشاء نسخة مكررة.',
            style: TextStyle(color: Colors.black54)),
        const SizedBox(height: 8),
        const _AutomaticJournalList(),
      ]),
    );
  }

  Future<void> _showMovementForm(BuildContext context) async {
    final store = AppStoreScope.of(context);
    final activeParties = store.parties.where((party) => party.active).toList();
    final activeBoxes = store.cashBoxes.where((box) => box.active).toList();
    if (activeParties.isEmpty && activeBoxes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('أضف حسابًا أو صندوقًا أولًا')));
      return;
    }
    final expenseCategories = AdvancedStore.instance.expenses
        .map((expense) => expense.category.trim())
        .where((category) => category.isNotEmpty)
        .toSet()
        .toList();
    final accounts = <Map<String, String>>[
      ...activeParties.where((party) => party.id != 'SYS-TAX').map((party) => {
            'key': 'party:${party.id}',
            'id': party.id,
            'type': 'party',
            'name': party.name
          }),
      {
        'key': 'system:owner',
        'id': 'broker_income',
        'type': 'system',
        'name': 'صاحب النظام'
      },
      {
        'key': 'system:taxes',
        'id': 'taxes',
        'type': 'system',
        'name': 'حساب الضرائب'
      },
      {
        'key': 'expense:expenses',
        'id': 'expenses',
        'type': 'system',
        'name': 'حساب المصروفات العام'
      },
      ...expenseCategories.map((category) => {
            'key': 'expense:$category',
            'id': 'expense:$category',
            'type': 'system',
            'name': 'مصروفات: $category'
          }),
      ...activeBoxes.map((box) => {
            'key': 'cash:${box.id}',
            'id': box.id,
            'type': 'cash',
            'name': 'صندوق: ${box.name}'
          }),
    ];
    if (accounts.length < 2) return;
    String source = accounts.first['key']!;
    String destination =
        accounts.length > 1 ? accounts[1]['key']! : accounts.first['key']!;
    String kind = 'دفع';
    final sourceFieldKey = GlobalKey<AccountSearchFieldState>();
    final destinationFieldKey = GlobalKey<AccountSearchFieldState>();
    final amount = TextEditingController();
    final description = TextEditingController();
    var saving = false;
    await showDialog<void>(
        context: context,
        builder: (dialogContext) =>
            StatefulBuilder(builder: (context, setState) {
              Map<String, String> item(String key) =>
                  accounts.firstWhere((entry) => entry['key'] == key);
              return AlertDialog(
                  title: const Text('تسجيل دفعة وحركة حسابية'),
                  content: SingleChildScrollView(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Align(
                        alignment: Alignment.centerRight,
                        child: Text('المبلغ ومصدر الحركة ووجهتها',
                            style: TextStyle(fontWeight: FontWeight.w800))),
                    const SizedBox(height: 10),
                    TextField(
                        controller: amount,
                        autofocus: true,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                            labelText: 'المبلغ (${store.currency})')),
                    const SizedBox(height: 10),
                    AccountSearchField(
                        key: sourceFieldKey,
                        label: 'من حساب أو صندوق — دائن',
                        options: accounts,
                        selectedKey: source,
                        onSelected: (value) =>
                            setState(() => source = value ?? '')),
                    const SizedBox(height: 10),
                    AccountSearchField(
                        key: destinationFieldKey,
                        label: 'إلى الحساب أو المصروف أو الصندوق — مدين',
                        options: accounts,
                        selectedKey: destination,
                        onSelected: (value) =>
                            setState(() => destination = value ?? '')),
                    const SizedBox(height: 10),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: OutlinedButton.icon(
                        onPressed: saving
                            ? null
                            : () {
                                final cashDestination = accounts
                                    .where((entry) => entry['type'] == 'cash')
                                    .firstOrNull;
                                final nonCashSource = accounts
                                    .where((entry) => entry['type'] != 'cash')
                                    .firstOrNull;
                                setState(() {
                                  kind = 'قبض';
                                  if (cashDestination != null &&
                                      !destination.startsWith('cash:')) {
                                    destination = cashDestination['key']!;
                                  }
                                  if (source.startsWith('cash:') &&
                                      nonCashSource != null) {
                                    source = nonCashSource['key']!;
                                  }
                                });
                                if (cashDestination != null)
                                  WidgetsBinding.instance
                                      .addPostFrameCallback((_) {
                                    destinationFieldKey.currentState
                                        ?.refreshTextForSelection();
                                  });
                              },
                        icon: const Icon(Icons.download_done_outlined),
                        label: Text(
                            '${AppStore.instance.term('receipt')} سريع — إلى الصندوق'),
                      ),
                    ),
                    DropdownButtonFormField<String>(
                        initialValue: kind,
                        decoration:
                            const InputDecoration(labelText: 'نوع الحركة'),
                        items: [
                          const DropdownMenuItem(
                              value: 'دفع', child: Text('دفع')),
                          DropdownMenuItem(
                              value: 'قبض',
                              child: Text(AppStore.instance.term('receipt'))),
                          DropdownMenuItem(
                              value: 'مصروف',
                              child: Text(AppStore.instance.term('expense'))),
                          DropdownMenuItem(value: 'تحويل', child: Text('تحويل'))
                        ],
                        onChanged: (value) =>
                            setState(() => kind = value ?? kind)),
                    const SizedBox(height: 10),
                    TextField(
                        controller: description,
                        decoration: const InputDecoration(
                            labelText: 'البيان أو المرجع (اختياري)')),
                    const SizedBox(height: 8),
                    Card(
                      color:
                          Theme.of(context).colorScheme.surfaceContainerHighest,
                      child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Text(
                              'القيد المتوازن\nدائن: ${source.isEmpty ? '—' : item(source)['name']}\nمدين: ${destination.isEmpty ? '—' : item(destination)['name']}\nالرصيد بعد الترحيل يُحسب من القيود الفعلية دون حد ائتماني.',
                              style: TextStyle(
                                  color: Theme.of(context).colorScheme.primary,
                                  fontWeight: FontWeight.w700))),
                    ),
                  ])),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(dialogContext),
                        child: const Text('إلغاء')),
                    FilledButton(
                        onPressed: saving
                            ? null
                            : () async {
                                setState(() => saving = true);
                                try {
                                  if (source.isEmpty || destination.isEmpty) {
                                    throw const FormatException(
                                        'اختر الحساب أو الصندوق من نتائج البحث');
                                  }
                                  await store.addPaymentTransfer(
                                      sourceId: item(source)['id']!,
                                      sourceType: item(source)['type']!,
                                      destinationId: item(destination)['id']!,
                                      destinationType:
                                          item(destination)['type']!,
                                      amount: double.parse(amount.text),
                                      description: description.text.trim(),
                                      kind: kind);
                                  // تبقى الشاشة مفتوحة لعملية جديدة، مع إبقاء
                                  // المصدر المحدد وتفريغ الوجهة والمبلغ والبيان.
                                  destination = '';
                                  destinationFieldKey.currentState?.clearText();
                                  amount.clear();
                                  description.clear();
                                  setState(() {});
                                  WidgetsBinding.instance
                                      .addPostFrameCallback((_) {
                                    if (sourceFieldKey.currentState?.mounted ==
                                        true)
                                      sourceFieldKey.currentState!
                                          .requestFocus();
                                  });
                                  if (context.mounted)
                                    ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(
                                            content: Text(
                                                'تم ترحيل الدفعة. النموذج جاهز لدفعة جديدة')));
                                } catch (error) {
                                  if (context.mounted)
                                    ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                            content: Text(
                                                'تعذر حفظ الدفعة: $error')));
                                } finally {
                                  if (context.mounted &&
                                      dialogContext.mounted) {
                                    setState(() => saving = false);
                                  }
                                }
                              },
                        child: saving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Text('حفظ وترحيل'))
                  ]);
            }));
    amount.dispose();
    description.dispose();
  }
}

class DirectPaymentPage extends StatefulWidget {
  const DirectPaymentPage({super.key});
  @override
  State<DirectPaymentPage> createState() => _DirectPaymentPageState();
}

class _DirectPaymentPageState extends State<DirectPaymentPage> {
  String operation = 'دفع';
  String? source;
  String? destination;
  bool saving = false;
  final amount = TextEditingController();
  final description = TextEditingController();

  Map<String, String> _options(AppStore store) => {
        for (final box in store.cashBoxes.where((b) => b.active))
          'cash:${box.id}': 'صندوق: ${box.name}',
        for (final party in store.parties.where((p) => p.active))
          'account:${party.id}': 'حساب: ${party.name}',
        for (final account
            in AdvancedStore.instance.expenseAccounts.where((a) => a.active))
          'account:${account.id}': 'مصروف: ${account.name}',
        'account:taxes': 'حساب الضرائب',
      };

  @override
  void dispose() {
    amount.dispose();
    description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = AppStoreScope.of(context);
    final options = _options(store);
    final isPayment = operation == 'دفع';
    final isReceipt = operation == 'قبض';
    final sourceItems = options.entries.toList();
    final destinationItems = options.entries.toList();
    return Scaffold(
      appBar: AppBar(title: const Text('تسجيل دفعة مباشرة')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        Card(
            child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Icon(Icons.payments_outlined, size: 48),
                      const SizedBox(height: 10),
                      const Text(
                          'سيتم ترحيل العملية إلى الحساب والصندوق ودفتر الأستاذ معًا.',
                          textAlign: TextAlign.center),
                      const SizedBox(height: 18),
                      DropdownButtonFormField<String>(
                          initialValue: operation,
                          decoration:
                              const InputDecoration(labelText: 'نوع الحركة'),
                          items: [
                            const DropdownMenuItem(
                                value: 'دفع',
                                child: Text('دفع من المصدر إلى الحساب')),
                            DropdownMenuItem(
                                value: 'قبض',
                                child: Text(
                                    '${AppStore.instance.term('receipt')} من الحساب إلى الوجهة')),
                            const DropdownMenuItem(
                                value: 'تحويل',
                                child: Text('تحويل بين حسابين أو صندوقين'))
                          ],
                          onChanged: (v) => setState(() {
                                operation = v!;
                                source = null;
                                destination = null;
                              })),
                      const SizedBox(height: 12),
                      AccountSearchField(
                          label: isReceipt
                              ? 'الحساب أو الصندوق المصدر'
                              : 'من حساب أو صندوق',
                          options: sourceItems
                              .map((e) => <String, String>{
                                    'key': e.key,
                                    'name': e.value,
                                    'type': e.key.startsWith('cash:')
                                        ? 'cash'
                                        : 'account',
                                  })
                              .toList(),
                          selectedKey: source,
                          onSelected: (v) => setState(() => source = v)),
                      const SizedBox(height: 12),
                      AccountSearchField(
                          label: isPayment
                              ? 'الصندوق أو المستفيد'
                              : 'إلى حساب أو صندوق',
                          options: destinationItems
                              .map((e) => <String, String>{
                                    'key': e.key,
                                    'name': e.value,
                                    'type': e.key.startsWith('cash:')
                                        ? 'cash'
                                        : 'account',
                                  })
                              .toList(),
                          selectedKey: destination,
                          onSelected: (v) => setState(() => destination = v)),
                      const SizedBox(height: 12),
                      TextField(
                          controller: amount,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: const InputDecoration(
                              labelText: 'المبلغ',
                              prefixIcon: Icon(Icons.numbers))),
                      const SizedBox(height: 12),
                      TextField(
                          controller: description,
                          decoration: const InputDecoration(
                              labelText: 'البيان',
                              prefixIcon: Icon(Icons.notes))),
                      const SizedBox(height: 18),
                      FilledButton.icon(
                          onPressed: saving ? null : () => _save(context),
                          icon: saving
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2, color: Colors.white),
                                )
                              : const Icon(Icons.save),
                          label: Text(
                              saving ? 'جارٍ الحفظ...' : 'حفظ وترحيل الدفعة')),
                    ]))),
      ]),
    );
  }

  Future<void> _save(BuildContext context) async {
    if (source == null || destination == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('اختر المصدر والوجهة')));
      return;
    }
    if (saving) return;
    setState(() => saving = true);
    try {
      final sourceParts = source!.split(':');
      final destinationParts = destination!.split(':');
      unawaited(FirebaseUsageMeter.instance.recordScenario(
        'تسجيل دفعة أو قبض',
        reason: 'حفظ حركة قبض أو تحويل محلية',
      ));
      await AppStoreScope.of(context).addPaymentTransfer(
          sourceId: sourceParts.sublist(1).join(':'),
          sourceType: sourceParts.first,
          destinationId: destinationParts.sublist(1).join(':'),
          destinationType: destinationParts.first,
          amount: double.parse(amount.text),
          description: description.text.trim());
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('تم تسجيل الدفعة وترحيل القيد بنجاح')));
        Navigator.of(context).pop();
      }
    } catch (error) {
      if (context.mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }
}

class CashBoxesPage extends StatelessWidget {
  const CashBoxesPage({super.key});
  @override
  Widget build(BuildContext context) {
    final store = AppStoreScope.of(context);
    String partyName(String id) {
      final party = store.findParty(id);
      if (party != null) return party.name;
      if (id == 'expenses') return 'حساب المصروفات';
      if (id.startsWith('cash:')) {
        final box = store.cashBoxes
            .where((item) => item.id == id.substring(5))
            .firstOrNull;
        return box == null ? 'صندوق' : 'صندوق: ${box.name}';
      }
      return id;
    }

    return Scaffold(
        appBar: AppBar(title: const Text('الصناديق والقبض والصرف')),
        floatingActionButton: FloatingActionButton.extended(
            onPressed: () => _addBox(context),
            icon: const Icon(Icons.add),
            label: const Text('صندوق جديد')),
        body: ListView(padding: const EdgeInsets.all(20), children: [
          ...store.cashBoxes.where((box) => box.active).map((box) => Card(
                  child: ExpansionTile(
                      title: Text(box.name),
                      subtitle:
                          Text('الرصيد: ${money(store.cashBalance(box.id))}'),
                      trailing: PopupMenuButton<String>(
                          onSelected: (value) {
                            if (value == 'deactivate')
                              _deactivateBox(context, box);
                            if (value == 'edit') _editBox(context, box);
                          },
                          itemBuilder: (_) => const [
                                PopupMenuItem(
                                    value: 'edit',
                                    child: Text('تعديل الصندوق')),
                                PopupMenuItem(
                                    value: 'deactivate',
                                    child: Text('تعطيل الصندوق'))
                              ]),
                      children: [
                    Row(children: [
                      Expanded(
                          child: FilledButton.icon(
                              onPressed: () =>
                                  _cashForm(context, box, receive: true),
                              icon: const Icon(Icons.call_received),
                              label: const Text('استلام'))),
                      const SizedBox(width: 8),
                      Expanded(
                          child: OutlinedButton.icon(
                              onPressed: () =>
                                  _cashForm(context, box, receive: false),
                              icon: const Icon(Icons.call_made),
                              label: const Text('تسليم/صرف')))
                    ]),
                    ...store.cashMovements
                        .where((m) => m.cashBoxId == box.id)
                        .toList()
                        .reversed
                        .map((movement) => ListTile(
                            leading: Icon(
                                movement.type == 'قبض'
                                    ? Icons.arrow_downward
                                    : Icons.arrow_upward,
                                color: movement.type == 'قبض'
                                    ? Colors.green
                                    : Colors.red),
                            title: Text(
                                '${movement.type} · ${partyName(movement.partyId)}'),
                            subtitle: Text(
                                '${movement.description}\n${movement.createdAt}'),
                            isThreeLine: true,
                            trailing:
                                Row(mainAxisSize: MainAxisSize.min, children: [
                              Text(money(movement.amount)),
                              IconButton(
                                  icon: const Icon(Icons.delete_outline,
                                      color: Colors.red),
                                  onPressed: () async {
                                    if (!await _confirmDelete(
                                        context, 'حذف حركة الصندوق؟')) return;
                                    try {
                                      await store
                                          .deleteCashMovement(movement.id);
                                    } catch (error) {
                                      if (context.mounted) {
                                        final message = error is FormatException
                                            ? error.message
                                            : 'تعذر حذف حركة الصندوق';
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(SnackBar(
                                                content: Text(message),
                                                duration: const Duration(
                                                    seconds: 4)));
                                      }
                                    }
                                  })
                            ]))),
                  ]))),
        ]));
  }

  Future<void> _addBox(BuildContext context) async {
    final name = TextEditingController();
    final opening = TextEditingController(text: '0');
    await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
                title: const Text('إضافة صندوق'),
                content: Column(mainAxisSize: MainAxisSize.min, children: [
                  TextField(
                      controller: name,
                      decoration:
                          const InputDecoration(labelText: 'اسم الصندوق')),
                  TextField(
                      controller: opening,
                      keyboardType: TextInputType.number,
                      decoration:
                          const InputDecoration(labelText: 'الرصيد الافتتاحي'))
                ]),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dialogContext),
                      child: const Text('إلغاء')),
                  FilledButton(
                      onPressed: () async {
                        try {
                          await AppStoreScope.of(context).addCashBox(
                              name: name.text,
                              openingBalance:
                                  double.tryParse(opening.text) ?? 0);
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
    opening.dispose();
  }

  Future<void> _editBox(BuildContext context, CashBox box) async {
    final name = TextEditingController(text: box.name);
    final opening = TextEditingController(text: box.openingBalance.toString());
    await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
                title: const Text('تعديل الصندوق'),
                content: Column(mainAxisSize: MainAxisSize.min, children: [
                  TextField(
                      controller: name,
                      decoration:
                          const InputDecoration(labelText: 'اسم الصندوق')),
                  TextField(
                      controller: opening,
                      keyboardType: TextInputType.number,
                      decoration:
                          const InputDecoration(labelText: 'الرصيد الافتتاحي'))
                ]),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dialogContext),
                      child: const Text('إلغاء')),
                  FilledButton(
                      onPressed: () async {
                        try {
                          await AppStoreScope.of(context).updateCashBox(
                              id: box.id,
                              name: name.text,
                              openingBalance: double.parse(opening.text));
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
    opening.dispose();
  }

  Future<void> _deactivateBox(BuildContext context, CashBox box) async {
    if (await _confirmDelete(context, 'تعطيل الصندوق؟')) {
      if (!context.mounted) return;
      await AppStoreScope.of(context).deactivateCashBox(box.id);
    }
  }

  Future<void> _cashForm(BuildContext context, CashBox box,
      {required bool receive}) async {
    final store = AppStoreScope.of(context);
    final amount = TextEditingController();
    final description = TextEditingController();
    String operationType = receive ? 'رعوي' : 'عميل';
    String? target;
    String targetLabel = 'الحساب';
    Map<String, String> optionsFor(String type) {
      if (type == 'رعوي')
        return {
          for (final p in store.sellers.where((p) => p.active))
            'account:${p.id}': p.name
        };
      if (type == 'عميل')
        return {
          for (final p in store.parties.where((p) => p.active))
            'account:${p.id}': p.name
        };
      if (type == 'ضريبة') return {'account:taxes': 'حساب الضرائب'};
      if (type == 'مصروف')
        return {
          for (final a
              in AdvancedStore.instance.expenseAccounts.where((a) => a.active))
            'account:${a.id}': a.name
        };
      return {
        for (final b
            in store.cashBoxes.where((b) => b.active && b.id != box.id))
          'cash:${b.id}': b.name
      };
    }

    Future<void> save() async {
      if (target == null) throw const FormatException('اختر الحساب أو الصندوق');
      final parts = target!.split(':');
      final targetType = parts.first;
      final targetId = parts.sublist(1).join(':');
      final value = double.parse(amount.text);
      if (operationType == 'رعوي') {
        if (receive) {
          await store.receiveFromParty(
              cashBoxId: box.id,
              partyId: targetId,
              amount: value,
              description: description.text);
        } else {
          await store.deliverToSeller(
              cashBoxId: box.id,
              sellerId: targetId,
              amount: value,
              description: description.text);
        }
      } else if (operationType == 'عميل') {
        if (receive) {
          await store.receiveFromParty(
              cashBoxId: box.id,
              partyId: targetId,
              amount: value,
              description: description.text);
        } else {
          await store.addPaymentTransfer(
              sourceId: box.id,
              sourceType: 'cash',
              destinationId: targetId,
              destinationType: 'account',
              amount: value,
              description: description.text);
        }
      } else if (operationType == 'ضريبة') {
        await store.addPaymentTransfer(
            sourceId: receive ? targetId : box.id,
            sourceType: receive ? targetType : 'cash',
            destinationId: receive ? box.id : targetId,
            destinationType: receive ? 'cash' : targetType,
            amount: value,
            description: description.text.isEmpty
                ? 'حركة حساب الضرائب'
                : description.text);
      } else if (operationType == 'مصروف') {
        if (receive) {
          await store.addPaymentTransfer(
              sourceId: targetId,
              sourceType: targetType,
              destinationId: box.id,
              destinationType: 'cash',
              amount: value,
              description: description.text);
        } else {
          final account = AdvancedStore.instance.expenseAccounts
              .firstWhere((a) => a.id == targetId);
          await AdvancedStore.instance.addExpense(
              category: account.name,
              amount: value,
              description: description.text,
              sourceType: 'cash',
              sourceId: box.id);
        }
      } else {
        await store.addPaymentTransfer(
            sourceId: receive ? targetId : box.id,
            sourceType: 'cash',
            destinationId: receive ? box.id : targetId,
            destinationType: 'cash',
            amount: value,
            description: description.text.isEmpty
                ? 'تحويل بين الصناديق'
                : description.text);
      }
    }

    await showDialog<void>(
        context: context,
        builder: (dialogContext) =>
            StatefulBuilder(builder: (context, setState) {
              final options = optionsFor(operationType);
              targetLabel = operationType == 'صندوق'
                  ? 'الصندوق المقابل'
                  : 'الحساب أو الجهة';
              return AlertDialog(
                  title: Text(receive
                      ? 'استلام — اختر نوع العملية'
                      : 'تسليم أو صرف — اختر نوع العملية'),
                  content: Column(mainAxisSize: MainAxisSize.min, children: [
                    DropdownButtonFormField<String>(
                        initialValue: operationType,
                        decoration:
                            const InputDecoration(labelText: 'نوع العملية'),
                        items: const ['رعوي', 'عميل', 'ضريبة', 'مصروف', 'صندوق']
                            .map((v) =>
                                DropdownMenuItem(value: v, child: Text(v)))
                            .toList(),
                        onChanged: (v) => setState(() {
                              operationType = v!;
                              target = null;
                            })),
                    DropdownButtonFormField<String>(
                        initialValue: target,
                        decoration: InputDecoration(labelText: targetLabel),
                        items: options.entries
                            .map((e) => DropdownMenuItem(
                                value: e.key, child: Text(e.value)))
                            .toList(),
                        onChanged: (v) => setState(() => target = v)),
                    TextField(
                        controller: amount,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: const InputDecoration(labelText: 'المبلغ')),
                    TextField(
                        controller: description,
                        decoration: const InputDecoration(labelText: 'البيان'))
                  ]),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(dialogContext),
                        child: const Text('إلغاء')),
                    FilledButton(
                        onPressed: () async {
                          try {
                            await save();
                            if (dialogContext.mounted)
                              Navigator.pop(dialogContext);
                          } catch (e) {
                            if (context.mounted)
                              ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text(e.toString())));
                          }
                        },
                        child: const Text('حفظ وترحيل'))
                  ]);
            }));
    amount.dispose();
    description.dispose();
  }
}

class SellerSettlementsPage extends StatelessWidget {
  const SellerSettlementsPage({super.key});
  @override
  Widget build(BuildContext context) {
    final store = AppStoreScope.of(context);
    String partyName(String id) => store.findParty(id)?.name ?? id;
    final children = <Widget>[];
    for (final seller in store.sellers) {
      children.add(Card(
          child: ListTile(
              leading: const Icon(Icons.person),
              title: Text(seller.name),
              subtitle: Text(
                  'المستحق: ${money(store.sellerOutstanding(seller.id))}\nالمسلّم: ${money(store.sellerSettled(seller.id))}'),
              isThreeLine: true,
              trailing: Text(money(store.sellerSoldNet(seller.id))))));
    }
    children.add(const SizedBox(height: 12));
    if (store.sellerSettlements.isEmpty)
      children.add(const _EmptyState(
          label: 'لا توجد مسلّمات مسجلة. يمكنك تسجيلها لاحقًا بعد البيع.'));
    for (final item in store.sellerSettlements.reversed) {
      final box = store.cashBoxes.firstWhere((b) => b.id == item.cashBoxId,
          orElse: () => CashBox(id: '', name: 'غير معروف'));
      children.add(Card(
          child: ListTile(
              leading: const Icon(Icons.outbox, color: Colors.orange),
              title:
                  Text('${partyName(item.sellerId)} · ${money(item.amount)}'),
              subtitle: Text(
                  '${item.description}\nالصندوق: ${box.name}\n${item.createdAt}'),
              isThreeLine: true,
              trailing: IconButton(
                  icon: const Icon(Icons.delete_outline, color: Colors.red),
                  onPressed: () async {
                    if (await _confirmDelete(context, 'حذف المسلّم؟'))
                      await store.deleteSellerSettlement(item.id);
                  }))));
    }
    return Scaffold(
        appBar: AppBar(title: const Text('المسلّمات والمدفوعات')),
        floatingActionButton: FloatingActionButton.extended(
            onPressed: () {
              if (store.sellers.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                    content: Text('أضف رعويًا أولًا من سجل الأطراف')));
              } else if (store.cashBoxes.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('أضف صندوقًا أولًا')));
              } else {
                _showSettlement(context);
              }
            },
            icon: const Icon(Icons.payments),
            label: const Text('مسلمة جديدة')),
        body: ListView(padding: const EdgeInsets.all(20), children: children));
  }

  Future<void> _showSettlement(BuildContext context) async {
    final store = AppStoreScope.of(context);
    String? sellerId = store.sellers.first.id;
    String? boxId = store.cashBoxes.first.id;
    final amount = TextEditingController();
    final description = TextEditingController();
    await showDialog<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
            builder: (context, setState) => AlertDialog(
                    title: const Text('تسجيل مسلّمة للرعوي'),
                    content: Column(mainAxisSize: MainAxisSize.min, children: [
                      DropdownButtonFormField<String>(
                          initialValue: sellerId,
                          items: store.sellers
                              .map((p) => DropdownMenuItem(
                                  value: p.id,
                                  child: Text(
                                      '${p.name} · مستحق ${money(store.sellerOutstanding(p.id))}')))
                              .toList(),
                          onChanged: (v) => setState(() => sellerId = v),
                          decoration: InputDecoration(
                              labelText: AppStore.instance.term('seller'))),
                      DropdownButtonFormField<String>(
                          initialValue: boxId,
                          items: store.cashBoxes
                              .map((b) => DropdownMenuItem(
                                  value: b.id,
                                  child: Text(
                                      '${b.name} · ${money(store.cashBalance(b.id))}')))
                              .toList(),
                          onChanged: (v) => setState(() => boxId = v),
                          decoration:
                              const InputDecoration(labelText: 'الصندوق')),
                      TextField(
                          controller: amount,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                              labelText: 'المبلغ المسلم')),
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
                              if (value > store.sellerOutstanding(sellerId!))
                                throw FormatException(
                                    'المبلغ أكبر من مستحق ${AppStore.instance.term('seller')}');
                              await store.deliverToSeller(
                                  cashBoxId: boxId!,
                                  sellerId: sellerId!,
                                  amount: value,
                                  description: description.text);
                              if (dialogContext.mounted)
                                Navigator.pop(dialogContext);
                            } catch (e) {
                              if (context.mounted)
                                ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text(e.toString())));
                            }
                          },
                          child: const Text('حفظ المسلّمة'))
                    ])));
    amount.dispose();
    description.dispose();
  }
}

class CashReportsPage extends StatefulWidget {
  const CashReportsPage({super.key});
  @override
  State<CashReportsPage> createState() => _CashReportsPageState();
}

class _CashReportsPageState extends State<CashReportsPage> {
  DateTime? from;
  DateTime? to;

  @override
  Widget build(BuildContext context) {
    final store = AppStoreScope.of(context);
    final filter = ReportFilter(from: from, to: to);
    final summaries = CashReportExportService.summarize(store, filter);
    final reports = CashReportExportService.build(store, filter);
    final receipts = summaries.fold(0.0, (sum, item) => sum + item.receipts);
    final payments = summaries.fold(0.0, (sum, item) => sum + item.payments);
    final movementCount =
        summaries.fold(0, (sum, item) => sum + item.movements.length);
    return Scaffold(
      appBar: AppBar(title: const Text('تقارير إدارة الصناديق')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(children: [
              const Text('الفترة الزمنية',
                  style: TextStyle(fontWeight: FontWeight.w800)),
              Row(children: [
                Expanded(
                    child: OutlinedButton(
                        onPressed: () => _pickDate(true),
                        child: Text(from == null
                            ? 'من تاريخ'
                            : '${from!.year}-${from!.month}-${from!.day}'))),
                const SizedBox(width: 8),
                Expanded(
                    child: OutlinedButton(
                        onPressed: () => _pickDate(false),
                        child: Text(to == null
                            ? 'إلى تاريخ'
                            : '${to!.year}-${to!.month}-${to!.day}'))),
              ]),
              TextButton(
                  onPressed: () => setState(() {
                        from = null;
                        to = null;
                      }),
                  child: const Text('كل الفترة')),
            ]),
          ),
        ),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
              child: FilledButton.icon(
            onPressed: () => _pdf(filter),
            icon: const Icon(Icons.picture_as_pdf),
            label: const Text('PDF التفصيلي'),
          )),
          const SizedBox(width: 10),
          Expanded(
              child: FilledButton.icon(
            onPressed: () => _excel(filter),
            icon: const Icon(Icons.table_chart),
            label: const Text('Excel'),
          )),
        ]),
        const SizedBox(height: 12),
        _ReportCard(
            label: 'إجمالي المقبوضات',
            value: money(receipts),
            icon: Icons.call_received),
        _ReportCard(
            label: 'إجمالي المدفوعات',
            value: money(payments),
            icon: Icons.call_made),
        _ReportCard(
            label: 'صافي حركة الصناديق',
            value: money(receipts - payments),
            icon: Icons.account_balance_wallet),
        _ReportCard(
            label: 'عدد الحركات',
            value: '$movementCount حركة',
            icon: Icons.receipt_long),
        const SizedBox(height: 16),
        const Text('إحصائيات كل صندوق',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
        const SizedBox(height: 8),
        if (summaries.isEmpty)
          const Card(
              child: Padding(
                  padding: EdgeInsets.all(18),
                  child: Text('لا توجد صناديق أو حركات مطابقة للفترة.'))),
        ...summaries.map((summary) => _cashBoxSummaryCard(summary)),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const LiquidityReportPage())),
          icon: const Icon(Icons.swap_horiz),
          label: const Text('تقرير حركة السيولة بين الحسابات والصناديق'),
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => const CombinedFinanceReportPage())),
          icon: const Icon(Icons.account_balance),
          label:
              const Text('التقرير المالي الموحد للصناديق والضرائب والمصروفات'),
        ),
        const SizedBox(height: 12),
        Text('تم تجهيز ${reports.length} جداول للتقرير والشاشة وPDF',
            style: const TextStyle(fontWeight: FontWeight.w800)),
      ]),
    );
  }

  Widget _cashBoxSummaryCard(CashBoxReportSummary summary) {
    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Icon(Icons.account_balance_wallet_outlined),
            const SizedBox(width: 8),
            Expanded(
                child: Text(summary.box.name,
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.w900))),
            Text(money(summary.closingBalance),
                style: const TextStyle(fontWeight: FontWeight.w900)),
          ]),
          const Divider(),
          Wrap(spacing: 8, runSpacing: 8, children: [
            _boxMetric('قبض', summary.receipts, Colors.green),
            _boxMetric('دفع', summary.payments, Colors.red),
            _boxMetric('الصافي', summary.net,
                summary.net >= 0 ? Colors.blue : Colors.orange),
          ]),
          const SizedBox(height: 12),
          _partySection('من تم القبض منهم', summary.receiptParties, true),
          const SizedBox(height: 8),
          _partySection('المسلّمات والمدفوعات الخارجة', summary.paymentParties, false),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () =>
                _showBoxDetails(AppStoreScope.of(context), summary),
            icon: const Icon(Icons.list_alt),
            label: Text('عرض ${summary.movements.length} حركة تفصيلية'),
          ),
        ]),
      ),
    );
  }

  Widget _boxMetric(String label, double value, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
            color: color.withValues(alpha: .10),
            borderRadius: BorderRadius.circular(12)),
        child: Text('$label: ${money(value)}',
            style: TextStyle(color: color, fontWeight: FontWeight.w800)),
      );

  Widget _partySection(
      String title, Iterable<CashBoxPartySummary> parties, bool receipts) {
    final rows = parties.toList();
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      initiallyExpanded: true,
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
      subtitle: Text('${rows.length} طرف'),
      children: rows.isEmpty
          ? [const ListTile(title: Text('لا توجد حركات في هذا الاتجاه.'))]
          : rows
              .map((party) => ListTile(
                    dense: true,
                    leading: Icon(
                        receipts ? Icons.call_received : Icons.call_made,
                        color: receipts ? Colors.green : Colors.red),
                    title: Text(party.partyName),
                    subtitle: Text(
                        '${receipts ? party.receiptCount : party.paymentCount} عملية'),
                    trailing: Text(
                        money(receipts ? party.receipts : party.payments),
                        style: const TextStyle(fontWeight: FontWeight.w800)),
                  ))
              .toList(),
    );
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

  Future<void> _showBoxDetails(
      AppStore store, CashBoxReportSummary summary) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('حركات ${summary.box.name}'),
        content: SizedBox(
          width: 560,
          child: summary.movements.isEmpty
              ? const Text('لا توجد حركات مطابقة للفترة.')
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: summary.movements.length,
                  itemBuilder: (_, index) {
                    final movement = summary.movements[index];
                    final party = store.findParty(movement.partyId)?.name ??
                        movement.partyId;
                    return ListTile(
                      leading: Icon(
                          movement.type == 'قبض'
                              ? Icons.call_received
                              : Icons.call_made,
                          color: movement.type == 'قبض'
                              ? Colors.green
                              : Colors.red),
                      title: Text(
                          '${isCashDeliveryMovement(store, movement) ? 'مسلمات' : movement.type} · ${money(movement.amount)}'),
                      subtitle: Text(
                          '$party\n${movement.reference} · ${movement.description}'),
                      isThreeLine: true,
                    );
                  },
                ),
        ),
        actions: [
          FilledButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('إغلاق'))
        ],
      ),
    );
  }

  Future<void> _pdf(ReportFilter filter) async {
    try {
      await UnifiedPdfService.share(PdfRequest(
          kind: PdfReportKind.cashReport,
          title: 'تقرير الصناديق وحركات القبض والدفع',
          store: AppStoreScope.of(context),
          filter: filter,
          fileName: 'cash_boxes_receipts_payments_report.pdf'));
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('تعذر إنشاء PDF: $e')));
    }
  }

  Future<void> _excel(ReportFilter filter) async {
    try {
      await CashReportExportService.shareExcel(
          AppStoreScope.of(context), filter);
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('تعذر إنشاء Excel: $e')));
    }
  }
}

class LiquidityReportPage extends StatefulWidget {
  const LiquidityReportPage({super.key});
  @override
  State<LiquidityReportPage> createState() => _LiquidityReportPageState();
}

class _LiquidityReportPageState extends State<LiquidityReportPage> {
  DateTime? from;
  DateTime? to;
  String? partyId;
  String? cashBoxId;
  String movementType = 'الكل';
  final query = TextEditingController();
  final minAmount = TextEditingController();
  final maxAmount = TextEditingController();

  ReportFilter get filter => ReportFilter(
      from: from,
      to: to,
      partyId: partyId,
      cashBoxId: cashBoxId,
      query: query.text,
      movementType: movementType,
      minAmount: double.tryParse(minAmount.text),
      maxAmount: double.tryParse(maxAmount.text));
  String _date(DateTime value) =>
      '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final store = AppStoreScope.of(context);
    final rawReport = CashReportExportService.buildLiquidity(store, filter);
    final report = store.showReportReferences
        ? rawReport
        : rawReport.withoutReferenceColumns();
    final amountIndex = report.headers.indexOf('المبلغ');
    final total = report.rows.fold(
        0.0,
        (sum, row) =>
            sum +
            (amountIndex >= 0 && amountIndex < row.length
                ? (double.tryParse(row[amountIndex]) ?? 0)
                : 0));
    return Scaffold(
        appBar:
            AppBar(title: const Text('حركة السيولة بين الحسابات والصناديق')),
        body: ListView(padding: const EdgeInsets.all(20), children: [
          Card(
              child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text('فلاتر تقرير السيولة',
                            style: TextStyle(fontWeight: FontWeight.w800)),
                        const SizedBox(height: 10),
                        Row(children: [
                          Expanded(
                              child: OutlinedButton.icon(
                                  onPressed: () => _pickDate(true),
                                  icon: const Icon(Icons.date_range),
                                  label: Text(from == null
                                      ? 'من تاريخ'
                                      : _date(from!)))),
                          const SizedBox(width: 8),
                          Expanded(
                              child: OutlinedButton.icon(
                                  onPressed: () => _pickDate(false),
                                  icon: const Icon(Icons.event),
                                  label: Text(
                                      to == null ? 'إلى تاريخ' : _date(to!))))
                        ]),
                        const SizedBox(height: 8),
                        TextField(
                            controller: query,
                            onChanged: (_) => setState(() {}),
                            decoration: const InputDecoration(
                                labelText: 'بحث بالمرجع أو الحساب أو البيان',
                                prefixIcon: Icon(Icons.search))),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String>(
                            initialValue: partyId,
                            decoration: const InputDecoration(
                                labelText: 'الحساب المقابل'),
                            items: [
                              const DropdownMenuItem<String>(
                                  value: null, child: Text('كل الحسابات')),
                              ...store.parties.map((party) => DropdownMenuItem(
                                  value: party.id, child: Text(party.name))),
                              const DropdownMenuItem(
                                  value: 'expenses', child: Text('المصروفات'))
                            ],
                            onChanged: (value) =>
                                setState(() => partyId = value)),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String>(
                            initialValue: cashBoxId,
                            decoration:
                                const InputDecoration(labelText: 'الصندوق'),
                            items: [
                              const DropdownMenuItem<String>(
                                  value: null, child: Text('كل الصناديق')),
                              ...store.cashBoxes.map((box) => DropdownMenuItem(
                                  value: box.id, child: Text(box.name)))
                            ],
                            onChanged: (value) =>
                                setState(() => cashBoxId = value)),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String>(
                            initialValue: movementType,
                            decoration:
                                const InputDecoration(labelText: 'نوع الحركة'),
                            items: const [
                              'الكل',
                              'قبض',
                              'مسلمات',
                              'مصروف',
                              'تحويل',
                              'دفع / تحويل'
                            ]
                                .map((value) => DropdownMenuItem(
                                    value: value, child: Text(value)))
                                .toList(),
                            onChanged: (value) =>
                                setState(() => movementType = value ?? 'الكل')),
                        const SizedBox(height: 8),
                        Row(children: [
                          Expanded(
                              child: TextField(
                                  controller: minAmount,
                                  keyboardType: TextInputType.number,
                                  onChanged: (_) => setState(() {}),
                                  decoration: const InputDecoration(
                                      labelText: 'الحد الأدنى للمبلغ'))),
                          const SizedBox(width: 8),
                          Expanded(
                              child: TextField(
                                  controller: maxAmount,
                                  keyboardType: TextInputType.number,
                                  onChanged: (_) => setState(() {}),
                                  decoration: const InputDecoration(
                                      labelText: 'الحد الأعلى للمبلغ')))
                        ]),
                        TextButton(
                            onPressed: () => setState(() {
                                  from = null;
                                  to = null;
                                  partyId = null;
                                  cashBoxId = null;
                                  movementType = 'الكل';
                                  query.clear();
                                  minAmount.clear();
                                  maxAmount.clear();
                                }),
                            child: const Text('مسح الفلاتر')),
                      ]))),
          const SizedBox(height: 12),
          Card(
              child: ListTile(
                  leading: const Icon(Icons.account_balance_wallet_outlined),
                  title: Text('إجمالي حركة السيولة: ${money(total)}'),
                  subtitle: Text('${report.rows.length} حركة مطابقة للفلاتر'))),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
                child: FilledButton.icon(
                    onPressed: () => _preview(report),
                    icon: const Icon(Icons.preview),
                    label: const Text('معاينة PDF'))),
            const SizedBox(width: 8),
            Expanded(
                child: FilledButton.icon(
                    onPressed: () => _print(report),
                    icon: const Icon(Icons.print),
                    label: const Text('طباعة')))
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
                child: OutlinedButton.icon(
                    onPressed: () => _pdf(report),
                    icon: const Icon(Icons.picture_as_pdf),
                    label: const Text('مشاركة PDF'))),
            const SizedBox(width: 8),
            Expanded(
                child: OutlinedButton.icon(
                    onPressed: () => _excel(report),
                    icon: const Icon(Icons.table_chart),
                    label: const Text('تصدير Excel')))
          ]),
          const SizedBox(height: 16),
          Card(
              child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: DataTable(
                      columns: report.headers
                          .map((header) => DataColumn(label: Text(header)))
                          .toList(),
                      rows: [...report.rows, ...report.totals]
                          .map((row) => DataRow(
                              cells: row
                                  .map((value) => DataCell(Text(value)))
                                  .toList()))
                          .toList()))),
        ]));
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

  PdfRequest _pdfRequest(ReportTable report) => PdfRequest(
        kind: PdfReportKind.singleTable,
        title: report.title,
        store: AppStoreScope.of(context),
        report: report,
        fileName: 'liquidity_report.pdf',
      );

  Future<void> _preview(ReportTable report) async {
    await UnifiedPdfService.preview(context, _pdfRequest(report));
  }

  Future<void> _print(ReportTable report) async {
    await UnifiedPdfService.print(_pdfRequest(report));
  }

  Future<void> _pdf(ReportTable report) async {
    try {
      await UnifiedPdfService.share(_pdfRequest(report));
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('تعذر مشاركة PDF: $error')));
    }
  }

  Future<void> _excel(ReportTable report) async {
    try {
      await ReportExportService.shareSingleExcel(report);
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('تعذر تصدير Excel: $error')));
    }
  }

  @override
  void dispose() {
    query.dispose();
    minAmount.dispose();
    maxAmount.dispose();
    super.dispose();
  }
}

class _SaleSummaryCard extends StatelessWidget {
  const _SaleSummaryCard(
      {required this.sale,
      required this.sellerName,
      required this.customerName,
      required this.onTap,
      required this.onPreviewPdf,
      required this.onPrintPdf,
      required this.onSharePdf,
      required this.onShareJpg});
  final SaleRecord sale;
  final String sellerName;
  final String customerName;
  final VoidCallback onTap;
  final VoidCallback onPreviewPdf;
  final VoidCallback onPrintPdf;
  final VoidCallback onSharePdf;
  final VoidCallback onShareJpg;

  @override
  Widget build(BuildContext context) {
    final statusColor = sale.remaining > 0 ? Colors.orange : Colors.green;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(12)),
                  child: Icon(Icons.receipt_long,
                      color: Theme.of(context).colorScheme.primary)),
              const SizedBox(width: 12),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text('فاتورة بيع · ${sale.id}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 15)),
                    const SizedBox(height: 4),
                    Text(_date(sale.createdAt),
                        style: Theme.of(context).textTheme.bodySmall)
                  ])),
              const SizedBox(width: 8),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(money(sale.net),
                    style: const TextStyle(
                        fontWeight: FontWeight.w900, fontSize: 16)),
                Text('صافي ${AppStore.instance.term('seller')}',
                    style: Theme.of(context).textTheme.bodySmall)
              ]),
            ]),
            const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Divider(height: 1)),
            Row(children: [
              Expanded(
                  child: _PartyCell(
                      icon: Icons.storefront_outlined,
                      label: AppStore.instance.term('seller'),
                      value: sellerName)),
              const SizedBox(width: 12),
              Expanded(
                  child: _PartyCell(
                      icon: Icons.person_outline,
                      label: AppStore.instance.term('customer'),
                      value: customerName))
            ]),
            const SizedBox(height: 14),
            _SaleFinancialSummary(sale: sale),
            const SizedBox(height: 14),
            Row(children: [
              Expanded(
                  child: OutlinedButton.icon(
                      onPressed: onPreviewPdf,
                      icon: const Icon(Icons.preview_outlined),
                      label: const Text('معاينة PDF'))),
              const SizedBox(width: 8),
              Expanded(
                  child: OutlinedButton.icon(
                      onPressed: onPrintPdf,
                      icon: const Icon(Icons.print_outlined),
                      label: const Text('طباعة'))),
              const SizedBox(width: 8),
              IconButton(
                  onPressed: onSharePdf,
                  tooltip: 'مشاركة PDF',
                  icon: const Icon(Icons.share_outlined)),
              IconButton(
                  onPressed: onShareJpg,
                  tooltip: 'مشاركة صورة JPG',
                  icon: const Icon(Icons.image_outlined,
                      color: Color(0xFF25D366))),
            ]),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              _SaleInfoChip(
                  icon: Icons.category_outlined, label: sale.productType),
              _SaleInfoChip(
                  icon: Icons.label_outline,
                  label: displayProductSubtype(sale.productSubtype)),
              _SaleInfoChip(
                  icon: Icons.inventory_2_outlined,
                  label: '${formatWholeDown(sale.quantity)} وحدة'),
              _SaleInfoChip(
                  icon: Icons.sell_outlined,
                  label: 'الوحدة ${money(sale.unitPrice)}'),
              _SaleInfoChip(
                  icon: Icons.payments_outlined,
                  label: 'مدفوع ${money(sale.paid)}'),
              _SaleInfoChip(
                  icon: sale.remaining > 0
                      ? Icons.pending_outlined
                      : Icons.check_circle_outline,
                  label: sale.remaining > 0
                      ? 'متبقي ${money(sale.remaining)}'
                      : 'مسدد بالكامل',
                  color: statusColor),
            ]),
          ]),
        ),
      ),
    );
  }

  String _date(DateTime value) =>
      '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')} ${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';
}

class _SaleFinancialSummary extends StatelessWidget {
  const _SaleFinancialSummary({required this.sale});
  final SaleRecord sale;

  Widget _metric(BuildContext context, String label, String value,
      {Color? color}) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: Theme.of(context)
              .colorScheme
              .surfaceContainerHighest
              .withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(label,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 3),
            Text(value,
                textAlign: TextAlign.center,
                style: TextStyle(fontWeight: FontWeight.w800, color: color)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          _metric(context, 'قيمة المنتج', money(sale.gross)),
          const SizedBox(width: 8),
          _metric(context, 'مديونية العميل', money(sale.buyerTotal),
              color: Colors.red.shade700),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          _metric(context, 'استحقاق ${AppStore.instance.term('seller')}',
              money(sale.net),
              color: Colors.blue.shade700),
          const SizedBox(width: 8),
          _metric(context, 'المدفوع', money(sale.paid),
              color: Colors.green.shade700),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          _metric(context, 'صلحة ${AppStore.instance.term('seller')}',
              money(sale.fees)),
          const SizedBox(width: 8),
          _metric(context, 'صلحة العميل', money(sale.customerFee)),
        ]),
      ],
    );
  }
}

class _PartyCell extends StatelessWidget {
  const _PartyCell(
      {required this.icon, required this.label, required this.value});
  final IconData icon;
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Row(children: [
        Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary),
        const SizedBox(width: 8),
        Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          Text(value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700))
        ]))
      ]);
}

class _SaleInfoChip extends StatelessWidget {
  const _SaleInfoChip({required this.icon, required this.label, this.color});
  final IconData icon;
  final String label;
  final Color? color;
  @override
  Widget build(BuildContext context) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
          color:
              (color ?? Theme.of(context).colorScheme.surfaceContainerHighest)
                  .withValues(alpha: .75),
          borderRadius: BorderRadius.circular(20)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon,
            size: 16,
            color: color ?? Theme.of(context).colorScheme.onSurfaceVariant),
        const SizedBox(width: 5),
        Text(label,
            style: TextStyle(
                fontSize: 12,
                color: color,
                fontWeight: color == null ? FontWeight.w500 : FontWeight.w700))
      ]));
}

class _PartyBalanceBadge extends StatelessWidget {
  const _PartyBalanceBadge({required this.summary});
  final PartyAccountSummary summary;

  @override
  Widget build(BuildContext context) {
    final balance = summary.netBalance;
    final color = balance > 0.005
        ? Colors.red.shade700
        : balance < -0.005
            ? Colors.green.shade700
            : Theme.of(context).colorScheme.onSurfaceVariant;
    final netLabel = balance > 0.005
        ? 'الرصيد: عليه ${money(balance)}'
        : balance < -0.005
            ? 'الرصيد: له ${money(balance.abs())}'
            : 'الرصيد: متوازن';
    Widget metric(String label, double value, Color metricColor) => Expanded(
          child: Column(children: [
            Text(label,
                style: TextStyle(
                    fontSize: 11,
                    color: metricColor,
                    fontWeight: FontWeight.w700)),
            const SizedBox(height: 3),
            Text(money(value),
                style: TextStyle(
                    fontSize: 12,
                    color: metricColor,
                    fontWeight: FontWeight.w900)),
          ]),
        );
    return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
            color: color.withValues(alpha: .08),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: color.withValues(alpha: .18))),
        child: Column(children: [
          Row(children: [
            metric('إجمالي له', summary.owedToParty, Colors.green.shade700),
            const VerticalDivider(width: 16),
            metric('إجمالي عليه', summary.owedByParty, Colors.red.shade700),
            const VerticalDivider(width: 16),
            metric('الصافي', balance.abs(), color),
          ]),
          const SizedBox(height: 5),
          Text(netLabel,
              textAlign: TextAlign.center,
              style: TextStyle(color: color, fontWeight: FontWeight.w900)),
        ]));
  }
}

Future<bool> _confirmDelete(BuildContext context, String title) async =>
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

Future<String?> _quickAddAccount(BuildContext context,
    {required String role, String initialName = ''}) async {
  final name = TextEditingController(text: initialName);
  final phone = TextEditingController();
  final address = TextEditingController();
  final formKey = GlobalKey<FormState>();
  final roleLabel = role == 'seller' ? 'رعوي' : 'عميل';
  String? createdId;
  await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
              title: Text('إضافة $roleLabel سريع'),
              content: Form(
                  key: formKey,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    TextFormField(
                        controller: name,
                        autofocus: true,
                        decoration:
                            InputDecoration(labelText: 'اسم $roleLabel'),
                        validator: (value) =>
                            value == null || value.trim().isEmpty
                                ? 'الاسم مطلوب'
                                : null),
                    TextField(
                        controller: phone,
                        keyboardType: TextInputType.phone,
                        decoration:
                            const InputDecoration(labelText: 'رقم الهاتف')),
                    TextField(
                        controller: address,
                        decoration:
                            const InputDecoration(labelText: 'العنوان')),
                    const SizedBox(height: 8),
                    Text(
                        'سيتم إنشاء حساب من نوع $roleLabel فقط بعد تأكيد الحفظ.',
                        style: Theme.of(context).textTheme.bodySmall)
                  ])),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(dialogContext),
                    child: const Text('إلغاء')),
                FilledButton.icon(
                    onPressed: () async {
                      if (!formKey.currentState!.validate()) return;
                      final confirmed = await showDialog<bool>(
                          context: dialogContext,
                          builder: (confirmContext) => AlertDialog(
                                  title: const Text('تأكيد إضافة الحساب'),
                                  content: Text(
                                      'هل تريد إضافة الحساب ${name.text.trim()} كـ $roleLabel؟'),
                                  actions: [
                                    TextButton(
                                        onPressed: () => Navigator.pop(
                                            confirmContext, false),
                                        child: const Text('مراجعة')),
                                    FilledButton(
                                        onPressed: () =>
                                            Navigator.pop(confirmContext, true),
                                        child: const Text('نعم، إضافة'))
                                  ]));
                      if (confirmed != true) return;
                      if (!context.mounted) return;
                      try {
                        final store = AppStoreScope.of(context);
                        await store.addParty(
                            name: name.text.trim(),
                            phone: phone.text.trim(),
                            address: address.text.trim(),
                            roles: {role});
                        createdId = store.parties
                            .lastWhere((party) =>
                                party.name.trim() == name.text.trim() &&
                                party.phone.trim() == phone.text.trim())
                            .id;
                        if (dialogContext.mounted) Navigator.pop(dialogContext);
                      } catch (error) {
                        if (context.mounted)
                          ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text(error.toString())));
                      }
                    },
                    icon: const Icon(Icons.save),
                    label: const Text('حفظ بعد التأكيد'))
              ]));
  name.dispose();
  phone.dispose();
  address.dispose();
  return createdId;
}

class CombinedFinanceReportPage extends StatefulWidget {
  const CombinedFinanceReportPage({super.key});
  @override
  State<CombinedFinanceReportPage> createState() =>
      _CombinedFinanceReportPageState();
}

class _CombinedFinanceReportPageState extends State<CombinedFinanceReportPage> {
  DateTime? from;
  DateTime? to;
  ReportFilter get filter => ReportFilter(from: from, to: to);

  @override
  Widget build(BuildContext context) {
    final store = AppStoreScope.of(context);
    final raw = CashReportExportService.buildCombinedFinance(store, filter);
    final report =
        store.showReportReferences ? raw : raw.withoutReferenceColumns();
    final debitIndex = report.headers.indexOf('مدين');
    final creditIndex = report.headers.indexOf('دائن');
    final debit = report.rows.fold(
        0.0,
        (sum, row) =>
            sum +
            (debitIndex >= 0 && debitIndex < row.length
                ? double.tryParse(row[debitIndex]) ?? 0
                : 0));
    final credit = report.rows.fold(
        0.0,
        (sum, row) =>
            sum +
            (creditIndex >= 0 && creditIndex < row.length
                ? double.tryParse(row[creditIndex]) ?? 0
                : 0));
    return Scaffold(
        appBar: AppBar(title: const Text('التقرير المالي الموحد')),
        body: ListView(padding: const EdgeInsets.all(20), children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('تحديد فترة التقرير',
                      style: TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(
                        child: OutlinedButton.icon(
                            onPressed: () => _pickDate(true),
                            icon: const Icon(Icons.date_range),
                            label: Text(
                                from == null ? 'من تاريخ' : _date(from!)))),
                    const SizedBox(width: 8),
                    Expanded(
                        child: OutlinedButton.icon(
                            onPressed: () => _pickDate(false),
                            icon: const Icon(Icons.event),
                            label:
                                Text(to == null ? 'إلى تاريخ' : _date(to!)))),
                  ]),
                  TextButton(
                      onPressed: () => setState(() {
                            from = null;
                            to = null;
                          }),
                      child: const Text('كل الفترة')),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
              child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(children: [
                    Text('عدد الحركات: ${report.rows.length}',
                        style: const TextStyle(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 8),
                    Row(children: [
                      Expanded(
                          child: _ReportCard(
                              label: 'إجمالي المدين',
                              value: money(debit),
                              icon: Icons.arrow_downward)),
                      const SizedBox(width: 8),
                      Expanded(
                          child: _ReportCard(
                              label: 'إجمالي الدائن',
                              value: money(credit),
                              icon: Icons.arrow_upward))
                    ]),
                    const SizedBox(height: 12),
                    _BalanceTripleCard(debit: debit, credit: credit),
                  ]))),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
                child: FilledButton.icon(
                    onPressed: () => _preview(report),
                    icon: const Icon(Icons.preview),
                    label: const Text('معاينة PDF'))),
            const SizedBox(width: 8),
            Expanded(
                child: FilledButton.icon(
                    onPressed: () => _print(report),
                    icon: const Icon(Icons.print),
                    label: const Text('طباعة')))
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
                child: OutlinedButton.icon(
                    onPressed: () => _sharePdf(report),
                    icon: const Icon(Icons.picture_as_pdf),
                    label: const Text('مشاركة PDF'))),
            const SizedBox(width: 8),
            Expanded(
                child: OutlinedButton.icon(
                    onPressed: () => _shareExcel(report),
                    icon: const Icon(Icons.table_chart),
                    label: const Text('تصدير Excel')))
          ]),
          const SizedBox(height: 14),
          Card(
              child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: DataTable(
                      columns: report.headers
                          .map((header) => DataColumn(label: Text(header)))
                          .toList(),
                      rows: [...report.rows, ...report.totals]
                          .map((row) => DataRow(
                              cells: row
                                  .map((value) => DataCell(Text(value)))
                                  .toList()))
                          .toList()))),
        ]));
  }

  String _date(DateTime value) =>
      '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';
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

  PdfRequest _pdfRequest(ReportTable report) => PdfRequest(
        kind: PdfReportKind.singleTable,
        title: report.title,
        store: AppStoreScope.of(context),
        report: report,
        fileName: 'combined_finance_report.pdf',
      );

  Future<void> _preview(ReportTable report) async {
    await UnifiedPdfService.preview(context, _pdfRequest(report));
  }

  Future<void> _print(ReportTable report) async {
    await UnifiedPdfService.print(_pdfRequest(report));
  }

  Future<void> _sharePdf(ReportTable report) async {
    await UnifiedPdfService.share(_pdfRequest(report));
  }

  Future<void> _shareExcel(ReportTable report) async {
    await ReportExportService.shareSingleExcel(report);
  }
}

class DailyPartyCardsPage extends StatefulWidget {
  const DailyPartyCardsPage({super.key});
  @override
  State<DailyPartyCardsPage> createState() => _DailyPartyCardsPageState();
}

class _DailyPartyCardsPageState extends State<DailyPartyCardsPage> {
  String role = 'customer';
  DateTime? from;
  DateTime? to;

  @override
  Widget build(BuildContext context) {
    final label = role == 'seller'
        ? AppStore.instance.term('sellerPlural')
        : AppStore.instance.term('customerPlural');
    return Scaffold(
      appBar: AppBar(
          title: Text(
              'البطاقات اليومية لـ${AppStore.instance.term('customerPlural')} و${AppStore.instance.term('sellerPlural')}')),
      body: ListView(padding: const EdgeInsets.all(18), children: [
        Card(
            child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text('نوع التقرير',
                          style: TextStyle(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                          initialValue: role,
                          decoration: const InputDecoration(
                              labelText: 'تجميع البطاقات حسب'),
                          items: [
                            DropdownMenuItem(
                                value: 'customer',
                                child:
                                    Text(AppStore.instance.term('customer'))),
                            DropdownMenuItem(
                                value: 'seller',
                                child: Text(
                                    AppStore.instance.term('sellerPlural')))
                          ],
                          onChanged: (value) =>
                              setState(() => role = value ?? role)),
                      const SizedBox(height: 12),
                      const Text('الفترة الزمنية',
                          style: TextStyle(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 8),
                      Row(children: [
                        Expanded(
                            child: OutlinedButton(
                                onPressed: () => _pickDate(true),
                                child: Text(
                                    from == null ? 'من تاريخ' : _date(from!)))),
                        const SizedBox(width: 8),
                        Expanded(
                            child: OutlinedButton(
                                onPressed: () => _pickDate(false),
                                child: Text(
                                    to == null ? 'إلى تاريخ' : _date(to!))))
                      ]),
                      TextButton(
                          onPressed: () => setState(() {
                                from = null;
                                to = null;
                              }),
                          child: const Text('كل الفترة')),
                    ]))),
        const SizedBox(height: 12),
        Text(
            'سيتم إنشاء بطاقة مستقلة لكل يوم تحتوي على تفاصيل $label والأنواع والكميات والأسعار والإجماليات.',
            style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 12),
        FilledButton.icon(
            onPressed: () => _preview(),
            icon: const Icon(Icons.preview),
            label: Text('معاينة بطاقات $label اليومية')),
        const SizedBox(height: 8),
        OutlinedButton.icon(
            onPressed: () => _share(),
            icon: const Icon(Icons.share),
            label: Text('مشاركة تقرير $label PDF')),
      ]),
    );
  }

  String _date(DateTime value) =>
      '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';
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

  PdfRequest _pdfRequest() {
    final store = AppStoreScope.of(context);
    final label = role == 'seller'
        ? AppStore.instance.term('sellerPlural')
        : AppStore.instance.term('customerPlural');
    return PdfRequest(
      kind: PdfReportKind.dailyPartyCards,
      title: 'بطاقات $label اليومية',
      store: store,
      role: role,
      filter: ReportFilter(from: from, to: to),
      fileName: 'daily_party_cards_$role.pdf',
    );
  }

  Future<void> _preview() async {
    await UnifiedPdfService.preview(context, _pdfRequest());
  }

  Future<void> _share() async {
    try {
      await UnifiedPdfService.share(_pdfRequest());
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('تعذر مشاركة التقرير: $error')));
    }
  }
}

class DailyClosingPage extends StatefulWidget {
  const DailyClosingPage({super.key});
  @override
  State<DailyClosingPage> createState() => _DailyClosingPageState();
}

class _DailyClosingPageState extends State<DailyClosingPage> {
  DateTime _date = DateTime.now();
  DailyClosingSnapshot? _snapshot;
  bool _loading = false;
  bool _closing = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final value = await DailyClosingService.instance.load(_date);
      if (!mounted) return;
      setState(() => _snapshot = value);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      initialDate: _date,
    );
    if (picked == null) return;
    setState(() => _date = picked);
    await _load();
  }

  Future<void> _closeDay() async {
    final snapshot = _snapshot;
    if (snapshot == null || _closing) return;
    if (!snapshot.isBalanced) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('لا يمكن اعتماد اليوم قبل معالجة فرق المدين والدائن')));
      return;
    }
    final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('اعتماد الإقفال اليومي'),
            content: Text(
                'سيتم اعتماد يوم ${snapshot.range.dateKey} ومنع تكرار الإقفال. هل تريد المتابعة؟'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('إلغاء')),
              FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: const Text('اعتماد')),
            ],
          ),
        ) ??
        false;
    if (!confirmed) return;
    setState(() => _closing = true);
    try {
      await DailyClosingService.instance.close(snapshot, 'local-user');
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('تم اعتماد الإقفال اليومي بنجاح')));
      }
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$error')));
    } finally {
      if (mounted) setState(() => _closing = false);
    }
  }

  Widget _metric(String title, double value) => Card(
        child: ListTile(
          title: Text(title),
          trailing: Text(money(value),
              style: const TextStyle(fontWeight: FontWeight.w900)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final s = _snapshot;
    return Scaffold(
      appBar: AppBar(title: const Text('الإقفال اليومي')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(children: [
            Expanded(
                child: OutlinedButton.icon(
                    onPressed: _pickDate,
                    icon: const Icon(Icons.calendar_month),
                    label: Text('${_date.year}-${_date.month}-${_date.day}'))),
            const SizedBox(width: 8),
            IconButton(
                onPressed: _loading ? null : _load,
                icon: const Icon(Icons.refresh)),
          ]),
          if (_loading) const LinearProgressIndicator(),
          if (_error != null)
            Card(
                child: Padding(
                    padding: const EdgeInsets.all(12), child: Text(_error!))),
          if (s != null) ...[
            Card(
                child: ListTile(
                    leading: Icon(
                        s.status == 'closed' ? Icons.lock : Icons.lock_open),
                    title: Text(
                        'الحالة: ${s.status == 'closed' ? 'مقفل' : 'مفتوح'}'),
                    subtitle: Text('الفترة: ${s.range.dateKey}'))),
            _metric('إجمالي المبيعات', s.gross),
            _metric('صافي المبيعات', s.net),
            _metric('المقبوضات', s.received),
            _metric('المدفوعات', s.paid),
            _metric('المصروفات', s.expenses),
            _metric('الضرائب', s.taxTotal),
            Card(
                child: ListTile(
                    title: const Text('التوازن المحاسبي'),
                    subtitle: Text(
                        'المدين: ${money(s.debit)}\nالدائن: ${money(s.credit)}'),
                    trailing: Icon(
                        s.isBalanced ? Icons.check_circle : Icons.error,
                        color: s.isBalanced ? Colors.green : Colors.red))),
            const SizedBox(height: 8),
            if (s.status != 'closed')
              FilledButton.icon(
                  onPressed: _closing || !s.isBalanced ? null : _closeDay,
                  icon: const Icon(Icons.lock),
                  label:
                      Text(_closing ? 'جارٍ الاعتماد...' : 'اعتماد الإقفال')),
            const SizedBox(height: 12),
            const Text('أرصدة الصناديق',
                style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18)),
            ...s.boxes.map(
              (box) => Card(
                child: ListTile(
                  title: Text('${box['name']}'),
                  subtitle: Text(
                    'قبض: ${money((box['received'] as num?)?.toDouble() ?? 0)}\\n'
                    'صرف: ${money((box['paid'] as num?)?.toDouble() ?? 0)}',
                  ),
                  trailing: Text(money(
                    ((box['opening_balance'] as num?)?.toDouble() ?? 0) +
                        ((box['received'] as num?)?.toDouble() ?? 0) -
                        ((box['paid'] as num?)?.toDouble() ?? 0),
                  )),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ManualMovementList extends StatefulWidget {
  const _ManualMovementList();

  @override
  State<_ManualMovementList> createState() => _ManualMovementListState();
}

class _ManualMovementListState extends State<_ManualMovementList> {
  static const _batchSize = 30;
  int _visibleLimit = _batchSize;

  String _name(AppStore store, String id) {
    final party = store.findParty(id);
    if (party != null) return party.name;
    if (id == 'broker_income') return 'صاحب النظام';
    if (id == 'taxes') return 'حساب الضرائب';
    if (id == 'expenses') return 'حساب المصروفات العام';
    if (id.startsWith('expense:')) return 'مصروفات: ${id.substring(8)}';
    if (id.startsWith('cash:')) {
      final box = store.cashBoxes
          .where((item) => item.id == id.substring(5))
          .firstOrNull;
      return box == null ? 'صندوق' : 'صندوق: ${box.name}';
    }
    return id;
  }

  @override
  Widget build(BuildContext context) {
    final store = AppStoreScope.of(context);
    final total = store.movements.length;
    if (total == 0) return const SizedBox.shrink();
    final visibleCount = total < _visibleLimit ? total : _visibleLimit;
    final visible = <AccountMovement>[
      for (var index = 0; index < visibleCount; index++)
        store.movements[total - 1 - index],
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...visible.map((movement) => Card(
              child: ListTile(
                leading: const Icon(Icons.compare_arrows),
                title: Text(
                    '${_name(store, movement.fromPartyId)} ← ${_name(store, movement.toPartyId)} · ${money(movement.amount)}'),
                subtitle: Text('${movement.kind}\n${movement.description}'),
                isThreeLine: true,
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline, color: Colors.red),
                  onPressed: () async {
                    if (await _confirmDelete(context, 'حذف الحركة؟')) {
                      await store.deleteMovement(movement.id);
                    }
                  },
                ),
              ),
            )),
        if (visibleCount < total)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: OutlinedButton.icon(
              onPressed: () => setState(() => _visibleLimit += _batchSize),
              icon: const Icon(Icons.expand_more),
              label: Text('عرض المزيد (${total - visibleCount})'),
            ),
          ),
      ],
    );
  }
}

class _JournalGroupCard extends StatefulWidget {
  const _JournalGroupCard({
    super.key,
    required this.kind,
    required this.dayLabel,
    required this.createdAt,
    required this.debit,
    required this.credit,
    required this.balanced,
    required this.lines,
  });

  final String kind;
  final String dayLabel;
  final DateTime createdAt;
  final double debit;
  final double credit;
  final bool balanced;
  final List<LedgerEntry> lines;

  @override
  State<_JournalGroupCard> createState() => _JournalGroupCardState();
}

class _JournalGroupCardState extends State<_JournalGroupCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final statusColor = widget.balanced ? Colors.green : Colors.red;
    return Card(
      child: Column(
        children: [
          ListTile(
            onTap: () => setState(() => _expanded = !_expanded),
            leading: Icon(
                widget.kind == 'رصيد افتتاحي'
                    ? Icons.start
                    : Icons.receipt_long_outlined,
                size: 22),
            title: Text('${widget.kind} · ${widget.dayLabel}',
                style: const TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text(
                '${widget.dayLabel}\nمدين: ${money(widget.debit)} — دائن: ${money(widget.credit)}'),
            trailing: Icon(
              _expanded ? Icons.expand_less : Icons.expand_more,
              color: statusColor,
            ),
          ),
          if (_expanded) ...[
            const Divider(height: 1),
            ...widget.lines.map((line) => ListTile(
                  dense: true,
                  title: Text(line.accountId),
                  subtitle: Text(line.description),
                  trailing: Text(line.debit > 0
                      ? 'مدين ${money(line.debit)}'
                      : 'دائن ${money(line.credit)}'),
                )),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Align(
                alignment: Alignment.centerRight,
                child: Text(
                  widget.balanced ? 'القيد متوازن' : 'القيد يحتاج مراجعة',
                  style: TextStyle(
                      color: statusColor, fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _AutomaticJournalList extends StatefulWidget {
  const _AutomaticJournalList();

  @override
  State<_AutomaticJournalList> createState() => _AutomaticJournalListState();
}

class _AutomaticJournalListState extends State<_AutomaticJournalList> {
  String _filter = 'الكل';
  List<MapEntry<String, List<LedgerEntry>>> _groups = const [];
  bool _loading = true;
  bool _scheduled = false;
  int _reloadGeneration = 0;
  static const _initialVisibleGroups = 20;
  static const _visibleGroupStep = 20;
  int _visibleLimit = _initialVisibleGroups;

  @override
  void initState() {
    super.initState();
    LedgerStore.instance.addListener(_scheduleReload);
    _scheduleReload();
  }

  @override
  void dispose() {
    LedgerStore.instance.removeListener(_scheduleReload);
    super.dispose();
  }

  void _scheduleReload() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      _reloadGroups();
    });
  }

  Future<void> _reloadGroups() async {
    if (!mounted) return;
    final generation = ++_reloadGeneration;
    setState(() => _loading = true);
    final snapshot =
        List<LedgerEntry>.of(LedgerStore.instance.entries.reversed);
    final grouped = <String, List<LedgerEntry>>{};
    var firstBatchPublished = false;
    for (var index = 0; index < snapshot.length; index++) {
      final entry = snapshot[index];
      final kind = _kind(entry.reference, entry.description);
      if (_filter == 'الكل' || kind == _filter) {
        final date = entry.createdAt.toLocal();
        final day =
            '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
        final groupKey = '$day|$kind';
        grouped.putIfAbsent(groupKey, () => <LedgerEntry>[]).add(entry);
      }
      if (index % 300 == 299) {
        if (!firstBatchPublished && grouped.isNotEmpty) {
          firstBatchPublished = true;
          if (!mounted || generation != _reloadGeneration) return;
          setState(() {
            _groups = grouped.entries.toList(growable: false);
            _visibleLimit = _initialVisibleGroups;
            _loading = false;
          });
        }
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted || generation != _reloadGeneration) return;
      }
    }
    if (!mounted || generation != _reloadGeneration) return;
    setState(() {
      _groups = grouped.entries.toList(growable: false);
      _visibleLimit = _initialVisibleGroups;
      _loading = false;
    });
  }

  String _kind(String reference, String description) {
    if (reference.startsWith('OPENING-')) return 'رصيد افتتاحي';
    if (reference.startsWith('SALE-') || description.contains('بيع'))
      return 'بيع';
    if (reference.startsWith('PAYMENT-') || description.contains('دفعة'))
      return 'دفعة';
    if (reference.startsWith('EXPENSE-') || description.contains('مصروف'))
      return 'مصروف';
    if (reference.startsWith('RETURN-') || description.contains('مرتجع'))
      return 'مرتجع';
    return 'قيد يومي';
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Card(
          child: Padding(
              padding: EdgeInsets.all(18),
              child: Center(child: CircularProgressIndicator())));
    }
    if (_groups.isEmpty) {
      return const Card(
          child: Padding(
              padding: EdgeInsets.all(18),
              child: Text('لا توجد قيود يومية ظاهرة.')));
    }
    final visibleGroups = _groups.take(_visibleLimit).toList(growable: false);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      DropdownButtonFormField<String>(
        initialValue: _filter,
        decoration: const InputDecoration(labelText: 'فلترة نوع القيد'),
        items: const [
          DropdownMenuItem(value: 'الكل', child: Text('كل القيود')),
          DropdownMenuItem(value: 'بيع', child: Text('المبيعات')),
          DropdownMenuItem(value: 'دفعة', child: Text('الدفعات')),
          DropdownMenuItem(value: 'مصروف', child: Text('المصروفات')),
          DropdownMenuItem(value: 'مرتجع', child: Text('المرتجعات')),
          DropdownMenuItem(
              value: 'رصيد افتتاحي', child: Text('الأرصدة الافتتاحية')),
          DropdownMenuItem(value: 'قيد يومي', child: Text('القيود اليدوية')),
        ],
        onChanged: (value) {
          final next = value ?? 'الكل';
          if (next == _filter) return;
          setState(() => _filter = next);
          _scheduleReload();
        },
      ),
      const SizedBox(height: 10),
      ...visibleGroups.map((group) {
        final lines = group.value;
        final debit = lines.fold<double>(0, (sum, e) => sum + e.debit);
        final credit = lines.fold<double>(0, (sum, e) => sum + e.credit);
        final first = lines.first;
        final kind = _kind(first.reference, first.description);
        final dayLabel = group.key.split('|').first;
        final balanced = (debit - credit).abs() <= 0.005;
        return _JournalGroupCard(
          key: ValueKey(group.key),
          kind: kind,
          dayLabel: dayLabel,
          createdAt: first.createdAt,
          debit: debit,
          credit: credit,
          balanced: balanced,
          lines: lines,
        );
      }),
      if (_visibleLimit < _groups.length)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: OutlinedButton.icon(
            onPressed: () => setState(() => _visibleLimit += _visibleGroupStep),
            icon: const Icon(Icons.expand_more),
            label: Text('عرض المزيد (${_groups.length - _visibleLimit})'),
          ),
        ),
    ]);
  }
}

class MonthlyFinancialReportPage extends StatefulWidget {
  const MonthlyFinancialReportPage({super.key});
  @override
  State<MonthlyFinancialReportPage> createState() =>
      _MonthlyFinancialReportPageState();
}

class _MonthlyFinancialReportPageState
    extends State<MonthlyFinancialReportPage> {
  late DateTime _month;
  bool _pdfBusy = false;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _month = DateTime(now.year, now.month);
    SalesUpdateHub.instance.addListener(_onDataChanged);
    PaymentUpdateHub.instance.addListener(_onDataChanged);
    AdvancedStore.instance.addListener(_onDataChanged);
  }

  void _onDataChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    SalesUpdateHub.instance.removeListener(_onDataChanged);
    PaymentUpdateHub.instance.removeListener(_onDataChanged);
    AdvancedStore.instance.removeListener(_onDataChanged);
    super.dispose();
  }

  Future<void> _pickMonth() async {
    final value = await showDatePicker(
      context: context,
      initialDate: _month,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      helpText: 'اختر أي يوم من الشهر المطلوب',
    );
    if (value != null)
      setState(() => _month = DateTime(value.year, value.month));
  }

  ReportTable _monthlyReport(
      AppStore app, DateTime currentMonth, DateTime previousMonth) {
    final current = _snapshot(app, currentMonth);
    final previous = _snapshot(app, previousMonth);
    String value(double amount) => '${formatWholeDown(amount)} ${app.currency}';
    String change(double amount) =>
        '${formatWholeDown(amount)} ${app.currency}';
    String percent(double currentValue, double previousValue) {
      if (previousValue == 0) return currentValue == 0 ? '0.0%' : 'جديد';
      return '${formatWholeDown((currentValue - previousValue) / previousValue.abs() * 100)}%';
    }

    final metrics = <(String, double, double)>[
      ('المبيعات', current.gross, previous.gross),
      ('الدفعات المحصلة', current.paid, previous.paid),
      ('المصروفات', current.expenses, previous.expenses),
      ('الضرائب', current.taxes, previous.taxes),
      ('العمولات', current.fees, previous.fees),
      ('صافي دخل الوسيط', current.net, previous.net),
    ];
    return ReportTable(
      title: 'التقرير المالي الشهري ${currentMonth.month}/${currentMonth.year}',
      headers: const [
        'المؤشر',
        'الشهر الحالي',
        'الشهر السابق',
        'الفرق',
        'التغير'
      ],
      rows: metrics
          .map((metric) => [
                metric.$1,
                value(metric.$2),
                value(metric.$3),
                change(metric.$2 - metric.$3),
                percent(metric.$2, metric.$3),
              ])
          .toList(),
      totals: [
        [
          'عدد العمليات',
          '${current.salesCount + current.paymentsCount + current.expensesCount}',
          '${previous.salesCount + previous.paymentsCount + previous.expensesCount}',
          '',
          '',
        ],
      ],
    );
  }

  Future<void> _openMonthlyPdf({required bool share}) async {
    if (_pdfBusy) return;
    setState(() => _pdfBusy = true);
    try {
      final app = AppStoreScope.of(context);
      final previousMonth = DateTime(_month.year, _month.month - 1);
      final request = PdfRequest(
        kind: PdfReportKind.singleTable,
        title: 'التقرير المالي الشهري',
        store: app,
        report: _monthlyReport(app, _month, previousMonth),
        fileName: 'monthly_financial_report_${_month.year}_${_month.month}.pdf',
      );
      if (share) {
        await UnifiedPdfService.share(request);
      } else {
        await UnifiedPdfService.preview(context, request);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر تجهيز التقرير المالي الشهري: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _pdfBusy = false);
    }
  }

  _MonthlySnapshot _snapshot(AppStore app, DateTime month) {
    bool inRange(DateTime date) =>
        !date.isBefore(month) &&
        date.isBefore(DateTime(month.year, month.month + 1));
    final sales = app.sales.where((s) => !s.voided && inRange(s.createdAt));
    final payments = app.payments.where((p) => inRange(p.createdAt));
    final expenses =
        AdvancedStore.instance.expenses.where((e) => inRange(e.createdAt));
    final gross = sales.fold<double>(0, (sum, s) => sum + s.gross);
    final taxes = sales.fold<double>(0, (sum, s) => sum + s.taxes);
    final fees =
        sales.fold<double>(0, (sum, s) => sum + s.fees + s.customerFee);
    final manualTaxes = app.dailyTaxes
        .where((tax) => inRange(tax.createdAt))
        .fold<double>(0, (sum, tax) => sum + tax.amount);
    final paid = payments.fold<double>(0, (sum, p) => sum + p.amount);
    final expensesTotal = expenses.fold<double>(0, (sum, e) => sum + e.amount);
    return _MonthlySnapshot(
        gross: gross,
        paid: paid,
        expenses: expensesTotal,
        taxes: taxes,
        fees: fees,
        net: calculateBrokerNetIncome(
          commissionIncome: fees,
          operatingTaxes: manualTaxes,
          expenses: expensesTotal,
        ),
        salesCount: sales.length,
        paymentsCount: payments.length,
        expensesCount: expenses.length);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppStoreScope.of(context);
    final current = _snapshot(app, _month);
    final previousMonth = DateTime(_month.year, _month.month - 1);
    final previous = _snapshot(app, previousMonth);
    final gross = current.gross;
    final taxes = current.taxes;
    final fees = current.fees;
    final paid = current.paid;
    final expensesTotal = current.expenses;
    final net = current.net;
    final currency = app.currency;
    return Scaffold(
      appBar: AppBar(title: const Text('التقرير المالي الشهري'), actions: [
        IconButton(
            onPressed: _pdfBusy ? null : () => _openMonthlyPdf(share: false),
            tooltip: 'معاينة PDF',
            icon: const Icon(Icons.preview_outlined)),
        IconButton(
            onPressed: _pdfBusy ? null : () => _openMonthlyPdf(share: true),
            tooltip: 'مشاركة PDF',
            icon: const Icon(Icons.share_outlined)),
        IconButton(
            onPressed: _pickMonth,
            tooltip: 'اختيار الشهر',
            icon: const Icon(Icons.calendar_month))
      ]),
      body: ListView(padding: const EdgeInsets.all(18), children: [
        if (_pdfBusy) const LinearProgressIndicator(minHeight: 3),
        Card(
            child: ListTile(
                leading: const Icon(Icons.calendar_today),
                title: Text('شهر ${_month.month}/${_month.year}',
                    style: const TextStyle(fontWeight: FontWeight.w900)),
                subtitle: const Text('اضغط لاختيار شهر آخر'),
                onTap: _pickMonth)),
        const SizedBox(height: 12),
        Wrap(spacing: 10, runSpacing: 10, children: [
          _MonthlyMetric(
              label: 'إجمالي المبيعات',
              value: money(gross),
              icon: Icons.trending_up,
              color: Colors.teal),
          _MonthlyMetric(
              label: 'الدفعات المحصلة',
              value: money(paid),
              icon: Icons.payments,
              color: Colors.blue),
          _MonthlyMetric(
              label: 'المصروفات',
              value: money(expensesTotal),
              icon: Icons.money_off,
              color: Colors.red),
          _MonthlyMetric(
              label: 'الضرائب',
              value: money(taxes),
              icon: Icons.percent,
              color: Colors.orange),
          _MonthlyMetric(
              label: 'العمولات',
              value: money(fees),
              icon: Icons.account_balance_wallet,
              color: Colors.purple),
          _MonthlyMetric(
              label: 'صافي النتيجة',
              value: money(net),
              icon: net >= 0 ? Icons.arrow_upward : Icons.arrow_downward,
              color: net >= 0 ? Colors.green : Colors.red),
        ]),
        const SizedBox(height: 16),
        _MonthlyComparisonCard(
            current: current,
            previous: previous,
            currentMonth: _month,
            previousMonth: previousMonth,
            currency: currency),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
              child: OutlinedButton.icon(
                  onPressed:
                      _pdfBusy ? null : () => _openMonthlyPdf(share: false),
                  icon: const Icon(Icons.preview_outlined),
                  label: const Text('معاينة PDF'))),
          const SizedBox(width: 8),
          Expanded(
              child: FilledButton.icon(
                  onPressed:
                      _pdfBusy ? null : () => _openMonthlyPdf(share: true),
                  icon: const Icon(Icons.share_outlined),
                  label: const Text('مشاركة PDF'))),
        ]),
        const SizedBox(height: 16),
        Card(
            child: Column(children: [
          ListTile(
              leading: const Icon(Icons.receipt_long),
              title: const Text('عدد المبيعات'),
              trailing: Text('${current.salesCount}')),
          ListTile(
              leading: const Icon(Icons.payments_outlined),
              title: const Text('عدد الدفعات'),
              trailing: Text('${current.paymentsCount}')),
          ListTile(
              leading: const Icon(Icons.money_off_csred_outlined),
              title: const Text('عدد المصروفات'),
              trailing: Text('${current.expensesCount}')),
          ListTile(
              leading: const Icon(Icons.calculate_outlined),
              title: const Text('معادلة صافي النتيجة'),
              subtitle: Text(
                  'المبيعات − العمولات − الضرائب − المصروفات = ${formatWholeDown(net)} $currency')),
        ])),
        const SizedBox(height: 16),
        Card(
            child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text('ملاحظات التقرير',
                          style: TextStyle(fontWeight: FontWeight.w900)),
                      const SizedBox(height: 8),
                      Text(
                          'يشمل التقرير العمليات الفعلية غير الملغاة داخل الشهر المحدد. يمكن مقارنة إجمالي المبيعات مع القيود اليومية من شاشة الحسابات والحركات.'),
                    ]))),
      ]),
    );
  }
}

class _MonthlyMetric extends StatelessWidget {
  const _MonthlyMetric(
      {required this.label,
      required this.value,
      required this.icon,
      required this.color});
  final String label;
  final String value;
  final IconData icon;
  final Color color;
  @override
  Widget build(BuildContext context) => SizedBox(
      width: 165,
      child: Card(
          child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(icon, color: color),
                    const SizedBox(height: 8),
                    Text(value,
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w900)),
                    Text(label, style: Theme.of(context).textTheme.bodySmall)
                  ]))));
}

class _MonthlySnapshot {
  const _MonthlySnapshot(
      {required this.gross,
      required this.paid,
      required this.expenses,
      required this.taxes,
      required this.fees,
      required this.net,
      required this.salesCount,
      required this.paymentsCount,
      required this.expensesCount});
  final double gross, paid, expenses, taxes, fees, net;
  final int salesCount, paymentsCount, expensesCount;
}

class _MonthlyComparisonCard extends StatelessWidget {
  const _MonthlyComparisonCard(
      {required this.current,
      required this.previous,
      required this.currentMonth,
      required this.previousMonth,
      required this.currency});
  final _MonthlySnapshot current, previous;
  final DateTime currentMonth, previousMonth;
  final String currency;

  String _month(DateTime value) => '${value.month}/${value.year}';
  String _money(double value) => '${formatWholeDown(value)} $currency';
  String _change(double current, double previous) =>
      '${formatWholeDown((current - previous))} $currency';
  String _percent(double current, double previous) {
    if (previous == 0) return current == 0 ? '0.0%' : 'جديد';
    return '${formatWholeDown((current - previous) / previous.abs() * 100)}%';
  }

  Color _color(double current, double previous) =>
      current >= previous ? Colors.green : Colors.red;

  @override
  Widget build(BuildContext context) {
    final rows = <(String, double, double, IconData)>[
      ('المبيعات', current.gross, previous.gross, Icons.trending_up),
      ('الدفعات', current.paid, previous.paid, Icons.payments_outlined),
      ('المصروفات', current.expenses, previous.expenses, Icons.money_off),
      ('الضرائب', current.taxes, previous.taxes, Icons.percent),
      (
        'العمولات',
        current.fees,
        previous.fees,
        Icons.account_balance_wallet_outlined
      ),
      ('صافي النتيجة', current.net, previous.net, Icons.assessment_outlined),
    ];
    return Card(
        child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('مقارنة الشهر الحالي بالسابق',
                      style:
                          TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
                  const SizedBox(height: 4),
                  Text('${_month(currentMonth)} مقابل ${_month(previousMonth)}',
                      style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: 12),
                  SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: DataTable(
                          columns: const [
                            DataColumn(label: Text('المؤشر')),
                            DataColumn(label: Text('الحالي')),
                            DataColumn(label: Text('السابق')),
                            DataColumn(label: Text('الفرق')),
                            DataColumn(label: Text('التغير'))
                          ],
                          rows: rows
                              .map((row) => DataRow(cells: [
                                    DataCell(Row(children: [
                                      Icon(row.$4, size: 18),
                                      const SizedBox(width: 6),
                                      Text(row.$1)
                                    ])),
                                    DataCell(Text(_money(row.$2))),
                                    DataCell(Text(_money(row.$3))),
                                    DataCell(Text(_change(row.$2, row.$3),
                                        style: TextStyle(
                                            color: _color(row.$2, row.$3),
                                            fontWeight: FontWeight.w700))),
                                    DataCell(Text(_percent(row.$2, row.$3),
                                        style: TextStyle(
                                            color: _color(row.$2, row.$3),
                                            fontWeight: FontWeight.w700))),
                                  ]))
                              .toList())),
                ])));
  }
}

class _TaxReportSummaryCard extends StatelessWidget {
  const _TaxReportSummaryCard(
      {required this.due,
      required this.purchaseOffset,
      required this.paid,
      required this.remaining});
  final double due;
  final double purchaseOffset;
  final double paid;
  final double remaining;

  @override
  Widget build(BuildContext context) {
    Widget item(String label, double value, Color color, IconData icon) =>
        Expanded(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 3),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
            decoration: BoxDecoration(
                color: color.withOpacity(.08),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: color.withOpacity(.25))),
            child: Column(children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(height: 4),
              Text(money(value),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: color, fontWeight: FontWeight.w900, fontSize: 11)),
              const SizedBox(height: 3),
              Text(label,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 10, fontWeight: FontWeight.w700)),
            ]),
          ),
        );
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('ملخص الضرائب: المستحقات والمسلّمات',
              style: TextStyle(fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          Row(children: [
            item('له: المستحق', due, Colors.green.shade700, Icons.receipt_long),
            item('عليه: مشتريات', purchaseOffset, Colors.red.shade700,
                Icons.shopping_cart_outlined),
            item('المسلّمات', paid, Colors.blue.shade700,
                Icons.payments_outlined),
            item('المتبقي له', remaining, Colors.orange.shade800,
                Icons.account_balance_wallet_outlined),
          ]),
        ]),
      ),
    );
  }
}

class _BalanceTripleCard extends StatelessWidget {
  const _BalanceTripleCard({required this.debit, required this.credit});
  final double debit;
  final double credit;

  @override
  Widget build(BuildContext context) {
    final balance = debit - credit;
    final balanceLabel = balance > 0.005
        ? 'الرصيد المتبقي عليه'
        : balance < -0.005
            ? 'الرصيد المتبقي له'
            : 'الرصيد المتبقي (متوازن)';
    final balanceColor = balance > 0.005
        ? Colors.red.shade700
        : balance < -0.005
            ? Colors.green.shade700
            : Colors.blueGrey.shade700;
    Widget item(String label, double value, Color color, IconData icon) =>
        Expanded(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 3),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            decoration: BoxDecoration(
              color: color.withOpacity(.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: color.withOpacity(.25)),
            ),
            child: Column(children: [
              Icon(icon, size: 19, color: color),
              const SizedBox(height: 4),
              Text(money(value),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: color, fontWeight: FontWeight.w900, fontSize: 12)),
              const SizedBox(height: 3),
              Text(label,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 11, fontWeight: FontWeight.w700)),
            ]),
          ),
        );
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Row(children: [
          item('عليه', debit, Colors.red.shade700, Icons.arrow_downward),
          item('له', credit, Colors.green.shade700, Icons.arrow_upward),
          item(
              balanceLabel,
              balance.abs(),
              balanceColor,
              balance.abs() <= .005
                  ? Icons.check_circle_outline
                  : Icons.account_balance_wallet_outlined),
        ]),
      ),
    );
  }
}

/// شاشة إدخال موحدة لعمليات البيع والدفعات؛ تبقى النماذج داخل نفس الصفحة.
class TransactionEntryPage extends StatefulWidget {
  const TransactionEntryPage({super.key, this.initialTab = 0});

  final int initialTab;

  @override
  State<TransactionEntryPage> createState() => _TransactionEntryPageState();
}

class _TransactionEntryPageState extends State<TransactionEntryPage> {
  late int _selectedTab;

  @override
  void initState() {
    super.initState();
    _selectedTab = widget.initialTab.clamp(0, 1).toInt();
    unawaited(FirebaseUsageMeter.instance.recordScenario(
      _selectedTab == 0 ? 'فتح نموذج البيع' : 'فتح نموذج القبض',
      reason: 'فتح نموذج الإدخال المحلي',
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('إدخال عملية'),
        centerTitle: true,
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: SegmentedButton<int>(
                segments: [
                  ButtonSegment<int>(
                    value: 0,
                    icon: const Icon(Icons.add_shopping_cart_outlined),
                    label: Text(AppStore.instance.term('sale')),
                  ),
                  ButtonSegment<int>(
                    value: 1,
                    icon: Icon(Icons.payments_outlined),
                    label: Text(AppStore.instance.term('receipt')),
                  ),
                ],
                selected: {_selectedTab},
                onSelectionChanged: (selection) {
                  final nextTab = selection.first;
                  if (nextTab != _selectedTab) {
                    unawaited(FirebaseUsageMeter.instance.recordScenario(
                      nextTab == 0 ? 'فتح نموذج البيع' : 'فتح نموذج القبض',
                      reason: 'تبديل نوع نموذج الإدخال',
                    ));
                  }
                  setState(() => _selectedTab = nextTab);
                },
                showSelectedIcon: false,
                expandedInsets: EdgeInsets.zero,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                _selectedTab == 0
                    ? 'سجل بيعًا جديدًا بسرعة من دون مغادرة شاشة الإدخال.'
                    : 'سجل دفعة أو قبضًا جديدًا من الحسابات والصناديق.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: IndexedStack(
                index: _selectedTab,
                children: [
                  const _EmbeddedSaleForm(),
                  const _EmbeddedPaymentForm(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// يفتح نموذج البيع السريع داخل Bottom Sheet ويعيد استخدام نموذج الحفظ الأصلي.
Future<void> showQuickSaleForm(
  BuildContext context, {
  String? initialPartyId,
  String? initialPartyRole,
}) {
  return showQuickFormSheet(
    context: context,
    title: 'عملية بيع جديدة',
    icon: Icons.add_shopping_cart_rounded,
    child: _EmbeddedSaleForm(
      initialPartyId: initialPartyId,
      initialPartyRole: initialPartyRole,
    ),
  );
}

/// يفتح نموذج الدفع السريع داخل Bottom Sheet ويعيد استخدام نموذج التحويل الأصلي.
Future<void> showQuickPaymentForm(BuildContext context) {
  return showQuickFormSheet(
    context: context,
    title: 'تسجيل دفعة',
    icon: Icons.payments_outlined,
    child: const _EmbeddedPaymentForm(),
  );
}

class _EmbeddedSaleForm extends StatefulWidget {
  const _EmbeddedSaleForm({
    this.initialPartyId,
    this.initialPartyRole,
  });

  final String? initialPartyId;
  final String? initialPartyRole;

  @override
  State<_EmbeddedSaleForm> createState() => _EmbeddedSaleFormState();
}

class _EmbeddedSaleFormState extends State<_EmbeddedSaleForm> {
  String? sellerId;
  String? customerId;
  String sellerText = '';
  String customerText = '';
  String productType = saleProductTypes.first;
  String productSubtype = saleProductSubtypes[saleProductTypes.first]!.first;
  int customerResetToken = 0;
  DateTime saleDate = DateTime.now();
  bool saving = false;

  final sellerFieldKey = GlobalKey<_SalePartySearchFieldState>();
  final customerFieldKey = GlobalKey<_SalePartySearchFieldState>();
  final quantity = TextEditingController();
  final price = TextEditingController();
  final paid = TextEditingController(text: '0');
  final buyerFee = TextEditingController();
  final manualCustomerFee = TextEditingController();
  final sellerFeeRate = TextEditingController();

  @override
  void initState() {
    super.initState();
    if (widget.initialPartyRole == 'seller') {
      sellerId = widget.initialPartyId;
    } else if (widget.initialPartyRole == 'customer') {
      customerId = widget.initialPartyId;
    }
    final store = AppStore.instance;
    buyerFee.text = '${store.customerFeeRate}';
    sellerFeeRate.text = '${store.feeRate}';
  }

  @override
  void dispose() {
    quantity.dispose();
    price.dispose();
    paid.dispose();
    buyerFee.dispose();
    manualCustomerFee.dispose();
    sellerFeeRate.dispose();
    super.dispose();
  }

  Future<String?> _ensureParty({
    required BuildContext context,
    required String? id,
    required String text,
    required String role,
    required String roleLabel,
  }) async {
    if (id != null && id.isNotEmpty) return id;
    final name = text.trim();
    if (name.isEmpty) {
      throw FormatException('اكتب اسم $roleLabel أو اختره من البحث');
    }
    final shouldAdd = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('الحساب غير موجود'),
            content: Text(
              'الاسم «$name» غير موجود. هل تريد إضافة $roleLabel جديد بهذا الاسم؟',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('لا'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('نعم، إضافة'),
              ),
            ],
          ),
        ) ??
        false;
    if (!shouldAdd || !mounted) return null;
    return _quickAddAccount(context, role: role, initialName: name);
  }

  void _resetForNextSale(AppStore store) {
    customerId = null;
    customerText = '';
    customerResetToken++;
    productType = saleProductTypes.first;
    productSubtype = saleProductSubtypes[productType]!.first;
    saleDate = DateTime.now();
    quantity.clear();
    price.clear();
    paid.text = '0';
    buyerFee.text = '${store.customerFeeRate}';
    manualCustomerFee.clear();
    sellerFeeRate.text = '${store.feeRate}';
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      customerFieldKey.currentState?.clearText();
      sellerFieldKey.currentState?.requestFocus();
    });
  }

  Future<void> _save() async {
    if (saving) return;
    final store = AppStoreScope.of(context);
    setState(() => saving = true);
    try {
      sellerId = await _ensureParty(
        context: context,
        id: sellerId,
        text: sellerText,
        role: 'seller',
        roleLabel: AppStore.instance.term('seller'),
      );
      if (sellerId == null) return;
      customerId = await _ensureParty(
        context: context,
        id: customerId,
        text: customerText,
        role: 'customer',
        roleLabel: 'العميل',
      );
      if (customerId == null) return;
      unawaited(FirebaseUsageMeter.instance.recordScenario(
        'إضافة عملية بيع',
        reason: 'حفظ عملية بيع محلياً',
      ));
      await store.addSale(
        sellerId: sellerId!,
        customerId: customerId!,
        productType: productType,
        productSubtype: productSubtype,
        quantity: double.parse(quantity.text),
        unitPrice: double.parse(price.text),
        paid: double.tryParse(paid.text) ?? 0,
        deliveredToSeller: 0,
        customerFeeRateOverride: double.tryParse(buyerFee.text),
        manualCustomerFee: double.tryParse(manualCustomerFee.text),
        sellerFeeRate: double.tryParse(sellerFeeRate.text),
        manualTaxRate: 0,
        saleDate: saleDate,
      );
      if (!mounted) return;
      _resetForNextSale(store);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('تم حفظ البيع وترحيله. النموذج جاهز لبيع جديد')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(error is FormatException
                ? error.message
                : 'تعذر حفظ البيع: $error')),
      );
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = AppStoreScope.of(context);
    final q = double.tryParse(quantity.text) ?? 0;
    final p = double.tryParse(price.text) ?? 0;
    final gross = q * p;
    final sellerRate = double.tryParse(sellerFeeRate.text) ?? store.feeRate;
    final buyerRate = double.tryParse(buyerFee.text) ?? store.customerFeeRate;
    final sellerCommission = gross * sellerRate / 100;
    final manualFee = double.tryParse(manualCustomerFee.text);
    final customerCommission = manualFee ?? (gross * buyerRate / 100);
    final customerTotal = gross + customerCommission;

    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 32),
      children: [
        _ModernEntryPanel(
          title: '${AppStore.instance.term('sale')} جديد',
          subtitle: 'أدخل العملية ثم رحّلها مباشرة',
          icon: Icons.add_shopping_cart_outlined,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _EntrySection(
                title: 'الأطراف',
                icon: Icons.people_alt_outlined,
                child: _EntryResponsiveRow(
                  children: [
                    _SalePartySearchField(
                      key: sellerFieldKey,
                      label: AppStore.instance.term('seller'),
                      role: 'seller',
                      parties:
                          store.parties.where((party) => party.active).toList(),
                      selectedId: sellerId,
                      onSelected: (id) => setState(() => sellerId = id),
                      onTextChanged: (text) {
                        sellerText = text;
                      },
                      onCreate: (_) async {},
                    ),
                    _SalePartySearchField(
                      key: customerFieldKey,
                      label: AppStore.instance.term('customer'),
                      role: 'customer',
                      parties:
                          store.parties.where((party) => party.active).toList(),
                      selectedId: customerId,
                      resetToken: customerResetToken,
                      onSelected: (id) => setState(() => customerId = id),
                      onTextChanged: (text) {
                        customerText = text;
                      },
                      onCreate: (_) async {},
                    ),
                  ],
                ),
              ),
              _EntrySection(
                title: 'تفاصيل العملية',
                icon: Icons.inventory_2_outlined,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () async {
                        final selected = await showDatePicker(
                          context: context,
                          firstDate: DateTime(2020),
                          lastDate: DateTime(2100),
                          initialDate: saleDate,
                        );
                        if (selected != null) {
                          setState(() => saleDate = DateTime(
                                selected.year,
                                selected.month,
                                selected.day,
                                saleDate.hour,
                                saleDate.minute,
                              ));
                        }
                      },
                      icon: const Icon(Icons.event_outlined),
                      label: Text(
                          'تاريخ البيع: ${saleDate.year}-${saleDate.month.toString().padLeft(2, '0')}-${saleDate.day.toString().padLeft(2, '0')}'),
                    ),
                    if (store.showSaleProductType)
                      DropdownButtonFormField<String>(
                        initialValue: productType,
                        isExpanded: true,
                        decoration: const InputDecoration(
                            labelText: 'نوع المنتج',
                            prefixIcon: Icon(Icons.category_outlined)),
                        items: saleProductTypes
                            .map((type) => DropdownMenuItem(
                                value: type, child: Text(type)))
                            .toList(),
                        onChanged: (value) => setState(() {
                          productType = value ?? saleProductTypes.first;
                          productSubtype =
                              saleProductSubtypes[productType]!.first;
                        }),
                      ),
                    if (store.showSaleProductSubtype)
                      DropdownButtonFormField<String>(
                        initialValue: productSubtype,
                        isExpanded: true,
                        decoration: const InputDecoration(
                            labelText: 'التقسيم الفرعي',
                            prefixIcon: Icon(Icons.label_outline)),
                        items: (saleProductSubtypes[productType] ??
                                const <String>[])
                            .map((type) => DropdownMenuItem(
                                value: type,
                                child: Text(displayProductSubtype(type))))
                            .toList(),
                        onChanged: (value) => setState(
                            () => productSubtype = value ?? productSubtype),
                      ),
                    TextField(
                      controller: quantity,
                      onChanged: (_) => setState(() {}),
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'الكمية'),
                    ),
                    TextField(
                      controller: price,
                      onChanged: (_) => setState(() {}),
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration:
                          const InputDecoration(labelText: 'سعر الوحدة'),
                    ),
                  ],
                ),
              ),
              _EntrySection(
                title: 'العمولات',
                icon: Icons.percent_outlined,
                child: _EntryResponsiveRow(
                  children: [
                    TextField(
                      controller: sellerFeeRate,
                      onChanged: (_) => setState(() {}),
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                          labelText:
                              'الصلحة من ${AppStore.instance.term('seller')} %'),
                    ),
                    TextField(
                      controller: buyerFee,
                      onChanged: (_) => setState(() {}),
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                          labelText: 'الصلحة من العميل %'),
                    ),
                    TextField(
                      controller: manualCustomerFee,
                      onChanged: (_) => setState(() {}),
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                          labelText: 'صلحة العميل اليدوية (اختياري)'),
                    ),
                  ],
                ),
              ),
              _EntrySection(
                title: 'الملخص والتحصيل',
                icon: Icons.receipt_long_outlined,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Theme.of(context)
                            .colorScheme
                            .primaryContainer
                            .withValues(alpha: .35),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Text(
                        'قيمة المنتج: ${money(gross)}\nصلحة الرعوي: ${money(sellerCommission)}\nاستحقاق الرعوي: ${money(gross - sellerCommission)}\nصلحة العميل: ${money(customerCommission)}\nإجمالي العميل: ${money(customerTotal)}',
                        style: const TextStyle(
                            fontWeight: FontWeight.w800, height: 1.55),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: saving
                            ? null
                            : () {
                                paid.text = formatWholeDown(customerTotal);
                                setState(() {});
                              },
                        icon: const Icon(Icons.payments_outlined),
                        label: const Text(
                          'بيع نقدي سريع — استلام كامل',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    TextField(
                      controller: paid,
                      onChanged: (_) => setState(() {}),
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration:
                          const InputDecoration(labelText: 'المستلم من العميل'),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: saving ? null : _save,
                      icon: saving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.save_outlined),
                      label:
                          Text(saving ? 'جارٍ الحفظ...' : 'حفظ وترحيل البيع'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _EmbeddedPaymentForm extends StatefulWidget {
  const _EmbeddedPaymentForm();

  @override
  State<_EmbeddedPaymentForm> createState() => _EmbeddedPaymentFormState();
}

class _EmbeddedPaymentFormState extends State<_EmbeddedPaymentForm> {
  String operation = 'دفع';
  String? source;
  String? destination;
  bool saving = false;
  final amount = TextEditingController();
  final description = TextEditingController();
  final sourceFieldKey = GlobalKey<AccountSearchFieldState>();
  final destinationFieldKey = GlobalKey<AccountSearchFieldState>();

  Map<String, String> _options(AppStore store) => {
        for (final box in store.cashBoxes.where((box) => box.active))
          'cash:${box.id}': 'صندوق: ${box.name}',
        for (final party in store.parties.where((party) => party.active))
          'account:${party.id}': 'حساب: ${party.name}',
        for (final account in AdvancedStore.instance.expenseAccounts
            .where((account) => account.active))
          'account:${account.id}': 'مصروف: ${account.name}',
        'account:taxes': 'حساب الضرائب',
      };

  @override
  void dispose() {
    amount.dispose();
    description.dispose();
    super.dispose();
  }

  void _prepareQuickReceipt(List<Map<String, String>> accounts) {
    final cashDestination =
        accounts.where((entry) => entry['type'] == 'cash').firstOrNull;
    final nonCashSource =
        accounts.where((entry) => entry['type'] != 'cash').firstOrNull;
    setState(() {
      operation = 'قبض';
      if (cashDestination != null && !(destination ?? '').startsWith('cash:')) {
        destination = cashDestination['key'];
      }
      if ((source ?? '').startsWith('cash:') && nonCashSource != null) {
        source = nonCashSource['key'];
      }
    });
    if (cashDestination != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        destinationFieldKey.currentState?.refreshTextForSelection();
      });
    }
  }

  Future<void> _save() async {
    if (saving) return;
    if (source == null ||
        destination == null ||
        source!.isEmpty ||
        destination!.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('اختر المصدر والوجهة')));
      return;
    }
    setState(() => saving = true);
    try {
      final sourceParts = source!.split(':');
      final destinationParts = destination!.split(':');
      await AppStoreScope.of(context).addPaymentTransfer(
        sourceId: sourceParts.sublist(1).join(':'),
        sourceType: sourceParts.first,
        destinationId: destinationParts.sublist(1).join(':'),
        destinationType: destinationParts.first,
        amount: double.parse(amount.text),
        description: description.text.trim(),
        kind: operation,
      );
      if (!mounted) return;
      destination = null;
      amount.clear();
      description.clear();
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) {
        destinationFieldKey.currentState?.clearText();
        sourceFieldKey.currentState?.requestFocus();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('تم ترحيل الدفعة. النموذج جاهز لعملية جديدة')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = AppStoreScope.of(context);
    final rawOptions = _options(store)
        .entries
        .map((entry) => <String, String>{
              'key': entry.key,
              'name': entry.value,
              'type': entry.key.startsWith('cash:') ? 'cash' : 'account',
            })
        .toList();
    final isPayment = operation == 'دفع';

    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 32),
      children: [
        _ModernEntryPanel(
          title: 'تسجيل دفعة جديدة',
          subtitle: 'سجّل القبض أو الدفع من مكان واحد',
          icon: Icons.payments_outlined,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _EntrySection(
                title: 'نوع العملية',
                icon: Icons.swap_horiz_outlined,
                child: DropdownButtonFormField<String>(
                  initialValue: operation,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'نوع الحركة'),
                  items: [
                    const DropdownMenuItem(
                        value: 'دفع', child: Text('دفع من المصدر إلى الحساب')),
                    DropdownMenuItem(
                        value: 'قبض',
                        child: Text(
                            '${AppStore.instance.term('receipt')} من الحساب إلى الصندوق')),
                    const DropdownMenuItem(
                        value: 'تحويل',
                        child: Text('تحويل بين حسابين أو صندوقين')),
                  ],
                  onChanged: (value) => setState(() {
                    operation = value ?? operation;
                    source = null;
                    destination = null;
                  }),
                ),
              ),
              _EntrySection(
                title: 'الحسابات والصناديق',
                icon: Icons.account_balance_outlined,
                child: _EntryResponsiveRow(
                  children: [
                    AccountSearchField(
                      key: sourceFieldKey,
                      label: operation == 'قبض'
                          ? 'الحساب أو الصندوق المصدر'
                          : 'من حساب أو صندوق',
                      options: rawOptions,
                      selectedKey: source,
                      onSelected: (value) => setState(() => source = value),
                      onTextChanged: (_) {},
                    ),
                    AccountSearchField(
                      key: destinationFieldKey,
                      label: isPayment
                          ? 'الصندوق أو المستفيد'
                          : 'إلى حساب أو صندوق',
                      options: rawOptions,
                      selectedKey: destination,
                      onSelected: (value) =>
                          setState(() => destination = value),
                      onTextChanged: (_) {},
                    ),
                  ],
                ),
              ),
              _EntrySection(
                title: 'المبلغ والتنفيذ',
                icon: Icons.task_alt_outlined,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: saving
                            ? null
                            : () => _prepareQuickReceipt(rawOptions),
                        icon: const Icon(Icons.download_done_outlined),
                        label: const Text(
                          'قبض سريع — إلى الصندوق',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    TextField(
                      controller: amount,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                          labelText: 'المبلغ (${store.currency})',
                          prefixIcon: const Icon(Icons.numbers)),
                    ),
                    TextField(
                      controller: description,
                      decoration: const InputDecoration(
                          labelText: 'البيان', prefixIcon: Icon(Icons.notes)),
                    ),
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      onPressed: saving ? null : _save,
                      icon: saving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.save_outlined),
                      label:
                          Text(saving ? 'جارٍ الحفظ...' : 'حفظ وترحيل الدفعة'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ModernEntryPanel extends StatelessWidget {
  const _ModernEntryPanel({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.child,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: Card(
          margin: EdgeInsets.zero,
          elevation: 0,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(28),
            side:
                BorderSide(color: scheme.outlineVariant.withValues(alpha: .55)),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Icon(icon, color: scheme.onPrimaryContainer),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title,
                              style: const TextStyle(
                                  fontSize: 20, fontWeight: FontWeight.w900)),
                          const SizedBox(height: 3),
                          Text(subtitle,
                              style: TextStyle(
                                  color: scheme.onSurfaceVariant,
                                  fontSize: 12)),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                child,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EntrySection extends StatelessWidget {
  const _EntrySection({
    required this.title,
    required this.icon,
    required this.child,
  });

  final String title;
  final IconData icon;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: .34),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: .35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: scheme.primary),
              const SizedBox(width: 7),
              Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
            ],
          ),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }
}

class _EntryResponsiveRow extends StatelessWidget {
  const _EntryResponsiveRow({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 500 ? 2 : 1;
        final gap = 10.0;
        final width = columns == 2
            ? (constraints.maxWidth - gap) / 2
            : constraints.maxWidth;
        return Wrap(
          spacing: gap,
          runSpacing: 2,
          children: [
            for (final child in children) SizedBox(width: width, child: child),
          ],
        );
      },
    );
  }
}


/// تقرير تاريخي موحد لأرصدة جميع الأطراف، يعتمد دفتر الأستاذ فقط حتى
/// نهاية الشهر المختار؛ ولا يعيد جمع المبيعات أو الدفعات منعاً لازدواج القيود.
class PartyDebtsReportPage extends StatefulWidget {
  const PartyDebtsReportPage({super.key});

  @override
  State<PartyDebtsReportPage> createState() => _PartyDebtsReportPageState();
}

class _PartyDebtsReportPageState extends State<PartyDebtsReportPage> {
  late DateTime _month;
  String _query = '';
  String _balanceFilter = 'الكل';

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _month = DateTime(now.year, now.month);
    LedgerStore.instance.addListener(_refresh);
  }

  @override
  void dispose() {
    LedgerStore.instance.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  DateTime get _periodEnd => DateTime(_month.year, _month.month + 1);

  String get _monthLabel =>
      '${_month.year}-${_month.month.toString().padLeft(2, '0')}';

  List<_PartyDebtRow> _rows(AppStore store) {
    final rows = <_PartyDebtRow>[];
    for (final party in store.parties) {
      final entries = LedgerStore.instance.entriesFor(party.id)
          .where((entry) => entry.createdAt.isBefore(_periodEnd));
      var debit = 0.0;
      var credit = 0.0;
      for (final entry in entries) {
        debit += entry.debit;
        credit += entry.credit;
      }
      final net = debit - credit;
      final row = _PartyDebtRow(
        party: party,
        owedByParty: net > 0 ? net : 0,
        owedToParty: net < 0 ? -net : 0,
      );
      if (_query.trim().isNotEmpty &&
          !party.name.toLowerCase().contains(_query.trim().toLowerCase()) &&
          !party.phone.toLowerCase().contains(_query.trim().toLowerCase())) {
        continue;
      }
      if (_balanceFilter == 'عليه' && row.owedByParty <= 0) continue;
      if (_balanceFilter == 'له' && row.owedToParty <= 0) continue;
      if (_balanceFilter == 'متوازن' && net.abs() > 0.005) continue;
      rows.add(row);
    }
    rows.sort((a, b) => b.netBalance.abs().compareTo(a.netBalance.abs()));
    return rows;
  }

  Future<void> _changeMonth(int delta) async {
    setState(() => _month = DateTime(_month.year, _month.month + delta));
  }

  Future<void> _pickMonth() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _month,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: 'اختر تاريخاً من الشهر المطلوب',
    );
    if (picked != null) {
      setState(() => _month = DateTime(picked.year, picked.month));
    }
  }

  ReportTable _toReport(List<_PartyDebtRow> rows) {
    final data = rows.map((row) => [
      row.party.name,
      partyRoleLabel(row.party),
      formatWholeDown(row.owedToParty),
      formatWholeDown(row.owedByParty),
      row.netBalance.abs() < 0.005
          ? 'متوازن'
          : row.netBalance > 0
              ? 'عليه ${formatWholeDown(row.netBalance)}'
              : 'له ${formatWholeDown(-row.netBalance)}',
    ]).toList();
    final totalTo = rows.fold<double>(0, (sum, row) => sum + row.owedToParty);
    final totalBy = rows.fold<double>(0, (sum, row) => sum + row.owedByParty);
    return ReportTable(
      title: 'تقرير المديونيات لجميع الأطراف - حتى $_monthLabel',
      headers: const ['الطرف', 'نوع الطرف', 'له', 'عليه', 'الرصيد'],
      rows: data,
      totals: [[
        'الإجمالي',
        '',
        formatWholeDown(totalTo),
        formatWholeDown(totalBy),
        'الصافي ${formatWholeDown(totalBy - totalTo)}',
      ]],
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = AppStoreScope.of(context);
    final rows = _rows(store);
    final totalTo = rows.fold<double>(0, (sum, row) => sum + row.owedToParty);
    final totalBy = rows.fold<double>(0, (sum, row) => sum + row.owedByParty);
    final countOwedBy = rows.where((row) => row.owedByParty > 0).length;
    final countOwedTo = rows.where((row) => row.owedToParty > 0).length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('تقرير المديونيات'),
        actions: [
          IconButton(
            tooltip: 'مشاركة PDF',
            onPressed: () => ReportExportService.shareSinglePdf(_toReport(rows)),
            icon: const Icon(Icons.picture_as_pdf_outlined),
          ),
          IconButton(
            tooltip: 'تصدير Excel',
            onPressed: () => ReportExportService.shareSingleExcel(_toReport(rows)),
            icon: const Icon(Icons.table_view_outlined),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => _changeMonth(-1),
                    icon: const Icon(Icons.chevron_right),
                  ),
                  Expanded(
                    child: TextButton.icon(
                      onPressed: _pickMonth,
                      icon: const Icon(Icons.calendar_month),
                      label: Text(_monthLabel,
                          style: const TextStyle(fontWeight: FontWeight.w800)),
                    ),
                  ),
                  IconButton(
                    onPressed: () => _changeMonth(1),
                    icon: const Icon(Icons.chevron_left),
                  ),
                ],
              ),
            ),
          ),
          TextField(
            onChanged: (value) => setState(() => _query = value),
            decoration: const InputDecoration(
              labelText: 'ابحث باسم الطرف أو رقم الهاتف',
              prefixIcon: Icon(Icons.search),
            ),
          ),
          const SizedBox(height: 10),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'الكل', label: Text('الكل')),
              ButtonSegment(value: 'عليه', label: Text('عليه')),
              ButtonSegment(value: 'له', label: Text('له')),
              ButtonSegment(value: 'متوازن', label: Text('متوازن')),
            ],
            selected: {_balanceFilter},
            onSelectionChanged: (value) =>
                setState(() => _balanceFilter = value.first),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _DebtMetric(label: 'إجمالي لنا', value: money(totalBy),
                  count: countOwedBy),
              _DebtMetric(label: 'إجمالي علينا', value: money(totalTo),
                  count: countOwedTo),
              _DebtMetric(label: 'الصافي', value: money(totalBy - totalTo)),
            ],
          ),
          const SizedBox(height: 12),
          Text('الأطراف: ${rows.length}',
              style: const TextStyle(fontWeight: FontWeight.w800)),
          if (rows.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: Text('لا توجد حسابات مطابقة للفلاتر')),
              ),
            ),
          ...rows.map((row) => Card(
            child: ListTile(
              leading: CircleAvatar(
                child: Icon(row.netBalance > 0
                    ? Icons.arrow_downward
                    : row.netBalance < 0
                        ? Icons.arrow_upward
                        : Icons.balance),
              ),
              title: Text(row.party.name,
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(
                '${partyRoleLabel(row.party)} · '
                '${row.owedByParty > 0 ? 'عليه لنا: ${money(row.owedByParty)}' : row.owedToParty > 0 ? 'له علينا: ${money(row.owedToParty)}' : 'متوازن'}',
              ),
              trailing: const Icon(Icons.chevron_left),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => CurrentAccountPartyPage(
                  accountId: row.party.id,
                  name: 'كشف حساب ${row.party.name}',
                ),
              )),
            ),
          )),
          const SizedBox(height: 8),
          Text(
            'الرصيد تراكمي حتى نهاية الشهر المحدد، ويشمل الأرصدة الافتتاحية والقيود المرحلة المسجلة في دفتر الأستاذ.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _PartyDebtRow {
  const _PartyDebtRow({
    required this.party,
    required this.owedByParty,
    required this.owedToParty,
  });
  final Party party;
  final double owedByParty;
  final double owedToParty;
  double get netBalance => owedByParty - owedToParty;
}

class _DebtMetric extends StatelessWidget {
  const _DebtMetric({required this.label, required this.value, this.count});
  final String label;
  final String value;
  final int? count;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 155,
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 6),
            Text(value, style: const TextStyle(fontWeight: FontWeight.w800)),
            if (count != null) Text('$count طرف'),
          ],
        ),
      ),
    ),
  );
}


/// تشخيص محاسبي للقراءة فقط: لا ينشئ قيوداً ولا يغير حركات الصناديق.
class CashLedgerReconciliationPage extends StatefulWidget {
  const CashLedgerReconciliationPage({super.key});

  @override
  State<CashLedgerReconciliationPage> createState() =>
      _CashLedgerReconciliationPageState();
}

class _CashLedgerReconciliationPageState
    extends State<CashLedgerReconciliationPage> {
  bool _loading = true;
  String _filter = 'الكل';
  List<CashLedgerReconciliationItem> _items = const [];
  String? _error;

  @override
  void initState() {
    super.initState();
    _runAudit();
  }

  Future<void> _runAudit() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await LedgerStore.instance.reloadFromStorage();
      if (!mounted) return;
      final store = AppStoreScope.of(context);
      final results = CashLedgerReconciliation.audit(
        movements: store.cashMovements,
        entries: LedgerStore.instance.entries,
      );
      setState(() {
        _items = results;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = _filter == 'الكل'
        ? _items
        : _items.where((item) =>
            _filter == 'حركة بلا قيد'
                ? item.ledgerMissing
                : _filter == 'قيد بلا حركة'
                    ? item.movementMissing
                    : !item.ledgerMissing &&
                        !item.movementMissing &&
                        item.difference.abs() > 0.005).toList();
    final missingLedger =
        _items.where((item) => item.ledgerMissing).length;
    final missingMovement =
        _items.where((item) => item.movementMissing).length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('مطابقة الصندوق ودفتر القيود'),
        actions: [
          IconButton(
            tooltip: 'إعادة الفحص',
            onPressed: _loading ? null : _runAudit,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('فحص قراءة فقط',
                      style: TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  const Text(
                    'يقارن صافي أثر حركة كل صندوق بالقيد المحاسبي المرتبط بالمرجع نفسه. لا يتم تعديل أو ترحيل أو تسوية أي سجل.',
                  ),
                  const SizedBox(height: 12),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    _DebtMetric(label: 'الفروق المكتشفة', value: ' ${_items.length}'),
                    _DebtMetric(label: 'حركة بلا قيد', value: ' $missingLedger'),
                    _DebtMetric(label: 'قيد بلا حركة', value: ' $missingMovement'),
                  ]),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            value: _filter,
            decoration: const InputDecoration(labelText: 'تصفية نتائج الفحص'),
            items: const ['الكل', 'حركة بلا قيد', 'قيد بلا حركة', 'فرق مبلغ']
                .map((value) =>
                    DropdownMenuItem(value: value, child: Text(value)))
                .toList(),
            onChanged: (value) => setState(() => _filter = value ?? 'الكل'),
          ),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (_error != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text('تعذر إتمام الفحص: $_error'),
              ),
            ),
          if (!_loading && _error == null && _items.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'لم تظهر فروق حسب المرجع ورقم الصندوق في البيانات المحملة. هذا فحص تقني للمطابقة وليس اعتماداً نهائياً للقوائم المالية.',
                ),
              ),
            ),
          if (!_loading && _error == null && visible.isEmpty && _items.isNotEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('لا توجد نتائج ضمن نوع التصفية المحدد.'),
            ),
          ...visible.map((item) => Card(
                child: ExpansionTile(
                  leading: Icon(
                    item.ledgerMissing || item.movementMissing
                        ? Icons.warning_amber_rounded
                        : Icons.compare_arrows,
                  ),
                  title: Text('مرجع: ${item.reference}'),
                  subtitle: Text('الصندوق: ${item.cashBoxId}'),
                  childrenPadding:
                      const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  children: [
                    _reconciliationLine(
                        'أثر حركات الصندوق', money(item.movementEffect)),
                    _reconciliationLine(
                        'أثر دفتر القيود', money(item.ledgerEffect)),
                    _reconciliationLine(
                        'الفرق (الحركة - القيد)', money(item.difference)),
                    _reconciliationLine(
                        'عدد الحركات', '${item.movementCount}'),
                    _reconciliationLine(
                        'عدد سطور القيود', '${item.ledgerLineCount}'),
                    Text(
                      item.ledgerMissing
                          ? 'تنبيه: توجد حركة صندوق ولا يظهر قيد مطابق لهذا المرجع والصندوق.'
                          : item.movementMissing
                              ? 'تنبيه: يوجد قيد صندوق دون حركة مقابلة بهذا المرجع.'
                              : 'تنبيه: أثر الحركة والقيد غير متساوي؛ راجع المرجع والقيود المرتبطة.',
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                          fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              )),
          const SizedBox(height: 12),
          Text(
            'تنبيه محاسبي: قد تظهر فروق في العمليات القديمة أو التحويلات/العكس التي تستخدم مراجع غير متطابقة. راجع كل حالة قبل اتخاذ أي إجراء يدوي.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  Widget _reconciliationLine(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Expanded(child: Text(label)),
            const SizedBox(width: 8),
            Text(value, style: const TextStyle(fontWeight: FontWeight.w700)),
          ],
        ),
      );
}
