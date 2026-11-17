import 'package:flutter/material.dart';

import '../../../core/fiscal/fiscal_archive_view_service.dart';
import '../../../core/reports/report_export_service.dart';
import '../../../core/reports/unified_pdf_service.dart';
import '../../../core/store/app_store.dart';
import '../../../core/utils/number_formatters.dart';

class FiscalArchiveViewerPage extends StatefulWidget {
  const FiscalArchiveViewerPage({super.key});

  @override
  State<FiscalArchiveViewerPage> createState() =>
      _FiscalArchiveViewerPageState();
}

class _FiscalArchiveViewerPageState extends State<FiscalArchiveViewerPage> {
  final _service = FiscalArchiveViewService.instance;
  final _searchController = TextEditingController();

  List<FiscalArchiveCatalogEntry> _archives = const [];
  FiscalArchiveCatalogEntry? _selectedArchive;
  FiscalArchiveSnapshot? _snapshot;
  FiscalArchiveParty? _selectedParty;
  String _movementFilter = 'الكل';
  DateTime? _from;
  DateTime? _to;
  int _visibleLimit = 50;
  bool _loading = true;
  bool _busy = false;
  String _message = 'جاري قراءة الأرشيفات المحلية...';

  @override
  void initState() {
    super.initState();
    _loadArchives();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadArchives() async {
    try {
      final archives = await _service.listArchives();
      if (!mounted) return;
      setState(() {
        _archives = archives;
        _loading = false;
        _message = archives.isEmpty
            ? 'لا توجد سنوات مغلقة جاهزة للعرض'
            : 'اختر سنة مغلقة ثم أدخل كلمة مرور الأرشيف';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _message = 'تعذر قراءة سجل الأرشيف: $error';
      });
    }
  }

  Future<String?> _password() async {
    final controller = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('فتح أرشيف السنة'),
        content: TextField(
          controller: controller,
          autofocus: true,
          obscureText: true,
          textDirection: TextDirection.ltr,
          decoration: const InputDecoration(
            labelText: 'كلمة مرور الأرشيف',
            helperText:
                'تُستخدم للقراءة فقط ولا يتم استيراد الأرشيف إلى SQLite',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text),
            child: const Text('فتح للقراءة'),
          ),
        ],
      ),
    );
    controller.dispose();
    final normalized = value?.trim() ?? '';
    return normalized.isEmpty ? null : normalized;
  }

  Future<void> _openArchive(FiscalArchiveCatalogEntry archive) async {
    if (_busy) return;
    final password = await _password();
    if (password == null) return;
    setState(() {
      _busy = true;
      _selectedArchive = archive;
      _message = 'جاري فك تشفير أرشيف سنة ${archive.year} للعرض فقط...';
    });
    try {
      final snapshot = await _service.openArchive(
        archive,
        password: password,
      );
      if (!mounted) return;
      setState(() {
        _snapshot = snapshot;
        _selectedParty = null;
        _searchController.clear();
        _movementFilter = 'الكل';
        _from = null;
        _to = null;
        _visibleLimit = 50;
        _message =
            'تم فتح أرشيف سنة ${archive.year} للقراءة فقط — لم تُستورد البيانات إلى SQLite';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _message = 'تعذر فتح أرشيف سنة ${archive.year}: $error');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر فتح الأرشيف: $error')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickDate({required bool from}) async {
    final initial = from ? (_from ?? DateTime.now()) : (_to ?? DateTime.now());
    final selected = await showDatePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      initialDate: initial,
    );
    if (selected == null || !mounted) return;
    setState(() {
      if (from) {
        _from = selected;
      } else {
        _to = selected;
      }
      _visibleLimit = 50;
    });
  }

  List<FiscalArchiveParty> get _filteredParties {
    final snapshot = _snapshot;
    if (snapshot == null) return const [];
    return snapshot.searchSellers(_searchController.text);
  }

  FiscalArchiveStatement? _statementForSelected() {
    final snapshot = _snapshot;
    final party = _selectedParty;
    if (snapshot == null || party == null) return null;
    return snapshot.statementFor(
      party.id,
      movementFilter: _movementFilter,
      from: _from,
      to: _to,
    );
  }

  Future<void> _previewPdf(FiscalArchiveStatement statement) async {
    final report = ReportTable(
      title:
          'كشف أرشيف ${statement.party.name} — سنة ${_selectedArchive?.year ?? ''}',
      headers: const [
        'التاريخ',
        'نوع الحركة',
        'المرجع',
        'البيان',
        'عليه',
        'له',
        'الأثر',
      ],
      rows: statement.rows
          .map((row) => [
                _date(row.date),
                row.kind,
                row.reference,
                row.description,
                formatWholeDown(row.debit),
                formatWholeDown(row.credit),
                formatWholeDown(row.effect),
              ])
          .toList(growable: false),
      totals: [
        [
          'الإجمالي الكلي',
          '',
          '',
          '',
          formatWholeDown(statement.debit),
          formatWholeDown(statement.credit),
          formatWholeDown(statement.balance),
        ],
      ],
    );
    await UnifiedPdfService.preview(
      context,
      PdfRequest(
        kind: PdfReportKind.singleTable,
        title: report.title,
        store: AppStore.instance,
        report: report,
        fileName:
            'archive_${_selectedArchive?.year ?? 'year'}_${statement.party.id}.pdf',
        canChangeOrientation: false,
        canChangePageFormat: false,
      ),
    );
  }

  String _date(DateTime value) =>
      '${value.day.toString().padLeft(2, '0')}/${value.month.toString().padLeft(2, '0')}/${value.year}';

  String _archiveSource(FiscalArchiveCatalogEntry archive) {
    if (archive.hasLocalCopy) return 'نسخة محلية مشفرة متاحة';
    if (archive.hasDriveCopy)
      return 'النسخة المحلية غير متاحة — سيُستخدم Google Drive';
    return 'مصدر الأرشيف غير متاح';
  }

  Widget _summaryTile(String label, double value, Color color) => Expanded(
        child: Container(
          margin: const EdgeInsets.all(4),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
          decoration: BoxDecoration(
            color: color.withValues(alpha: .10),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            children: [
              Text(label, textAlign: TextAlign.center),
              const SizedBox(height: 4),
              Text(
                '${formatWholeDown(value)} ${AppStore.instance.currency}',
                textAlign: TextAlign.center,
                style: TextStyle(fontWeight: FontWeight.w900, color: color),
              ),
            ],
          ),
        ),
      );

  Widget _buildArchiveCard(FiscalArchiveCatalogEntry archive) => Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.lock_outline),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'السنة المالية ${archive.year}',
                      style: const TextStyle(fontWeight: FontWeight.w900),
                    ),
                  ),
                  Text('${archive.recordCount} سجل'),
                ],
              ),
              const SizedBox(height: 8),
              Text(_archiveSource(archive)),
              if (archive.closedAt != null)
                Text('أُغلقت في: ${archive.closedAt!.toLocal()}'),
              const SizedBox(height: 10),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: FilledButton.icon(
                  onPressed: _busy ? null : () => _openArchive(archive),
                  icon: const Icon(Icons.visibility_outlined),
                  label: const Text('فتح للقراءة فقط'),
                ),
              ),
            ],
          ),
        ),
      );

  Widget _buildPartyResults() {
    final parties = _filteredParties;
    if (parties.isEmpty) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(16),
          child: Text('لا يوجد رعوي مطابق للبحث داخل هذه السنة.'),
        ),
      );
    }
    return Card(
      child: Column(
        children: [
          for (final party in parties.take(30))
            ListTile(
              leading: const CircleAvatar(child: Icon(Icons.person_outline)),
              title: Text(party.name),
              subtitle:
                  Text(party.phone.isEmpty ? 'معرف: ${party.id}' : party.phone),
              trailing: const Icon(Icons.chevron_left),
              selected: _selectedParty?.id == party.id,
              onTap: () => setState(() {
                _selectedParty = party;
                _visibleLimit = 50;
              }),
            ),
        ],
      ),
    );
  }

  Widget _buildStatement(FiscalArchiveStatement statement) {
    final visibleRows =
        statement.rows.take(_visibleLimit).toList(growable: false);
    final hasMore = visibleRows.length < statement.rows.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(Icons.lock_outline),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'كشف ${statement.party.name} — قراءة فقط',
                        style: const TextStyle(fontWeight: FontWeight.w900),
                      ),
                    ),
                    IconButton(
                      tooltip: 'معاينة PDF',
                      onPressed: () => _previewPdf(statement),
                      icon: const Icon(Icons.picture_as_pdf_outlined),
                    ),
                  ],
                ),
                const Text('بيانات السنة المؤرشفة لا يمكن تعديلها أو حذفها.'),
                const SizedBox(height: 8),
                Row(
                  children: [
                    _summaryTile('عليه', statement.debit, Colors.red),
                    _summaryTile('له', statement.credit, Colors.green),
                    _summaryTile('الرصيد', statement.balance, Colors.indigo),
                  ],
                ),
              ],
            ),
          ),
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'الحركات: ${statement.rows.length} سجل',
                  style: const TextStyle(fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 8),
                ...visibleRows.map(
                  (row) => ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text('${_date(row.date)} — ${row.kind}'),
                    subtitle: Text(
                      row.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Text(
                      formatWholeDown(row.effect),
                      style: TextStyle(
                        color: row.effect < 0 ? Colors.red : Colors.green,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
                if (hasMore)
                  OutlinedButton.icon(
                    onPressed: () => setState(() => _visibleLimit += 50),
                    icon: const Icon(Icons.expand_more),
                    label: Text(
                        'تحميل 50 حركة إضافية (${statement.rows.length - visibleRows.length} متبقية)'),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Scaffold(
        appBar: AppBar(title: const Text('أرشيف السنوات المالية')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    final statement = _statementForSelected();
    return Scaffold(
      appBar: AppBar(
        title: const Text('أرشيف السنوات المالية'),
        actions: [
          IconButton(
            tooltip: 'تحديث القائمة',
            onPressed: _busy ? null : _loadArchives,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Directionality(
        textDirection: TextDirection.rtl,
        child: RefreshIndicator(
          onRefresh: _loadArchives,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: [
              Card(
                color: Theme.of(context).colorScheme.primaryContainer,
                child: const Padding(
                  padding: EdgeInsets.all(14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.lock_outline),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'الأرشيف للقراءة فقط. لا يتم استيراد بيانات السنة المغلقة إلى SQLite الحالية، ولا يمكن تعديل أو حذف سجلاته من هذه الشاشة.',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(_message, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              if (_archives.isEmpty)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(
                      'بعد تنفيذ إقفال سنوي ناجح سيظهر الأرشيف هنا. إذا كان الأرشيف في Google Drive فقط، افتح شاشة نسخ Google Drive وسجّل الدخول أولًا.',
                    ),
                  ),
                ),
              ..._archives.map(_buildArchiveCard),
              if (_snapshot != null) ...[
                const SizedBox(height: 10),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'أرشيف سنة ${_snapshot!.year} — ${_snapshot!.parties.length} طرفًا، ${_snapshot!.sales.length} عملية بيع، ${_snapshot!.ledgerEntries.length} قيدًا',
                          style: const TextStyle(fontWeight: FontWeight.w900),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _searchController,
                          onChanged: (_) => setState(() {}),
                          textDirection: TextDirection.rtl,
                          decoration: const InputDecoration(
                            labelText: 'ابحث باسم الرعوي أو الهاتف أو المعرف',
                            prefixIcon: Icon(Icons.search),
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text('اختر رعويًا لعرض كشفه التفصيلي:'),
                      ],
                    ),
                  ),
                ),
                _buildPartyResults(),
                if (_selectedParty != null) ...[
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          DropdownButtonFormField<String>(
                            initialValue: _movementFilter,
                            decoration:
                                const InputDecoration(labelText: 'نوع الحركة'),
                            items: const [
                              'الكل',
                              'مبيعات',
                              'دفعات',
                              'مسلمات',
                            ]
                                .map((item) => DropdownMenuItem(
                                      value: item,
                                      child: Text(item),
                                    ))
                                .toList(),
                            onChanged: (value) => setState(() {
                              _movementFilter = value ?? 'الكل';
                              _visibleLimit = 50;
                            }),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: () => _pickDate(from: true),
                                  icon: const Icon(Icons.date_range),
                                  label: Text(_from == null
                                      ? 'من تاريخ'
                                      : 'من ${_date(_from!)}'),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: () => _pickDate(from: false),
                                  icon: const Icon(Icons.event),
                                  label: Text(_to == null
                                      ? 'إلى تاريخ'
                                      : 'إلى ${_date(_to!)}'),
                                ),
                              ),
                            ],
                          ),
                          if (_from != null || _to != null)
                            Align(
                              alignment: AlignmentDirectional.centerEnd,
                              child: TextButton(
                                onPressed: () => setState(() {
                                  _from = null;
                                  _to = null;
                                  _visibleLimit = 50;
                                }),
                                child: const Text('مسح الفترة'),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (statement != null)
                    _buildStatement(statement)
                  else
                    const Card(
                      child: Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('لا توجد حركات مطابقة للفلاتر الحالية.'),
                      ),
                    ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}
