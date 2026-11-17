import 'package:flutter/material.dart';

import '../../../../core/ledger/ledger_store.dart';
import '../../../../core/store/app_store.dart';
import 'daily_invoice_card.dart';
import 'daily_invoice_card_mapper.dart';

/// قائمة بطاقات فاتورة البيع اليومية داخل شاشة Ledger.
///
/// كل تاريخ يظهر كبطاقة مستقلة، ويتم ترتيب البطاقات من الأحدث إلى الأقدم.
/// تستمع القائمة إلى AppStore وLedgerStore حتى تتحدث بعد إضافة أو تعديل حركة.
class LedgerDailyInvoiceList extends StatelessWidget {
  const LedgerDailyInvoiceList({
    super.key,
    required this.store,
    required this.partyId,
    this.from,
    this.to,
    this.currency,
    this.companyTitle,
    this.previousBalanceForDay,
    this.dailyMovementForDay,
    this.closingBalanceForDay,
    this.amountInWordsForDay,
    this.onCardTap,
    this.shrinkWrap = false,
    this.physics,
  });

  final AppStore store;
  final String partyId;
  final DateTime? from;
  final DateTime? to;
  final String? currency;
  final String? companyTitle;

  /// الرصيد السابق قبل بداية اليوم.
  final double Function(DateTime day)? previousBalanceForDay;

  /// صافي الحركة في اليوم، مثل المدين ناقص الدائن.
  final double Function(DateTime day)? dailyMovementForDay;

  /// الرصيد النهائي بعد حركات اليوم.
  final double Function(DateTime day)? closingBalanceForDay;

  final String Function(DateTime day)? amountInWordsForDay;
  final ValueChanged<DateTime>? onCardTap;
  final bool shrinkWrap;
  final ScrollPhysics? physics;

  DateTime _dayStart(DateTime date) =>
      DateTime(date.year, date.month, date.day);

  DateTime _dayEnd(DateTime date) =>
      _dayStart(date).add(const Duration(days: 1));

  bool _inRange(DateTime date) {
    final start = from == null ? null : _dayStart(from!);
    final end = to == null ? null : _dayEnd(to!);
    return (start == null || !date.isBefore(start)) &&
        (end == null || date.isBefore(end));
  }

  /// يجمع المبيعات الفعلية حسب اليوم، ولا ينشئ أيامًا فارغة.
  List<DateTime> _groupedDays() {
    final uniqueDays = <String, DateTime>{};
    for (final sale in store.sales) {
      if (sale.voided ||
          (sale.sellerId != partyId && sale.customerId != partyId) ||
          !_inRange(sale.createdAt)) {
        continue;
      }
      final day = _dayStart(sale.createdAt);
      final key = '${day.year}-${day.month}-${day.day}';
      uniqueDays[key] = day;
    }

    final days = uniqueDays.values.toList()..sort((a, b) => b.compareTo(a));
    return days;
  }

  DailyInvoiceCardData _cardData(DateTime day) {
    return DailyInvoiceCardMapper.fromStore(
      store: store,
      partyId: partyId,
      day: day,
      companyTitle: companyTitle,
      currency: currency,
      previousBalance: previousBalanceForDay?.call(day) ?? 0,
      dailyMovement: dailyMovementForDay?.call(day) ?? 0,
      closingBalance: closingBalanceForDay?.call(day) ?? 0,
      amountInWords: amountInWordsForDay?.call(day) ?? '',
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[
        store,
        LedgerStore.instance,
      ]),
      builder: (context, _) {
        final days = _groupedDays();

        if (days.isEmpty) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('لا توجد فواتير خلال الفترة المحددة'),
            ),
          );
        }

        return ListView.separated(
          shrinkWrap: shrinkWrap,
          physics: physics,
          padding: const EdgeInsets.all(12),
          itemCount: days.length,
          separatorBuilder: (_, __) => const SizedBox(height: 12),
          itemBuilder: (context, index) {
            final day = days[index];
            final data = _cardData(day);
            return DailyInvoiceCard(
              data: data,
              onTap: onCardTap == null ? null : () => onCardTap!(day),
            );
          },
        );
      },
    );
  }
}

/// مثال إدماج داخل شاشة Ledger:
///
/// ```dart
/// class LedgerPage extends StatelessWidget {
///   const LedgerPage({super.key, required this.store});
///   final AppStore store;
///
///   @override
///   Widget build(BuildContext context) {
///     return Scaffold(
///       appBar: AppBar(title: const Text('دفتر الأستاذ')),
///       body: LedgerDailyInvoiceList(
///         store: store,
///         partyId: selectedPartyId,
///         from: selectedFrom,
///         to: selectedTo,
///         previousBalanceForDay: (day) => ledgerPreviousBalance(store, selectedPartyId, day),
///         dailyMovementForDay: (day) => ledgerDailyMovement(store, selectedPartyId, day),
///         closingBalanceForDay: (day) => ledgerClosingBalance(store, selectedPartyId, day),
///         onCardTap: (day) {
///           // افتح تفاصيل كل حركات ذلك اليوم.
///         },
///       ),
///     );
///   }
/// }
/// ```
