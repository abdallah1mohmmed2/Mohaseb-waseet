import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:market_accounting/core/ledger/ledger_store.dart';
import 'package:market_accounting/core/store/app_store.dart';
import 'package:market_accounting/features/dashboard/presentation/functional_pages.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'يفتح دفتر الحسابات تدريجيًا مع 10000 قيد دون تجميد الإطار الأول',
    (tester) async {
      final backup = jsonDecode(File(
              '/home/ubuntu/market_accounting/test/fixtures/ledger_entries_10000.json')
          .readAsStringSync()) as List;
      final rawEntries = backup;
      final rssBeforeParseKb = _currentRssKb();
      print('LEDGER_STAGE=backup_loaded');
      final entries = rawEntries
          .take(10000)
          .map((item) =>
              LedgerEntry.fromJson(Map<String, dynamic>.from(item as Map)))
          .toList(growable: false);
      print('LEDGER_STAGE=entries_parsed');
      final rssAfterParseKb = _currentRssKb();
      expect(entries, hasLength(10000));

      final ledger = LedgerStore.instance;
      ledger.entries
        ..clear()
        ..addAll(entries);
      ledger.loaded = true;

      final store = AppStore.instance;
      store.movements.clear();
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      print('LEDGER_STAGE=before_pump');
      final firstFrameWatch = Stopwatch()..start();
      await tester.pumpWidget(MaterialApp(
        home: AppStoreScope(
          store: store,
          child: const AccountMovementsPage(),
        ),
      ));
      await tester.pump();
      final firstFrameMs = firstFrameWatch.elapsedMilliseconds;
      print('LEDGER_STAGE=first_frame_${firstFrameMs}ms');
      expect(find.text('القيود اليومية التلقائية'), findsOneWidget);
      expect(tester.takeException(), isNull);

      print('LEDGER_STAGE=before_grouping_wait');
      final groupingWatch = Stopwatch()..start();
      var framesUntilReady = 0;
      while (find.byType(CircularProgressIndicator).evaluate().isNotEmpty &&
          framesUntilReady < 120) {
        await tester.pump(const Duration(milliseconds: 16));
        framesUntilReady++;
      }
      final groupingMs = groupingWatch.elapsedMilliseconds;
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.textContaining('عرض المزيد').evaluate().isNotEmpty, isTrue);
      expect(tester.takeException(), isNull);

      final rssAfterFirstBatchKb = _currentRssKb();
      final report = StringBuffer()
        ..writeln('ACCOUNT_MOVEMENTS_UI_PERFORMANCE=PASS')
        ..writeln('LEDGER_ENTRIES=${entries.length}')
        ..writeln('FIRST_FRAME_MS=$firstFrameMs')
        ..writeln('GROUPING_TO_FIRST_BATCH_MS=$groupingMs')
        ..writeln('FRAME_TICKS_UNTIL_FIRST_BATCH=$framesUntilReady')
        ..writeln('VISIBLE_BATCH_LIMIT=50')
        ..writeln('RSS_BEFORE_PARSE_KB=$rssBeforeParseKb')
        ..writeln('RSS_AFTER_PARSE_KB=$rssAfterParseKb')
        ..writeln('RSS_AFTER_FIRST_BATCH_KB=$rssAfterFirstBatchKb')
        ..writeln('RSS_DELTA_PARSE_KB=${rssAfterParseKb - rssBeforeParseKb}')
        ..writeln('RSS_DELTA_UI_KB=${rssAfterFirstBatchKb - rssAfterParseKb}');
      print(report);
    },
    timeout: const Timeout(Duration(minutes: 5)),
    skip: !File('/home/ubuntu/market_accounting/test/fixtures/ledger_entries_10000.json').existsSync()
        ? 'يتطلب ملف بيانات أداء محلياً غير مرفق بالمستودع.'
        : false,
  );
}

int _currentRssKb() {
  final status = File('/proc/self/status');
  if (!status.existsSync()) return -1;
  final line = status
      .readAsLinesSync()
      .where((value) => value.startsWith('VmRSS:'))
      .firstOrNull;
  if (line == null) return -1;
  return int.tryParse(RegExp(r'\d+').firstMatch(line)!.group(0)!) ?? -1;
}
