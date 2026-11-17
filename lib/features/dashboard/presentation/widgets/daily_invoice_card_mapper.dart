import '../../../../core/store/app_store.dart';
import 'daily_invoice_card.dart';

/// يحول نماذج التطبيق الحالية إلى النموذج الذي تحتاجه بطاقة الفاتورة.
class DailyInvoiceCardMapper {
  const DailyInvoiceCardMapper._();

  /// يبني بطاقة لطرف واحد خلال يوم محدد.
  ///
  /// إذا كان الطرف هو الرعوي، تُستخدم قيمة [SaleRecord.net].
  /// وإذا كان الطرف هو العميل، تُستخدم قيمة [SaleRecord.customerTotal]
  /// لأنها تتضمن قيمة المنتج وصلحة العميل.
  static DailyInvoiceCardData fromSales({
    required List<SaleRecord> sales,
    required String partyId,
    required String accountName,
    required DateTime date,
    required String companyTitle,
    String Function(String id)? partyNameForId,
    required double previousBalance,
    required double dailyMovement,
    required double closingBalance,
    String currency = 'ريال',
    String movementDescription = '',
    String amountInWords = '',
  }) {
    final validSales = sales
        .where(
          (sale) =>
              !sale.voided &&
              (sale.sellerId == partyId || sale.customerId == partyId),
        )
        .toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));

    final lines = validSales.map((sale) {
      final isSeller = sale.sellerId == partyId;
      final otherPartyId = isSeller ? sale.customerId : sale.sellerId;
      final otherParty = partyNameForId?.call(otherPartyId) ?? otherPartyId;
      final sideLabel = isSeller ? 'بيع إلى' : 'شراء من';
      final productLabel =
          '${sale.productType} — ${displayProductSubtype(sale.productSubtype)}'
              .trim();
      final note = '$sideLabel $otherParty · $productLabel';

      return DailyInvoiceSaleLine(
        note: note,
        quantity: sale.quantity,
        unitPrice: sale.unitPrice,
        total: isSeller ? sale.net : sale.customerTotal,
      );
    }).toList();

    final commission = validSales.fold<double>(
      0,
      (sum, sale) =>
          sum + (sale.sellerId == partyId ? sale.fees : sale.customerFee),
    );

    return DailyInvoiceCardData(
      date: date,
      accountName: accountName,
      companyTitle: companyTitle,
      previousBalance: previousBalance,
      lines: lines,
      commission: commission,
      dailyMovement: dailyMovement,
      closingBalance: closingBalance,
      currency: currency,
      movementDescription: movementDescription,
      amountInWords: amountInWords,
    );
  }

  /// يبني بطاقة يومية من AppStore مع تصفية اليوم والطرف تلقائيًا.
  static DailyInvoiceCardData fromStore({
    required AppStore store,
    required String partyId,
    required DateTime day,
    required double previousBalance,
    required double dailyMovement,
    required double closingBalance,
    String? companyTitle,
    String? currency,
    String movementDescription = '',
    String amountInWords = '',
  }) {
    final dayStart = DateTime(day.year, day.month, day.day);
    final dayEnd = dayStart.add(const Duration(days: 1));
    final party = store.findParty(partyId);

    final daySales = store.sales.where((sale) {
      final belongsToParty =
          sale.sellerId == partyId || sale.customerId == partyId;
      final belongsToDay =
          !sale.createdAt.isBefore(dayStart) && sale.createdAt.isBefore(dayEnd);
      return belongsToParty && belongsToDay;
    }).toList();

    return fromSales(
      sales: daySales,
      partyId: partyId,
      accountName: party?.name ?? partyId,
      date: dayStart,
      companyTitle: companyTitle ?? store.companyName,
      partyNameForId: (id) => store.findParty(id)?.name ?? id,
      previousBalance: previousBalance,
      dailyMovement: dailyMovement,
      closingBalance: closingBalance,
      currency: currency ?? store.currency,
      movementDescription: movementDescription,
      amountInWords: amountInWords,
    );
  }
}

/// مثال الربط داخل build:
///
/// ```dart
/// final invoiceData = DailyInvoiceCardMapper.fromStore(
///   store: store,
///   partyId: partyId,
///   day: selectedDay,
///   previousBalance: previousBalance,
///   dailyMovement: debit - credit,
///   closingBalance: closingBalance,
///   movementDescription: 'لكم من حساب صندوق السوق',
/// );
///
/// return DailyInvoiceCard(data: invoiceData);
/// ```
