import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import '../lib/core/advanced/advanced_store.dart';
import '../lib/core/ledger/ledger_store.dart';
import '../lib/core/reports/optimized_report_export_service.dart';
import '../lib/core/reports/report_cache.dart';
import '../lib/core/reports/report_export_service.dart';
import '../lib/core/store/app_store.dart';

Future<Map<String, dynamic>> loadBackup(String path) async {
  final root = jsonDecode(await File(path).readAsString(encoding: utf8))
      as Map<String, dynamic>;
  final raw = Map<String, dynamic>.from(root['data'] as Map);
  dynamic decode(dynamic value) {
    if (value is! String) return value;
    try {
      return jsonDecode(value);
    } catch (_) {
      return value;
    }
  }

  return {for (final entry in raw.entries) entry.key: decode(entry.value)};
}

List<Map<String, dynamic>> rows(Map<String, dynamic> data, String key) =>
    ((data[key] as List?) ?? const [])
        .map((item) => Map<String, dynamic>.from(item as Map))
        .toList();

void loadIntoStores(Map<String, dynamic> data) {
  final store = AppStore.instance;
  store.parties
    ..clear()
    ..addAll(rows(data, 'parties').map(Party.fromJson));
  store.sales
    ..clear()
    ..addAll(rows(data, 'sales').map(SaleRecord.fromJson));
  store.payments
    ..clear()
    ..addAll(rows(data, 'payments').map(PaymentRecord.fromJson));
  store.cashBoxes
    ..clear()
    ..addAll(rows(data, 'cash_boxes').map(CashBox.fromJson));
  store.cashMovements
    ..clear()
    ..addAll(rows(data, 'cash_movements').map(CashMovement.fromJson));
  store.sellerSettlements
    ..clear()
    ..addAll(rows(data, 'seller_settlements').map(SellerSettlement.fromJson));
  store.dailyTaxes
    ..clear()
    ..addAll(rows(data, 'daily_taxes').map(DailyTaxRecord.fromJson));

  final ledger = LedgerStore.instance;
  ledger.entries
    ..clear()
    ..addAll(rows(data, 'ledger_entries').map(LedgerEntry.fromJson));

  final advanced = AdvancedStore.instance;
  advanced.expenses
    ..clear()
    ..addAll(rows(data, 'advanced_expenses').map(ExpenseRecord.fromJson));
  advanced.expenseAccounts
    ..clear()
    ..addAll(
        rows(data, 'advanced_expense_accounts').map(ExpenseAccount.fromJson));

  ReportCacheRevision.invalidate();
  ReportExportService.clearCache();
  OptimizedReportExportService.clearCache();
}

Future<_PerformanceResult> measureReport({
  required AppStore store,
  required String title,
}) async {
  var heartbeat = 0;
  final timer = Timer.periodic(const Duration(milliseconds: 16), (_) {
    heartbeat++;
  });
  final stopwatch = Stopwatch()..start();
  Uint8List? bytes;
  try {
    bytes = await OptimizedReportExportService.generateReportPdf(
      store: store,
      reportTitle: title,
      filter: const ReportFilter(),
    );
  } finally {
    timer.cancel();
    stopwatch.stop();
  }
  return _PerformanceResult(
    elapsed: stopwatch.elapsed,
    heartbeatCount: heartbeat,
    bytes: bytes.length,
  );
}

class _PerformanceResult {
  const _PerformanceResult({
    required this.elapsed,
    required this.heartbeatCount,
    required this.bytes,
  });
  final Duration elapsed;
  final int heartbeatCount;
  final int bytes;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('report worker remains responsive with 3,000 operations', () async {
    final data = await loadBackup(
        '/home/ubuntu/market_accounting/market_accounting_3000_named_light_backup.json');
    loadIntoStores(data);
    final result = await measureReport(
      store: AppStore.instance,
      title: 'تقرير المبيعات التفصيلي',
    );
    expect(result.bytes, greaterThan(0));
    expect(result.heartbeatCount, greaterThan(0),
        reason: 'يجب أن يبقى خيط الواجهة قادرًا على تنفيذ نبضات أثناء التقرير');
    print('PERF_3000 elapsed_ms=${result.elapsed.inMilliseconds} '
        'heartbeats=${result.heartbeatCount} pdf_bytes=${result.bytes}');
  },
      timeout: const Timeout(Duration(minutes: 3)),
      skip: !File('/home/ubuntu/market_accounting/market_accounting_3000_named_light_backup.json').existsSync()
          ? 'يتطلب ملف بيانات أداء 3000 عملية غير مرفق بالمستودع.'
          : false);

  test('report worker remains responsive with 10,000 operations', () async {
    final data = await loadBackup(
        '/home/ubuntu/market_accounting/market_accounting_10000_named_real_names_backup.json');
    loadIntoStores(data);
    final result = await measureReport(
      store: AppStore.instance,
      title: 'تقرير المبيعات التفصيلي',
    );
    expect(result.bytes, greaterThan(0));
    expect(result.heartbeatCount, greaterThan(0),
        reason: 'يجب ألا يتوقف خيط الواجهة أثناء التجميع والتوليد');
    print('PERF_10000 elapsed_ms=${result.elapsed.inMilliseconds} '
        'heartbeats=${result.heartbeatCount} pdf_bytes=${result.bytes}');
  },
      timeout: const Timeout(Duration(minutes: 5)),
      skip: !File('/home/ubuntu/market_accounting/market_accounting_10000_named_real_names_backup.json').existsSync()
          ? 'يتطلب ملف بيانات أداء 10000 عملية غير مرفق بالمستودع.'
          : false);
}
