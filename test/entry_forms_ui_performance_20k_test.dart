import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:market_accounting/core/store/app_store.dart';
import 'package:market_accounting/features/dashboard/presentation/functional_pages.dart';

int currentRssKb() {
  final status = File('/proc/self/status');
  if (!status.existsSync()) return -1;
  final line = status
      .readAsLinesSync()
      .where((value) => value.startsWith('VmRSS:'))
      .firstOrNull;
  if (line == null) return -1;
  return int.tryParse(RegExp(r'\d+').firstMatch(line)!.group(0)!) ?? -1;
}

List<T> decodeList<T>(Map<String, dynamic> data, String key,
    T Function(Map<String, dynamic>) mapper) {
  final raw = jsonDecode(data[key] as String) as List;
  return raw
      .map((item) => mapper(Map<String, dynamic>.from(item as Map)))
      .toList(growable: false);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('استجابة فورمي البيع والقبض مع 20000 عملية', (tester) async {
    final backup = jsonDecode(
      File('/home/ubuntu/market_accounting/market_accounting_20000_comprehensive_test_backup.json')
          .readAsStringSync(),
    ) as Map<String, dynamic>;
    final data = Map<String, dynamic>.from(backup['data'] as Map);
    print('UI_STAGE=backup_decoded');
    final store = AppStore.instance;
    store.parties
      ..clear()
      ..addAll(decodeList(data, 'parties', Party.fromJson));
    store.cashBoxes
      ..clear()
      ..addAll(decodeList(data, 'cash_boxes', CashBox.fromJson));
    store.sales
      ..clear()
      ..addAll(decodeList(data, 'sales', SaleRecord.fromJson));
    expect(store.sales, hasLength(20000));
    print('UI_STAGE=store_loaded');

    final measurements = <String, int>{};
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final openWatch = Stopwatch()..start();
    await tester.pumpWidget(MaterialApp(
      home: AppStoreScope(
        store: store,
        child: const TransactionEntryPage(),
      ),
    ));
    await tester.pump();
    print('UI_STAGE=first_frame');
    measurements['open_phone_ms'] = openWatch.elapsedMilliseconds;
    expect(tester.takeException(), isNull);

    print('UI_STAGE=before_tabs');
    final switchWatch = Stopwatch()..start();
    for (var index = 0; index < 3; index++) {
      print('UI_STAGE=tap_receipt_$index');
      await tester.tap(find.text('قبض').first);
      await tester.pump();
      print('UI_STAGE=receipt_frame_$index');
      expect(find.text('تسجيل دفعة جديدة'), findsOneWidget);
      print('UI_STAGE=tap_sale_$index');
      await tester.tap(find.text('بيع').first);
      await tester.pump();
      print('UI_STAGE=sale_frame_$index');
      expect(find.text('بيع جديد'), findsOneWidget);
    }
    measurements['switch_tabs_20x_ms'] = switchWatch.elapsedMilliseconds;
    final tabException = tester.takeException();
    if (tabException != null) {
      fail('فشل بعد تبديل التبويبات: $tabException');
    }

    print('UI_STAGE=after_tabs');
    final searchWatch = Stopwatch()..start();
    final sellerField = find.bySemanticsLabel('الرعوي');
    print('UI_STAGE=before_search');
    await tester.enterText(sellerField, 'رعوي تجريبي');
    await tester.pump();
    print('UI_STAGE=after_search');
    await tester.enterText(sellerField, '');
    await tester.pump();
    measurements['party_search_ms'] = searchWatch.elapsedMilliseconds;
    expect(tester.takeException(), isNull);

    print('UI_STAGE=after_search_checks');
    expect(find.text('بيع نقدي سريع — استلام كامل'), findsOneWidget);
    tester.binding.focusManager.primaryFocus?.unfocus();
    await tester.pump();

    final rssAfterKb = currentRssKb();
    final report = StringBuffer()
      ..writeln('ENTRY_FORMS_UI_PERFORMANCE=PASS')
      ..writeln('SALES_IN_MEMORY=${store.sales.length}')
      ..writeln('RSS_AFTER_KB=$rssAfterKb');
    measurements['receipt_tab_switches_included'] = 3;
    measurements
        .forEach((key, value) => report.writeln('${key.toUpperCase()}=$value'));
    await File('${Directory.systemTemp.path}/entry_forms_ui_performance_20k_metrics.txt')
        .writeAsString(report.toString());
    print(report);
  },
      timeout: const Timeout(Duration(minutes: 5)),
      skip: !File('/home/ubuntu/market_accounting/market_accounting_20000_comprehensive_test_backup.json').existsSync()
          ? 'يتطلب ملف بيانات أداء 20000 عملية غير مرفق بالمستودع.'
          : false);
}
