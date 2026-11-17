import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../ledger/ledger_store.dart';
import '../store/app_store.dart';
import '../utils/number_formatters.dart';

class CustomerMessagingService {
  static String normalizeYemenPhone(String raw) {
    var value = raw.replaceAll(RegExp(r'[^0-9+]'), '');
    if (value.startsWith('00')) value = '+${value.substring(2)}';
    if (value.startsWith('+')) return value;
    if (value.startsWith('967')) return '+$value';
    if (value.startsWith('7')) return '+967$value';
    return value;
  }

  static Future<bool> sendSms(
      {required String phone, required String message}) async {
    final number = normalizeYemenPhone(phone);
    if (number.isEmpty) {
      await recordAttempt(
          channel: 'SMS',
          phone: number,
          success: false,
          error: 'رقم الهاتف فارغ');
      return false;
    }
    try {
      final uri =
          Uri(scheme: 'sms', path: number, queryParameters: {'body': message});
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      await recordAttempt(channel: 'SMS', phone: number, success: opened);
      return opened;
    } catch (error) {
      await recordAttempt(
          channel: 'SMS', phone: number, success: false, error: '$error');
      return false;
    }
  }

  static Future<bool> sendWhatsApp(
      {required String phone, required String message}) async {
    final number = normalizeYemenPhone(phone).replaceAll('+', '');
    if (number.isEmpty) {
      await recordAttempt(
          channel: 'WhatsApp',
          phone: number,
          success: false,
          error: 'رقم الهاتف فارغ');
      return false;
    }
    try {
      final uri = Uri.https('wa.me', '/$number', {'text': message});
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      await recordAttempt(
          channel: 'WhatsApp', phone: '+$number', success: opened);
      return opened;
    } catch (error) {
      await recordAttempt(
          channel: 'WhatsApp',
          phone: '+$number',
          success: false,
          error: '$error');
      return false;
    }
  }

  static Future<List<Map<String, dynamic>>> getAttempts() async {
    final preferences = await SharedPreferences.getInstance();
    return (preferences.getStringList('customer_messaging_log') ?? <String>[])
        .map((item) => Map<String, dynamic>.from(jsonDecode(item) as Map))
        .toList();
  }

  static Future<void> clearAttempts() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove('customer_messaging_log');
  }

  static Future<void> recordAttempt(
      {required String channel,
      required String phone,
      required bool success,
      String error = ''}) async {
    final preferences = await SharedPreferences.getInstance();
    final current =
        preferences.getStringList('customer_messaging_log') ?? <String>[];
    current.insert(
        0,
        jsonEncode({
          'channel': channel,
          'phone': phone,
          // هذا يعني فتح شاشة الإنشاء فقط، وليس تأكيد الإرسال أو الوصول.
          'success': success,
          'opened': success,
          'confirmedSent': false,
          'result': success ? 'composer_opened' : 'open_failed',
          'error': error,
          'createdAt': DateTime.now().toIso8601String()
        }));
    if (current.length > 100) current.removeRange(100, current.length);
    await preferences.setStringList('customer_messaging_log', current);
  }

  static double balanceBefore(AppStore store, String partyId, DateTime date) {
    final cutoff = DateTime(date.year, date.month, date.day);
    final entries = LedgerStore.instance.entriesFor(partyId);
    final ledgerBalance = LedgerStore.instance.balanceBefore(partyId, cutoff);
    if (entries.any((entry) => entry.reference.startsWith('OPENING-'))) {
      return ledgerBalance;
    }

    final party = store.findParty(partyId);
    if (party?.isSeller == true && party?.isCustomer != true) {
      final sold = store.sales
          .where((sale) =>
              sale.sellerId == partyId &&
              !sale.voided &&
              sale.createdAt.isBefore(cutoff))
          .fold<double>(0, (sum, sale) => sum + sale.net);
      final settled = store.sellerSettlements
          .where((settlement) =>
              settlement.sellerId == partyId &&
              settlement.createdAt.isBefore(cutoff))
          .fold<double>(0, (sum, settlement) => sum + settlement.amount);
      return settled - sold;
    }
    if (party?.isCustomer != true) return ledgerBalance;
    final previousSales = store.sales
        .where((sale) =>
            sale.customerId == partyId &&
            !sale.voided &&
            sale.createdAt.isBefore(cutoff))
        .toList();
    final previousSaleIds = previousSales.map((sale) => sale.id).toSet();
    final payments = store.payments
        .where((payment) =>
            previousSaleIds.contains(payment.saleId) &&
            payment.createdAt.isBefore(cutoff))
        .fold<double>(0, (sum, payment) => sum + payment.amount);
    final directReceipts = store.cashMovements
        .where((movement) =>
            movement.partyId == partyId &&
            movement.type == 'قبض' &&
            movement.reference.startsWith('ACCOUNT-') &&
            movement.createdAt.isBefore(cutoff))
        .fold<double>(0, (sum, movement) => sum + movement.amount);
    final sales =
        previousSales.fold<double>(0, (sum, sale) => sum + sale.buyerTotal);
    return sales - payments - directReceipts;
  }

  static CustomerMessageSummary buildSummary({
    required AppStore store,
    required Party party,
    DateTime? from,
    DateTime? to,
    String channel = 'WhatsApp',
    String? templateOverride,
    int? maxLengthOverride,
    bool? includeQuantityOverride,
    bool? includeUnitPriceOverride,
  }) {
    final start =
        from == null ? null : DateTime(from.year, from.month, from.day);
    final end = to == null ? null : DateTime(to.year, to.month, to.day + 1);
    bool included(DateTime date) =>
        (start == null || !date.isBefore(start)) &&
        (end == null || date.isBefore(end));

    final sales = store.sales
        .where((sale) =>
            !sale.voided &&
            included(sale.createdAt) &&
            (party.isSeller
                ? sale.sellerId == party.id
                : sale.customerId == party.id))
        .toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final allPartySaleIds = store.sales
        .where((sale) =>
            !sale.voided &&
            (party.isSeller
                ? sale.sellerId == party.id
                : sale.customerId == party.id))
        .map((sale) => sale.id)
        .toSet();
    final purchases = sales.fold<double>(
        0, (sum, sale) => sum + (party.isSeller ? sale.net : sale.buyerTotal));

    final paymentLines = <String>[];
    double paid = 0;
    if (party.isSeller) {
      final settlementReferences = <String>{};
      for (final settlement in store.sellerSettlements.where(
          (item) => item.sellerId == party.id && included(item.createdAt))) {
        paid += settlement.amount;
        settlementReferences.add(settlement.reference);
        paymentLines.add(
            '${_formatDate(settlement.createdAt)}: مسلمات ${formatWholeDown(settlement.amount)} ${store.currency}');
      }
      for (final movement in store.cashMovements.where((item) =>
          item.partyId == party.id &&
          item.type == 'صرف' &&
          item.reference.startsWith('ACCOUNT-') &&
          included(item.createdAt) &&
          !settlementReferences.contains(item.reference))) {
        paid += movement.amount;
        paymentLines.add(
            '${_formatDate(movement.createdAt)}: مسلمات ${formatWholeDown(movement.amount)} ${store.currency}');
      }
    } else {
      final representedSaleIds = <String>{};
      for (final payment in store.payments.where((item) =>
          allPartySaleIds.contains(item.saleId) && included(item.createdAt))) {
        paid += payment.amount;
        representedSaleIds.add(payment.saleId);
        paymentLines.add(
            '${_formatDate(payment.createdAt)}: دفعة ${formatWholeDown(payment.amount)} ${store.currency}');
      }
      // توافق مع البيانات القديمة التي كانت تحفظ paid داخل البيع فقط.
      for (final sale in sales.where(
          (item) => item.paid > 0 && !representedSaleIds.contains(item.id))) {
        paid += sale.paid;
        paymentLines.add(
            '${_formatDate(sale.createdAt)}: دفعة ${formatWholeDown(sale.paid)} ${store.currency}');
      }
      for (final movement in store.cashMovements.where((item) =>
          item.partyId == party.id &&
          item.type == 'قبض' &&
          item.reference.startsWith('ACCOUNT-') &&
          included(item.createdAt))) {
        paid += movement.amount;
        paymentLines.add(
            '${_formatDate(movement.createdAt)}: قبض مباشر ${formatWholeDown(movement.amount)} ${store.currency}');
      }
    }

    final previous =
        start == null ? 0.0 : balanceBefore(store, party.id, start);
    final balance = start == null && end == null
        ? store.balanceForParty(party.id)
        : party.isSeller
            ? previous - purchases + paid
            : previous + purchases - paid;
    final totalQuantity =
        sales.fold<double>(0, (sum, sale) => sum + sale.quantity);
    final unitPrices =
        sales.map((sale) => formatWholeDown(sale.unitPrice)).toSet();
    final unitPrice = unitPrices.isEmpty
        ? ''
        : unitPrices.length == 1
            ? unitPrices.single
            : 'متعدد';

    final includeQuantity =
        includeQuantityOverride ?? store.messageIncludeQuantity;
    final includeUnitPrice =
        includeUnitPriceOverride ?? store.messageIncludeUnitPrice;
    final itemDetails = (includeQuantity || includeUnitPrice)
        ? sales.map((sale) {
            final parts = <String>[
              '${sale.productType} — ${displayProductSubtype(sale.productSubtype)}'
            ];
            if (includeQuantity) {
              parts.add('العدد: ${formatWholeDown(sale.quantity)}');
            }
            if (includeUnitPrice) {
              parts.add(
                  'السعر: ${formatWholeDown(sale.unitPrice)} ${store.currency}');
            }
            return '• ${parts.join(' — ')}';
          }).join('\n')
        : '';
    final periodLabel = _periodLabel(from, to);
    final template = templateOverride ??
        (channel == 'SMS'
            ? (store.messageSmsTemplate.trim().isEmpty
                ? customerSummarySmsTemplate
                : store.messageSmsTemplate)
            : store.messageTemplate);
    final maxLength = maxLengthOverride ??
        (channel == 'SMS' ? store.messageSmsMaxLength : store.messageMaxLength);
    final message = customerDailySummary(
      customerName: party.name,
      currency: store.currency,
      purchases: purchases,
      paid: paid,
      balance: balance,
      previousBalance: previous,
      date: from ?? to ?? DateTime.now(),
      dateLabel: periodLabel,
      paymentDetails: paymentLines.join('\n'),
      itemDetails: itemDetails,
      template: template,
      totalQuantity: totalQuantity,
      unitPrice: unitPrice,
      maxLength: maxLength,
    );
    return CustomerMessageSummary(
      message: message,
      purchases: purchases,
      paid: paid,
      previousBalance: previous,
      balance: balance,
      totalQuantity: totalQuantity,
      unitPrice: unitPrice,
      periodLabel: periodLabel,
      channel: channel,
    );
  }

  static String _formatDate(DateTime date) =>
      '${date.year}/${date.month.toString().padLeft(2, '0')}/${date.day.toString().padLeft(2, '0')}';

  static String _periodLabel(DateTime? from, DateTime? to) {
    final start = from == null ? null : _formatDate(from);
    final end = to == null ? null : _formatDate(to);
    if (start == null && end == null) return 'كل الفترة';
    if (start == end || end == null) return start!;
    if (start == null) return 'حتى $end';
    return 'من $start إلى $end';
  }
}

class CustomerMessageSummary {
  const CustomerMessageSummary({
    required this.message,
    required this.purchases,
    required this.paid,
    required this.previousBalance,
    required this.balance,
    required this.totalQuantity,
    required this.unitPrice,
    required this.periodLabel,
    required this.channel,
  });

  final String message;
  final double purchases;
  final double paid;
  final double previousBalance;
  final double balance;
  final double totalQuantity;
  final String unitPrice;
  final String periodLabel;
  final String channel;
}

const customerSummaryDefaultTemplate = '''ملخص الحساب
اسم الطرف: {{customerName}}
الفترة: {{dateLabel}}
الرصيد السابق: {{previousBalance}} {{currency}}
إجمالي المبيعات: {{purchases}} {{currency}}
المدفوع: {{paid}} {{currency}}
الرصيد النهائي: {{balance}} {{currency}}
حالة الرصيد: {{status}}
{{itemDetails}}
تفاصيل الدفعات:
{{paymentDetails}}
تم الإرسال من نظام Market Accounting.''';

const customerSummarySmsTemplate =
    'ملخص {{customerName}} - {{dateLabel}}\nالمبيعات: {{purchases}} {{currency}}\nالمدفوع: {{paid}} {{currency}}\nالرصيد: {{balance}} {{currency}}\nالحالة: {{status}}';

String customerDailySummary({
  required String customerName,
  required String currency,
  required double purchases,
  required double paid,
  required double balance,
  required DateTime date,
  String paymentDetails = '',
  String itemDetails = '',
  String template = '',
  double totalQuantity = 0,
  String unitPrice = '',
  int maxLength = 1200,
  double previousBalance = 0,
  String dateLabel = '',
}) {
  final day = dateLabel.trim().isEmpty
      ? '${date.year}/${date.month.toString().padLeft(2, '0')}/${date.day.toString().padLeft(2, '0')}'
      : dateLabel.trim();
  final paymentsSection = paymentDetails.trim().isEmpty
      ? 'لا توجد دفعات مسجلة في الفترة المحددة.'
      : paymentDetails.trim();
  final itemsSection = itemDetails.trim().isEmpty
      ? 'لا توجد تفاصيل منتجات.'
      : 'تفاصيل المنتجات:\n${itemDetails.trim()}';
  final status = balance > 0.005
      ? 'عليه'
      : balance < -0.005
          ? 'له'
          : 'متوازن';
  final normalizedUnitPrice =
      unitPrice.trim().isEmpty ? 'غير محدد' : unitPrice.trim();
  var message = template.trim().isEmpty
      ? customerSummaryDefaultTemplate
      : template.trim();
  // ترحيل القوالب القديمة التي حفظت فاصل السطر كنص حرفي.
  message = message.replaceAll(r'\n', '\n');
  final values = <String, String>{
    // الأسماء البرمجية الرسمية للقالب، وهي أسماء مدخلات هذه الدالة.
    'customerName': customerName,
    'date': day,
    'dateLabel': day,
    'previousBalance': formatWholeDown(previousBalance),
    'purchases': formatWholeDown(purchases),
    'paid': formatWholeDown(paid),
    'balance': formatWholeDown(balance),
    'status': status,
    'balanceStatus': status,
    'totalQuantity': formatWholeDown(totalQuantity),
    'unitPrice': normalizedUnitPrice,
    'currency': currency,
    'itemDetails': itemsSection,
    'paymentDetails': paymentsSection,
    // توافق مع القوالب العربية التي حفظها المستخدمون سابقًا.
    'اسم الطرف': customerName,
    'التاريخ': day,
    'الرصيد السابق': formatWholeDown(previousBalance),
    'إجمالي المبيعات': formatWholeDown(purchases),
    'المدفوع': formatWholeDown(paid),
    'الرصيد': formatWholeDown(balance),
    'حالة الرصيد': status,
    'عدد الحبات': formatWholeDown(totalQuantity),
    'سعر الوحدة': normalizedUnitPrice,
    'العملة': currency,
    'تفاصيل المنتجات': itemsSection,
    'تفاصيل الدفعات': paymentsSection,
  };
  final tokenPattern = RegExp(r'\{\{\s*([^{}]+?)\s*\}\}');
  message = message.replaceAllMapped(tokenPattern, (match) {
    final key = match.group(1)?.trim();
    return key == null ? match.group(0)! : (values[key] ?? match.group(0)!);
  });
  if (maxLength <= 0 || message.length <= maxLength) return message;
  final safeLength = maxLength < 2 ? 2 : maxLength;
  return '${message.substring(0, safeLength - 1).trimRight()}…';
}
