import 'package:flutter/material.dart';

import '../../../core/ledger/ledger_store.dart';
import '../../../core/reports/report_export_service.dart';
import '../../../core/reports/unified_pdf_service.dart';
import '../../../core/store/app_store.dart';
import '../../../core/utils/number_formatters.dart';
import 'report_period_filter.dart';

String _bookDate(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

String _bookAccountName(AppStore app, String id) {
  final party = app.findParty(id);
  if (party != null) return party.name;
  if (id.startsWith('cash:')) {
    final boxId = id.substring(5);
    return "${app.term('cashBox')}: ${app.cashBoxes.where((box) => box.id == boxId).firstOrNull?.name ?? 'غير معروف'}";
  }
  return switch (id) {
    'taxes' => 'الضرائب',
    'expenses' => app.term('expensePlural'),
    'broker_income' => 'صاحب النظام',
    _ => app.localizeTerms(id),
  };
}

String _bookAccountTypeLabel(AppStore app, String id) {
  final party = app.findParty(id);
  if (party != null) {
    if (party.isSeller && party.isCustomer) return '${app.term('seller')} و${app.term('customer')}';
    if (party.isSeller) return app.term('seller');
    if (party.isCustomer) return app.term('customer');
    return 'طرف';
  }
  if (id.startsWith('cash:')) return app.term('cashBox');
  return 'حساب عام';
}

Widget _bookEntryFilter({
  required String value,
  required ValueChanged<String?> onChanged,
}) =>
    DropdownButtonFormField<String>(
        initialValue: value,
        decoration: const InputDecoration(
            labelText: 'نوع الحركة',
            prefixIcon: Icon(Icons.tune_outlined),
            border: OutlineInputBorder()),
        items: const [
          DropdownMenuItem(value: 'الكل', child: Text('كل الحركات')),
          DropdownMenuItem(value: 'مدين', child: Text('مدين فقط')),
          DropdownMenuItem(value: 'دائن', child: Text('دائن فقط')),
          DropdownMenuItem(value: 'افتتاحي', child: Text('قيود افتتاحية')),
          DropdownMenuItem(value: 'الصناديق', child: Text('حركات الصناديق')),
        ],
        onChanged: onChanged);

const _journalColumns = <String, String>{
  'date': 'التاريخ',
  'reference': 'المرجع',
  'account': 'اسم الرعوي أو العميل / الحساب',
  'description': 'البيان',
  'debit': 'مدين',
  'credit': 'دائن',
  'balance': 'الرصيد واتجاهه',
};

const _ledgerColumns = <String, String>{
  'date': 'التاريخ',
  'reference': 'المرجع',
  'account': 'اسم الرعوي أو العميل / الحساب',
  'description': 'البيان',
  'debit': 'مدين',
  'credit': 'دائن',
  'balance': 'الرصيد واتجاهه',
};

Future<Set<String>?> _chooseBookColumns(
    BuildContext context, Map<String, String> labels, Set<String> selected) {
  final draft = {...selected, 'balance'};
  return showModalBottomSheet<Set<String>>(
    context: context,
    isScrollControlled: true,
    builder: (sheetContext) => StatefulBuilder(
      builder: (context, setSheetState) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('اختيار الأعمدة',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
            const SizedBox(height: 6),
            const Text('اختر الأعمدة التي تظهر في الشاشة وملف PDF.'),
            const SizedBox(height: 8),
            ...labels.entries.map((item) => CheckboxListTile(
                  value: draft.contains(item.key),
                  title: Text(item.value),
                  dense: true,
                  onChanged: item.key == 'balance'
                      ? null
                      : (value) => setSheetState(() {
                            if (value == true) {
                              draft.add(item.key);
                            } else if (draft.length > 1) {
                              draft.remove(item.key);
                            }
                          }),
                )),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () => Navigator.of(sheetContext).pop(draft),
                icon: const Icon(Icons.check),
                label: const Text('تطبيق الأعمدة'),
              ),
            ),
          ]),
        ),
      ),
    ),
  );
}

class JournalBookPage extends StatefulWidget {
  const JournalBookPage({super.key});
  @override
  State<JournalBookPage> createState() => _JournalBookPageState();
}

class _JournalBookPageState extends State<JournalBookPage> {
  String query = '';
  String entryFilter = 'الكل';
  DateTime? from;
  DateTime? to;
  int visible = 50;
  Set<String> columns = const {
    'date',
    'reference',
    'account',
    'description',
    'debit',
    'credit',
    'balance',
  };

  List<LedgerEntry> _entries() {
    bool includes(LedgerEntry entry) {
      final text =
          '${entry.id} ${entry.reference} ${entry.description} ${entry.accountId}'
              .toLowerCase();
      if (entryFilter == 'مدين' && entry.debit <= 0) return false;
      if (entryFilter == 'دائن' && entry.credit <= 0) return false;
      if (entryFilter == 'افتتاحي' &&
          !entry.reference.toLowerCase().contains('opening')) {
        return false;
      }
      if (entryFilter == 'الصناديق' && !entry.accountId.startsWith('cash:')) {
        return false;
      }
      final afterFrom = from == null ||
          !entry.createdAt
              .isBefore(DateTime(from!.year, from!.month, from!.day));

      final beforeTo = to == null ||
          entry.createdAt.isBefore(DateTime(to!.year, to!.month, to!.day + 1));
      return afterFrom && beforeTo && text.contains(query.trim().toLowerCase());
    }

    final result = LedgerStore.instance.entries.where(includes).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return result;
  }

  Future<void> _pickDate(bool isFrom) async {
    final value = await showDatePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      initialDate: DateTime.now(),
    );
    if (!mounted || value == null) return;
    setState(() {
      if (isFrom) {
        from = value;
      } else {
        to = value;
      }
      visible = 50;
    });
  }

  Future<void> _chooseColumns() async {
    final value = await _chooseBookColumns(context, _journalColumns, columns);
    if (!mounted || value == null) return;
    setState(() => columns = value);
  }

  Future<void> _previewPdf(AppStore app, List<LedgerEntry> entries) async {
    if (entries.length > 8000) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('التقرير كبير جدًا للمعاينة الآمنة. حدد فترة زمنية أصغر ثم أعد المحاولة.'),
        ));
      }
      return;
    }
    try {
      final report = buildJournalBookReport(app, entries, columns: columns);
      await UnifiedPdfService.preview(
        context,
        PdfRequest(
          kind: PdfReportKind.singleTable,
          title: report.title,
          store: app,
          report: report,
          fileName: 'journal_book.pdf',
        ),
      );
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر إنشاء PDF دون التأثير على البيانات: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: Listenable.merge([LedgerStore.instance, AppStore.instance]),
        builder: (context, _) {
          final app = AppStore.instance;
          final entries = _entries();
          final shown = entries.take(visible).toList();
          final debit =
              entries.fold<double>(0, (sum, entry) => sum + entry.debit);
          final credit =
              entries.fold<double>(0, (sum, entry) => sum + entry.credit);
          return Scaffold(
            appBar: AppBar(
              title: const Text('دفتر اليومية'),
              actions: [
                IconButton(
                  tooltip: 'تصدير PDF',
                  onPressed:
                      entries.isEmpty ? null : () => _previewPdf(app, entries),
                  icon: const Icon(Icons.picture_as_pdf_outlined),
                ),
                IconButton(
                  tooltip: 'مسح الفلاتر',
                  onPressed: () => setState(() {
                    query = '';
                    entryFilter = 'الكل';
                    from = null;
                    to = null;
                    visible = 50;
                  }),
                  icon: const Icon(Icons.filter_alt_off),
                ),
              ],
            ),
            body: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const _BookDefinitionCard(
                  title: 'دفتر اليومية',
                  text:
                      'يعرض القيود الفعلية بترتيب زمني، مع المدين والدائن والمرجع والبيان، ويُظهر فرق المبالغ لاكتشاف أي قيد غير متوازن.',
                  icon: Icons.event_note_outlined,
                ),
                const SizedBox(height: 12),
                ReportPeriodFilter(
                  from: from,
                  to: to,
                  onChanged: (start, end) => setState(() {
                    from = start;
                    to = end;
                    visible = 50;
                  }),
                ),
                const SizedBox(height: 12),
                _BookSummary(
                    previous: 0,
                    debit: debit,
                    credit: credit,
                    balance: debit - credit),
                const SizedBox(height: 8),
                Card(
                    child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 10),
                        child: Row(
                            children: [
                          const Icon(Icons.fact_check_outlined),
                          const SizedBox(width: 8),
                          Expanded(
                              child: Text(
                                  'عدد السطور: ${entries.length} · فرق المدين والدائن: ${formatWholeDown((debit - credit).abs())}',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w700))),
                          Text(
                              debit == credit ? 'متوازن' : 'يحتاج مراجعة',
                              style: TextStyle(
                                  fontWeight: FontWeight.w900,
                                  color: debit == credit
                                      ? Colors.green
                                      : Colors.orange)),
                        ])),),
                const SizedBox(height: 12),
                TextField(
                  onChanged: (value) => setState(() {
                    query = value;
                    visible = 50;
                  }),
                  decoration: const InputDecoration(
                    labelText: 'بحث في المرجع أو الحساب أو البيان',
                    prefixIcon: Icon(Icons.search),
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                _bookEntryFilter(
                    value: entryFilter,
                    onChanged: (value) => setState(() {
                          entryFilter = value ?? 'الكل';
                          visible = 50;
                        })),

                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _chooseColumns,
                  icon: const Icon(Icons.view_column_outlined),
                  label: Text('اختيار الأعمدة (${columns.length})'),
                ),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(
                      child: OutlinedButton.icon(
                          onPressed: () => _pickDate(true),
                          icon: const Icon(Icons.date_range),
                          label: Text(
                              from == null ? 'من تاريخ' : _bookDate(from!)))),
                  const SizedBox(width: 8),
                  Expanded(
                      child: OutlinedButton.icon(
                          onPressed: () => _pickDate(false),
                          icon: const Icon(Icons.event),
                          label:
                              Text(to == null ? 'إلى تاريخ' : _bookDate(to!)))),
                ]),
                const SizedBox(height: 12),
                if (entries.isEmpty)
                  const _BookEmpty(text: 'لا توجد قيود مطابقة للفلاتر الحالية.')
                else
                  ...shown.map((entry) => _JournalEntryTile(
                      entry: entry,
                      accountName: _bookAccountName(app, entry.accountId),
                      columns: columns)),
                if (shown.length < entries.length)
                  Center(
                    child: OutlinedButton.icon(
                      onPressed: () => setState(() => visible += 50),
                      icon: const Icon(Icons.expand_more),
                      label:
                          Text('عرض المزيد (${entries.length - shown.length})'),
                    ),
                  ),
              ],
            ),
          );
        },
      );
}

String _journalDescription(AppStore app, LedgerEntry entry) {
  final sale = app.sales.where((s) => s.id == entry.reference).firstOrNull;
  if (sale != null) {
    final seller = app.findParty(sale.sellerId)?.name ?? sale.sellerId;
    final customer = app.findParty(sale.customerId)?.name ?? sale.customerId;
    if (entry.accountId == sale.customerId) return "${app.term('sale')} إلى $customer من ${app.term('seller')} $seller";
    if (entry.accountId == sale.sellerId) return "شراء من ${app.term('seller')} $seller";
    if (entry.accountId == 'seller_fees') return "عمولة ${app.term('seller')} $seller";
    if (entry.accountId == 'customer_fees') return "عمولة ${app.term('customer')} $customer";
    if (entry.accountId == 'taxes') return 'ضريبة البيع';
  }
  return app.localizeTerms(entry.description);
}

ReportTable buildJournalBookReport(AppStore app, List<LedgerEntry> entries,
    {Set<String>? columns}) {
  final selected = columns ?? _journalColumns.keys.toSet();
  final names = {for (final party in app.parties) party.id: party.name};
  var running = 0.0;
  final values = entries.map((entry) {
    running += entry.balanceEffect;
    return <String, String>{
      'date': _bookDate(entry.createdAt),
      'reference': entry.reference,
      'account':
          names[entry.accountId] ?? _bookAccountName(app, entry.accountId),
      'description': _journalDescription(app, entry),
      'debit': formatWholeDown(entry.debit),
      'credit': formatWholeDown(entry.credit),
      'balance': formatBalanceWithDirection(running),
    };
  }).toList();
  final debit = entries.fold<double>(0, (sum, entry) => sum + entry.debit);
  final credit = entries.fold<double>(0, (sum, entry) => sum + entry.credit);
  final headers = [
    for (final key in _journalColumns.keys)
      if (selected.contains(key)) _journalColumns[key]!,
  ];
  final rows = values
      .map((row) => [
            for (final key in _journalColumns.keys)
              if (selected.contains(key)) row[key]!,
          ])
      .toList();
  final totals = <String, String>{
    'date': '',
    'reference': '',
    'account': 'الإجمالي الكلي',
    'description': '',
    'debit': formatWholeDown(debit),
    'credit': formatWholeDown(credit),
    'balance': formatBalanceWithDirection(debit - credit),
  };
  return ReportTable(
    title: 'دفتر اليومية',
    headers: headers,
    rows: rows,
    totals: [
      [
        for (final key in _journalColumns.keys)
          if (selected.contains(key)) totals[key]!,
      ]
    ],
  );
}

ReportTable buildGeneralLedgerReport(AppStore app, List<LedgerEntry> entries,
    {String? accountId, Set<String>? columns, double openingBalance = 0}) {
  final selected = columns ?? _ledgerColumns.keys.toSet();
  final names = {for (final party in app.parties) party.id: party.name};
  var running = openingBalance;
  final values = entries.map((entry) {
    running += entry.balanceEffect;
    return <String, String>{
      'date': _bookDate(entry.createdAt),
      'reference': entry.reference,
      'account':
          names[entry.accountId] ?? _bookAccountName(app, entry.accountId),
      'description': _journalDescription(app, entry),
      'debit': formatWholeDown(entry.debit),
      'credit': formatWholeDown(entry.credit),
      'balance': formatBalanceWithDirection(running),
    };
  }).toList();
  final debit = entries.fold<double>(0, (sum, entry) => sum + entry.debit);
  final credit = entries.fold<double>(0, (sum, entry) => sum + entry.credit);
  final headers = [
    for (final key in _ledgerColumns.keys)
      if (selected.contains(key)) _ledgerColumns[key]!,
  ];
  final rows = values
      .map((row) => [
            for (final key in _ledgerColumns.keys)
              if (selected.contains(key)) row[key]!,
          ])
      .toList();
  final totals = <String, String>{
    'date': '',
    'reference': '',
    'account': 'الإجمالي الكلي',
    'description': '',
    'debit': formatWholeDown(debit),
    'credit': formatWholeDown(credit),
    'balance': formatBalanceWithDirection(openingBalance + debit - credit),
  };
  return ReportTable(
    title:
        'دفتر الأستاذ العام${accountId == null ? '' : ' — ${_bookAccountName(app, accountId)}'}',
    headers: headers,
    rows: rows,
    totals: [
      [
        for (final key in _ledgerColumns.keys)
          if (selected.contains(key)) totals[key]!,
      ]
    ],
  );
}

class GeneralLedgerPage extends StatefulWidget {
  const GeneralLedgerPage({super.key});
  @override
  State<GeneralLedgerPage> createState() => _GeneralLedgerPageState();
}

class _GeneralLedgerPageState extends State<GeneralLedgerPage> {
  String? accountId;
  String accountTypeFilter = 'الكل';
  String query = '';
  DateTime? from;
  DateTime? to;
  int visible = 50;
  Set<String> columns = const {
    'date',
    'reference',
    'account',
    'description',
    'debit',
    'credit',
    'balance',
  };
  String entryFilter = 'الكل';

  List<String> _accounts(AppStore app) {
    final ids =
        LedgerStore.instance.entries.map((entry) => entry.accountId).toSet();
    final filtered = ids.where((id) {
      switch (accountTypeFilter) {
        case 'الرعويين':
          return app.findParty(id)?.isSeller == true;
        case 'العملاء':
          return app.findParty(id)?.isCustomer == true;
        case 'الحسابات العامة':
          return app.findParty(id) == null;
        default:
          return true;
      }
    }).toList();
    return filtered..sort((a, b) =>
        _bookAccountName(app, a).compareTo(_bookAccountName(app, b)));
  }

  List<LedgerEntry> _allEntriesForType(AppStore app) {
    return LedgerStore.instance.entries.where((entry) {
      switch (accountTypeFilter) {
        case 'الرعويين':
          return app.findParty(entry.accountId)?.isSeller == true;
        case 'العملاء':
          return app.findParty(entry.accountId)?.isCustomer == true;
        case 'الحسابات العامة':
          return app.findParty(entry.accountId) == null;
        default:
          return true;
      }
    }).toList();
  }

  List<LedgerEntry> _entries() {
    bool includes(LedgerEntry entry) {
      if (accountId != null && entry.accountId != accountId) return false;
      if (entryFilter == 'مدين' && entry.debit <= 0) return false;
      if (entryFilter == 'دائن' && entry.credit <= 0) return false;
      if (entryFilter == 'افتتاحي' &&
          !entry.reference.toLowerCase().contains('opening')) {
        return false;
      }
      if (entryFilter == 'الصناديق' && !entry.accountId.startsWith('cash:')) {
        return false;
      }
      final text = '${entry.reference} ${entry.description}'.toLowerCase();

      if (!text.contains(query.trim().toLowerCase())) return false;
      if (from != null &&
          entry.createdAt
              .isBefore(DateTime(from!.year, from!.month, from!.day))) {
        return false;
      }
      if (to != null &&
          !entry.createdAt
              .isBefore(DateTime(to!.year, to!.month, to!.day + 1))) {
        return false;
      }
      return true;
    }

    final result = LedgerStore.instance.entries.where(includes).toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return result;
  }

  double _previousBalance(AppStore app) {
    if (from == null) return 0;
    final start = DateTime(from!.year, from!.month, from!.day);
    return _allEntriesForType(app)
        .where((entry) =>
            (accountId == null || entry.accountId == accountId) &&
            entry.createdAt.isBefore(start))
        .fold<double>(0, (sum, entry) => sum + entry.balanceEffect);
  }

  Future<void> _pickDate(bool isFrom) async {
    final value = await showDatePicker(
        context: context,
        firstDate: DateTime(2020),
        lastDate: DateTime(2100),
        initialDate: DateTime.now());
    if (!mounted || value == null) return;
    setState(() {
      if (isFrom) {
        from = value;
      } else {
        to = value;
      }
      visible = 50;
    });
  }

  Future<void> _chooseColumns() async {
    final value = await _chooseBookColumns(context, _ledgerColumns, columns);
    if (!mounted || value == null) return;
    setState(() => columns = value);
  }

  Future<void> _previewPdf(AppStore app, List<LedgerEntry> entries) async {
    if (entries.length > 8000) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('دفتر الأستاذ يحتوي على عدد كبير من الحركات. حدد فترة زمنية أصغر لتفادي استهلاك ذاكرة الجهاز.'),
        ));
      }
      return;
    }
    try {
      final report = buildGeneralLedgerReport(app, entries,
          accountId: accountId,
          columns: columns,
          openingBalance: _previousBalance(app));
      await UnifiedPdfService.preview(
          context,
          PdfRequest(
              kind: PdfReportKind.singleTable,
              title: report.title,
              store: app,
              report: report,
              fileName: 'general_ledger.pdf'));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر إنشاء PDF دون التأثير على البيانات: $error')),
      );
    }
  }

  /*
  Future<void> _previewPdfLegacy(AppStore app, List<LedgerEntry> entries) async {
    final rows = <List<String>>[];
    var running = 0.0;
    for (final entry in entries) {
      running += entry.balanceEffect;
      rows.add([
        _bookDate(entry.createdAt),
        entry.reference,
        entry.description,
        formatWholeDown(entry.debit),
        formatWholeDown(entry.credit),
        formatWholeDown(running),
      ]);
    }
    final debit = entries.fold<double>(0, (sum, entry) => sum + entry.debit);
    final credit = entries.fold<double>(0, (sum, entry) => sum + entry.credit);
    final report = ReportTable(
      title:
          'دفتر الأستاذ العام${accountId == null ? '' : ' — ${_bookAccountName(app, accountId!)}'}',
      headers: const ['التاريخ', 'المرجع', 'البيان', 'مدين', 'دائن', 'الرصيد'],
      rows: rows,
      totals: [
        [
          'الإجمالي الكلي',
          '',
          '',
          formatWholeDown(debit),
          formatWholeDown(credit),
          formatBalanceWithDirection(debit - credit),
        ]
      ],
    );
    await UnifiedPdfService.preview(
        context,
        PdfRequest(
            kind: PdfReportKind.singleTable,
            title: report.title,
            store: app,
            report: report,
            fileName: 'general_ledger.pdf'));
  }
  */

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: Listenable.merge([LedgerStore.instance, AppStore.instance]),
        builder: (context, _) {
          final app = AppStore.instance;
          final accounts = _accounts(app);
          final entries = _entries();
          final shown = entries.take(visible).toList();
          final previousBalance = _previousBalance(app);
          var running = previousBalance;
          final runningById = <String, double>{};
          for (final entry in entries) {
            running += entry.balanceEffect;
            runningById[entry.id] = running;
          }
          final debit =
              entries.fold<double>(0, (sum, entry) => sum + entry.debit);
          final credit =
              entries.fold<double>(0, (sum, entry) => sum + entry.credit);
          return Scaffold(
            appBar: AppBar(
              title: const Text('دفتر الأستاذ العام'),
              actions: [
                IconButton(
                    tooltip: 'تصدير PDF',
                    onPressed: entries.isEmpty
                        ? null
                        : () => _previewPdf(app, entries),
                    icon: const Icon(Icons.picture_as_pdf_outlined)),
                IconButton(
                    tooltip: 'مسح الفلاتر',
                    onPressed: () => setState(() {
                          accountId = null;
                          accountTypeFilter = 'الكل';
                          query = '';
                          entryFilter = 'الكل';
                          from = null;
                          to = null;
                          visible = 50;
                        }),
                    icon: const Icon(Icons.filter_alt_off)),
              ],
            ),
            body: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const _BookDefinitionCard(
                  title: 'دفتر الأستاذ العام',
                  text:
                      'هو دفتر الحسابات الرئيسي: اختر نوع الحساب والحساب نفسه، وشاهد الرصيد السابق وحركة الفترة والرصيد الجاري وإجمالي المدين والدائن.',
                  icon: Icons.account_tree_outlined,
                ),
                const SizedBox(height: 12),
                ReportPeriodFilter(
                  from: from,
                  to: to,
                  onChanged: (start, end) => setState(() {
                    from = start;
                    to = end;
                    visible = 50;
                  }),
                ),
                const SizedBox(height: 12),
                _BookSummary(
                    previous: previousBalance,
                    debit: debit,
                    credit: credit,
                    balance: previousBalance + debit - credit),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: accountTypeFilter,
                  decoration: const InputDecoration(
                      labelText: 'نوع الحساب',
                      prefixIcon: Icon(Icons.category_outlined),
                      border: OutlineInputBorder()),
                  items: [
                    const DropdownMenuItem(value: 'الكل', child: Text('كل الحسابات')),
                    DropdownMenuItem(value: 'الرعويين', child: Text('حسابات ${app.term('sellerPlural')}')),
                    DropdownMenuItem(value: 'العملاء', child: Text('حسابات ${app.term('customerPlural')}')),
                    const DropdownMenuItem(value: 'الحسابات العامة', child: Text('الحسابات العامة')),
                  ],
                  onChanged: (value) => setState(() {
                    accountTypeFilter = value ?? 'الكل';
                    accountId = null;
                    visible = 50;
                  }),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: accounts.contains(accountId) ? accountId : null,
                  decoration: const InputDecoration(
                      labelText: 'اختر الحساب',
                      prefixIcon: Icon(Icons.account_balance_outlined),
                      border: OutlineInputBorder()),
                  items: [
                    const DropdownMenuItem<String>(
                        value: null, child: Text('كل الحسابات')),
                    ...accounts.map((id) => DropdownMenuItem(
                        value: id, child: Text(_bookAccountName(app, id))))
                  ],
                  onChanged: (value) => setState(() {
                    accountId = value;
                    visible = 50;
                  }),
                ),
                const SizedBox(height: 8),
                TextField(
                    onChanged: (value) => setState(() {
                          query = value;
                          visible = 50;
                        }),
                    decoration: const InputDecoration(
                        labelText: 'بحث في المرجع أو البيان',
                        prefixIcon: Icon(Icons.search),
                        border: OutlineInputBorder())),
                const SizedBox(height: 8),
                _bookEntryFilter(
                    value: entryFilter,
                    onChanged: (value) => setState(() {
                          entryFilter = value ?? 'الكل';
                          visible = 50;
                        })),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _chooseColumns,
                  icon: const Icon(Icons.view_column_outlined),
                  label: Text('اختيار الأعمدة (${columns.length})'),
                ),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(
                      child: OutlinedButton.icon(
                          onPressed: () => _pickDate(true),
                          icon: const Icon(Icons.date_range),
                          label: Text(
                              from == null ? 'من تاريخ' : _bookDate(from!)))),
                  const SizedBox(width: 8),
                  Expanded(
                      child: OutlinedButton.icon(
                          onPressed: () => _pickDate(false),
                          icon: const Icon(Icons.event),
                          label:
                              Text(to == null ? 'إلى تاريخ' : _bookDate(to!)))),
                ]),
                const SizedBox(height: 12),
                if (entries.isEmpty)
                  const _BookEmpty(
                      text: 'اختر حسابًا أو عدّل الفلاتر لعرض حركات الأستاذ.')
                else
                  ...shown.map((entry) => _LedgerEntryTile(
                      entry: entry,
                      running: runningById[entry.id] ?? 0,
                      accountName: _bookAccountName(app, entry.accountId),
                      columns: columns)),
                if (shown.length < entries.length)
                  Center(
                      child: OutlinedButton.icon(
                          onPressed: () => setState(() => visible += 50),
                          icon: const Icon(Icons.expand_more),
                          label: Text(
                              'عرض المزيد (${entries.length - shown.length})'))),
              ],
            ),
          );
        },
      );
}

class _BookDefinitionCard extends StatelessWidget {
  const _BookDefinitionCard(
      {required this.title, required this.text, required this.icon});
  final String title;
  final String text;
  final IconData icon;
  @override
  Widget build(BuildContext context) => Card(
      child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CircleAvatar(child: Icon(icon)),
            const SizedBox(width: 12),
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text(title,
                      style: const TextStyle(
                          fontWeight: FontWeight.w900, fontSize: 17)),
                  const SizedBox(height: 4),
                  Text(text, style: Theme.of(context).textTheme.bodySmall)
                ]))
          ])));
}

class _BookSummary extends StatelessWidget {
  const _BookSummary({
    required this.previous,
    required this.debit,
    required this.credit,
    required this.balance,
  });
  final double previous;
  final double debit;
  final double credit;
  final double balance;
  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          _BookMetric(label: 'الرصيد السابق', value: previous, color: Colors.grey),
          _BookMetric(label: 'إجمالي ما عليه (مدين)', value: debit, color: Colors.orange),
          _BookMetric(label: 'إجمالي ما له (دائن)', value: credit, color: Colors.blue),
          _BookMetric(
              label: 'الرصيد النهائي: ${balanceDirection(balance)}',
              value: balance.abs(),
              color: balance >= 0 ? Colors.red : Colors.green),
        ],
      );
}

class _BookMetric extends StatelessWidget {
  const _BookMetric(
      {required this.label, required this.value, required this.color});
  final String label;
  final double value;
  final Color color;
  @override
  Widget build(BuildContext context) => Card(
      child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
          child: Column(children: [
            Text(formatWholeDown(value),
                style: TextStyle(
                    fontWeight: FontWeight.w900, color: color, fontSize: 15)),
            const SizedBox(height: 4),
            Text(label,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 10))
          ])));
}

class _BookEmpty extends StatelessWidget {
  const _BookEmpty({required this.text});
  final String text;
  @override
  Widget build(BuildContext context) => Card(
      child: Padding(
          padding: const EdgeInsets.all(28),
          child: Center(child: Text(text, textAlign: TextAlign.center))));
}

class _JournalEntryTile extends StatelessWidget {
  const _JournalEntryTile(
      {required this.entry, required this.accountName, required this.columns});
  final LedgerEntry entry;
  final String accountName;
  final Set<String> columns;
  @override
  Widget build(BuildContext context) {
    final details = <String>[];
    if (columns.contains('date')) details.add(_bookDate(entry.createdAt));
    if (columns.contains('reference')) details.add(entry.reference);
    if (columns.contains('description')) details.add(_journalDescription(AppStore.instance, entry));
    if (columns.contains('debit')) {
      details.add('مدين: ${formatWholeDown(entry.debit)}');
    }
    if (columns.contains('credit')) {
      details.add('دائن: ${formatWholeDown(entry.credit)}');
    }
    final title = columns.contains('account') ? accountName : 'قيد يومي';
    return Card(
        child: ListTile(
            leading: CircleAvatar(
                child: Icon(entry.debit > 0
                    ? Icons.arrow_downward
                    : Icons.arrow_upward)),
            title: Text(title,
                style: const TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text(details.join('\n')),
            isThreeLine: details.length > 1,
            trailing: columns.contains('balance')
                ? Text(formatBalanceWithDirection(entry.balanceEffect),
                    textAlign: TextAlign.end)
                : null));
  }
}

class _LedgerEntryTile extends StatelessWidget {
  const _LedgerEntryTile(
      {required this.entry,
      required this.running,
      required this.accountName,
      required this.columns});
  final LedgerEntry entry;
  final double running;
  final String accountName;
  final Set<String> columns;
  @override
  Widget build(BuildContext context) {
    final details = <String>[];
    if (columns.contains('date')) details.add(_bookDate(entry.createdAt));
    if (columns.contains('reference')) details.add(entry.reference);
    if (columns.contains('description')) details.add(_journalDescription(AppStore.instance, entry));
    if (columns.contains('debit')) {
      details.add('مدين: ${formatWholeDown(entry.debit)}');
    }
    if (columns.contains('credit')) {
      details.add('دائن: ${formatWholeDown(entry.credit)}');
    }
    final title = columns.contains('account') ? accountName : 'حركة أستاذ';
    return Card(
        child: ListTile(
            title: Text(title,
                style: const TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text(details.join('\n')),
            isThreeLine: details.length > 1,
            trailing: columns.contains('balance')
                ? Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                        const Text('الرصيد', style: TextStyle(fontSize: 10)),
                        Text(formatBalanceWithDirection(running),
                            style: const TextStyle(fontWeight: FontWeight.w800))
                      ])
                : null));
  }
}
