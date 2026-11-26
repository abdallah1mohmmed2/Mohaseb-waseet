import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/widgets.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../advanced/advanced_store.dart';
import '../ledger/ledger_store.dart';
import '../storage/sqlite_preferences.dart';
import '../storage/relational_repository.dart';
import '../storage/sqlite_store.dart';
import '../advanced/advanced_repository.dart';
import '../reports/report_cache.dart';
import '../sync/sync_engine.dart';
import '../sync/sync_hooks.dart';

class Party {
  Party(
      {required this.id,
      required this.name,
      required this.phone,
      required this.address,
      required this.type,
      this.active = true,
      Set<String>? roles,
      this.linkedAccountType = '',
      this.linkedAccountId = ''})
      : roles = roles ?? {type};
  final String id;
  String name;
  String phone;
  String address;
  String type;
  bool active;
  final Set<String> roles;
  String linkedAccountType;
  String linkedAccountId;
  bool get isLinkedAccount =>
      linkedAccountType.isNotEmpty && linkedAccountId.isNotEmpty;
  bool get isCustomer => roles.contains('customer');
  bool get isSeller => roles.contains('seller');
  void addRole(String role) => roles.add(role);
  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'phone': phone,
        'address': address,
        'type': type,
        'roles': roles.toList(),
        'active': active,
        'linkedAccountType': linkedAccountType,
        'linkedAccountId': linkedAccountId
      };
  factory Party.fromJson(Map<String, dynamic> json) => Party(
      id: '${json['id']}',
      name: '${json['name']}',
      phone: '${json['phone']}',
      address: '${json['address']}',
      type: '${json['type']}',
      roles: (json['roles'] as List?)?.map((e) => '$e').toSet(),
      active: json['active'] != false,
      linkedAccountType: '${json['linkedAccountType'] ?? ''}',
      linkedAccountId: '${json['linkedAccountId'] ?? ''}');
}

/// ملخص مبسط للحساب كما يراه المستخدم: ما للطرف، وما عليه، ثم الفرق بينهما.
class PartyAccountSummary {
  const PartyAccountSummary(
      {required this.owedToParty, required this.owedByParty});

  /// إجمالي المبالغ التي للطرف عندنا.
  final double owedToParty;

  /// إجمالي المبالغ التي على الطرف لنا.
  final double owedByParty;

  /// موجب = على الطرف، سالب = للطرف.
  double get netBalance => owedByParty - owedToParty;
}

const saleProductTypes = <String>['روس', 'عوارض', 'شواجب'];
const saleProductSubtypes = <String, List<String>>{
  'روس': ['روس1', 'روس2', 'روس3'],
  'عوارض': ['عوارض1', 'عوارض2', 'عوارض3'],
  'شواجب': ['شواجب1', 'شواجب2', 'شواجب3'],
};

/// يحول القيمة الداخلية للتقسيم إلى اسم عرض عربي دون تغيير قاعدة البيانات.
String displayProductSubtype(String subtype) {
  final normalized = subtype.trim().replaceAll(' ', '');
  final match = RegExp(r'^(?:روس|عوارض|شواجب)([0-9]+)$').firstMatch(normalized);
  if (match == null) return subtype;
  const names = <String>[
    '',
    'النوع الأول',
    'النوع الثاني',
    'النوع الثالث',
    'النوع الرابع',
    'النوع الخامس',
    'النوع السادس',
    'النوع السابع',
    'النوع الثامن',
    'النوع التاسع',
    'النوع العاشر',
  ];
  final index = int.tryParse(match.group(1)!) ?? 0;
  return index > 0 && index < names.length ? names[index] : subtype;
}

class SaleRecord {
  SaleRecord(
      {required this.id,
      required this.sellerId,
      required this.customerId,
      required this.quantity,
      required this.unitPrice,
      required this.gross,
      required this.fees,
      required this.taxes,
      required this.net,
      required this.paid,
      required this.createdAt,
      this.voided = false,
      this.returnedQuantity = 0,
      this.customerFee = 0,
      this.customerTotal = 0,
      this.deliveredToSeller = 0,
      this.productType = 'غير محدد',
      this.productSubtype = 'غير محدد'});
  final String id;
  String sellerId;
  String customerId;
  double quantity;
  double unitPrice;
  double gross;
  double fees;
  double taxes;
  double net;
  double paid;
  final DateTime createdAt;
  bool voided;
  double returnedQuantity;
  double customerFee;
  double customerTotal;
  double deliveredToSeller;
  String productType;
  String productSubtype;
  double get sellableQuantity => quantity - returnedQuantity;
  double get buyerTotal => customerTotal > 0 ? customerTotal : gross;
  double get remaining => (buyerTotal - paid).clamp(0, double.infinity);
  Map<String, dynamic> toJson() => {
        'id': id,
        'sellerId': sellerId,
        'customerId': customerId,
        'quantity': quantity,
        'unitPrice': unitPrice,
        'gross': gross,
        'fees': fees,
        'taxes': taxes,
        'net': net,
        'paid': paid,
        'createdAt': createdAt.toIso8601String(),
        'voided': voided,
        'returnedQuantity': returnedQuantity,
        'customerFee': customerFee,
        'customerTotal': customerTotal,
        'deliveredToSeller': deliveredToSeller,
        'productType': productType,
        'productSubtype': productSubtype
      };
  factory SaleRecord.fromJson(Map<String, dynamic> json) => SaleRecord(
      id: '${json['id']}',
      sellerId: '${json['sellerId']}',
      customerId: '${json['customerId']}',
      quantity: (json['quantity'] as num).toDouble(),
      unitPrice: (json['unitPrice'] as num).toDouble(),
      gross: (json['gross'] as num).toDouble(),
      fees: (json['fees'] as num).toDouble(),
      taxes: (json['taxes'] as num).toDouble(),
      net: (json['net'] as num).toDouble(),
      paid: (json['paid'] as num).toDouble(),
      createdAt: DateTime.parse('${json['createdAt']}'),
      voided: json['voided'] == true,
      returnedQuantity: (json['returnedQuantity'] as num?)?.toDouble() ?? 0,
      customerFee: (json['customerFee'] as num?)?.toDouble() ?? 0,
      customerTotal: (json['customerTotal'] as num?)?.toDouble() ?? 0,
      deliveredToSeller: (json['deliveredToSeller'] as num?)?.toDouble() ?? 0,
      productType: saleProductTypes.contains('${json['productType']}')
          ? '${json['productType']}'
          : 'غير محدد',
      productSubtype: saleProductSubtypes['${json['productType']}']
                  ?.contains('${json['productSubtype']}') ==
              true
          ? '${json['productSubtype']}'
          : 'غير محدد');
}

class InventoryRecord {
  InventoryRecord(
      {required this.id,
      required this.sellerId,
      required this.quantity,
      required this.note,
      required this.createdAt});
  final String id;
  String sellerId;
  final double quantity;
  final String note;
  final DateTime createdAt;
  Map<String, dynamic> toJson() => {
        'id': id,
        'sellerId': sellerId,
        'quantity': quantity,
        'note': note,
        'createdAt': createdAt.toIso8601String()
      };
  factory InventoryRecord.fromJson(Map<String, dynamic> json) =>
      InventoryRecord(
          id: '${json['id']}',
          sellerId: '${json['sellerId']}',
          quantity: (json['quantity'] as num).toDouble(),
          note: '${json['note']}',
          createdAt: DateTime.parse('${json['createdAt']}'));
}

class SellerSettlement {
  SellerSettlement(
      {required this.id,
      required this.sellerId,
      required this.amount,
      required this.cashBoxId,
      required this.reference,
      required this.description,
      required this.createdAt,
      this.kind = 'مسلمات'});
  final String id;
  final String sellerId;
  final double amount;
  final String cashBoxId;
  final String reference;
  final String description;
  final DateTime createdAt;
  final String kind;
  Map<String, dynamic> toJson() => {
        'id': id,
        'sellerId': sellerId,
        'amount': amount,
        'cashBoxId': cashBoxId,
        'reference': reference,
        'description': description,
        'kind': kind,
        'createdAt': createdAt.toIso8601String()
      };
  factory SellerSettlement.fromJson(Map<String, dynamic> json) =>
      SellerSettlement(
          id: '${json['id']}',
          sellerId: '${json['sellerId']}',
          amount: (json['amount'] as num).toDouble(),
          cashBoxId: '${json['cashBoxId']}',
          reference: '${json['reference']}',
          description: '${json['description']}',
          kind: '${json['kind'] ?? 'مسلمات'}',
          createdAt: DateTime.parse('${json['createdAt']}'));
}

class CashBox {
  CashBox(
      {required this.id,
      required this.name,
      this.openingBalance = 0,
      this.active = true});
  final String id;
  String name;
  double openingBalance;
  bool active;
  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'openingBalance': openingBalance,
        'active': active
      };
  factory CashBox.fromJson(Map<String, dynamic> json) => CashBox(
      id: '${json['id']}',
      name: '${json['name']}',
      openingBalance: (json['openingBalance'] as num?)?.toDouble() ?? 0,
      active: json['active'] != false);
}

class CashMovement {
  CashMovement(
      {required this.id,
      required this.cashBoxId,
      required this.type,
      required this.amount,
      required this.partyId,
      required this.reference,
      required this.description,
      required this.createdAt,
      this.kind = 'نقدية'});
  final String id;
  final String cashBoxId;
  final String type;
  final double amount;
  final String partyId;
  final String reference;
  final String description;
  final DateTime createdAt;
  final String kind;
  double get effect => type == 'قبض' ? amount : -amount;
  Map<String, dynamic> toJson() => {
        'id': id,
        'cashBoxId': cashBoxId,
        'type': type,
        'kind': kind,
        'amount': amount,
        'partyId': partyId,
        'reference': reference,
        'description': description,
        'createdAt': createdAt.toIso8601String()
      };
  factory CashMovement.fromJson(Map<String, dynamic> json) {
    final type = '${json['type']}';
    final reference = '${json['reference']}';
    final legacyKind = type == 'صرف' &&
            (reference.startsWith('ACCOUNT-') || reference.startsWith('SET-'))
        ? 'مسلمات'
        : (type == 'قبض' ? 'قبض' : 'صرف');
    return CashMovement(
        id: '${json['id']}',
        cashBoxId: '${json['cashBoxId']}',
        type: type,
        kind: '${json['kind'] ?? legacyKind}',
        amount: (json['amount'] as num).toDouble(),
        partyId: '${json['partyId']}',
        reference: reference,
        description: '${json['description']}',
        createdAt: DateTime.parse('${json['createdAt']}'));
  }
}

class AccountMovement {
  AccountMovement(
      {required this.id,
      required this.fromPartyId,
      required this.toPartyId,
      required this.amount,
      required this.kind,
      required this.description,
      required this.createdAt});
  final String id;
  final String fromPartyId;
  final String toPartyId;
  final double amount;
  final String kind;
  final String description;
  final DateTime createdAt;
  Map<String, dynamic> toJson() => {
        'id': id,
        'fromPartyId': fromPartyId,
        'toPartyId': toPartyId,
        'amount': amount,
        'kind': kind,
        'description': description,
        'createdAt': createdAt.toIso8601String()
      };
  factory AccountMovement.fromJson(Map<String, dynamic> json) =>
      AccountMovement(
          id: '${json['id']}',
          fromPartyId: '${json['fromPartyId']}',
          toPartyId: '${json['toPartyId']}',
          amount: (json['amount'] as num).toDouble(),
          kind: '${json['kind']}',
          description: '${json['description']}',
          createdAt: DateTime.parse('${json['createdAt']}'));
}

class DailyTaxRecord {
  DailyTaxRecord(
      {required this.id,
      required this.amount,
      required this.description,
      required this.createdAt,
      this.cashBoxId = '',
      this.purchaseOffset = 0,
      this.paidAmount = 0});
  final String id;
  final double amount;
  final String description;
  final DateTime createdAt;
  final String cashBoxId;
  final double purchaseOffset;
  final double paidAmount;
  Map<String, dynamic> toJson() => {
        'id': id,
        'amount': amount,
        'description': description,
        'createdAt': createdAt.toIso8601String(),
        'cashBoxId': cashBoxId,
        'purchaseOffset': purchaseOffset,
        'paidAmount': paidAmount
      };
  factory DailyTaxRecord.fromJson(Map<String, dynamic> json) => DailyTaxRecord(
      id: '${json['id']}',
      amount: (json['amount'] as num).toDouble(),
      description: '${json['description']}',
      createdAt: DateTime.parse('${json['createdAt']}'),
      cashBoxId: '${json['cashBoxId'] ?? ''}',
      purchaseOffset: (json['purchaseOffset'] as num?)?.toDouble() ?? 0,
      paidAmount: (json['paidAmount'] as num?)?.toDouble() ?? 0);
}

class PaymentRecord {
  PaymentRecord(
      {required this.id,
      required this.saleId,
      required this.amount,
      required this.method,
      required this.createdAt});
  final String id;
  final String saleId;
  final double amount;
  final String method;
  final DateTime createdAt;
  Map<String, dynamic> toJson() => {
        'id': id,
        'saleId': saleId,
        'amount': amount,
        'method': method,
        'createdAt': createdAt.toIso8601String()
      };
  factory PaymentRecord.fromJson(Map<String, dynamic> json) => PaymentRecord(
      id: '${json['id']}',
      saleId: '${json['saleId']}',
      amount: (json['amount'] as num).toDouble(),
      method: '${json['method']}',
      createdAt: DateTime.parse('${json['createdAt']}'));
}

class AppStore extends ChangeNotifier {
  AppStore._();
  static final AppStore instance = AppStore._();

  /// نسخة مستقلة لعامل التقارير؛ لا ترتبط بقاعدة البيانات أو حالة الواجهة.
  static AppStore detachedForReport() => AppStore._();

  final List<Party> parties = [];
  final List<Party> customers = [];
  final List<Party> sellers = [];
  bool migratedParties = false;
  final List<SaleRecord> sales = [];
  final List<InventoryRecord> inventory = [];
  final List<PaymentRecord> payments = [];
  final List<DailyTaxRecord> dailyTaxes = [];
  final List<AccountMovement> movements = [];
  final List<CashBox> cashBoxes = [];
  final List<CashMovement> cashMovements = [];
  final List<SellerSettlement> sellerSettlements = [];
  final List<Map<String, String>> _pendingSyncDeletes = [];
  double feeRate = 10;
  double customerFeeRate = 3;
  double taxRate = 0;
  String currency = 'ر.س';
  // تتحكم هذه الإعدادات في عرض حقول التصنيف داخل نموذج البيع الجديد.
  bool showSaleProductType = true;
  bool showSaleProductSubtype = true;
  bool messageIncludeQuantity = false;
  bool messageIncludeUnitPrice = false;
  int messageMaxLength = 1200;
  String messageTemplate = '';
  int messageSmsMaxLength = 300;
  String messageSmsTemplate = '';
  String themePreset = 'future';
  int accentColorValue = 0xFF5B5FEF;
  String pdfTemplate = 'aurora';
  bool showReportReferences = false;
  String companyName = 'Market Accounting';
  String companySubtitle = '';
  String companyPhone = '';
  String companyAddress = '';
  String companyEmail = '';
  String companyTaxNumber = '';
  String companyLogoBase64 = '';
  final Map<String, String> terms = {
    'seller': 'الرعوي',
    'sellerPlural': 'الرعويين',
    'customer': 'العميل',
    'customerPlural': 'العملاء',
    'sale': 'بيع',
    'salePlural': 'المبيعات',
    'delivery': 'مسلمات',
    'deliveryPlural': 'المسلمات',
    'receipt': 'قبض',
    'receiptPlural': 'الدفعات',
    'expense': 'مصروف',
    'expensePlural': 'المصروفات',
    'cashBox': 'صندوق',
    'cashBoxPlural': 'الصناديق',
  };
  bool loaded = false;
  String term(String key) => terms[key] ?? key;

  /// يترجم النصوص الظاهرة للمستخدم التي تحتوي على المصطلحات الافتراضية.
  /// يستخدم أيضًا داخل التقارير وملفات PDF حتى لا يبقى اسم قديم بعد تغييره من الإعدادات.
  String localizeTerms(String text) {
    var value = text;
    final replacements = <String, String>{
      'الرعويين': term('sellerPlural'),
      'الرعوي': term('seller'),
      'العملاء': term('customerPlural'),
      'العميل': term('customer'),
      'المبيعات': term('salePlural'),
      'بيع': term('sale'),
      'المسلمات': term('deliveryPlural'),
      'مسلمات': term('delivery'),
      'الدفعات': term('receiptPlural'),
      'قبض': term('receipt'),
      'المصروفات': term('expensePlural'),
      'مصروف': term('expense'),
      'الصناديق': term('cashBoxPlural'),
      'صندوق': term('cashBox'),
    };
    for (final entry in replacements.entries) {
      value = value.replaceAll(entry.key, entry.value);
    }
    return value;
  }

  Future<void> load() async {
    if (loaded) return;
    parties.clear();
    customers.clear();
    sellers.clear();
    sales.clear();
    inventory.clear();
    payments.clear();
    dailyTaxes.clear();
    movements.clear();
    cashBoxes.clear();
    cashMovements.clear();
    sellerSettlements.clear();
    _pendingSyncDeletes.clear();
    messageTemplate = '';
    migratedParties = false;
    final prefs = await SqlitePreferences.instance.load();
    await LedgerStore.instance.load();
    final relational = RelationalRepository(SqliteStore.instance);
    final relationalParties =
        prefs.isTestMode ? <Party>[] : await relational.loadParties();
    final storedParties = <Party>[];
    _readList(prefs.getString('parties'), storedParties, Party.fromJson);
    parties.addAll(relationalParties);
    final partyIds = parties.map((item) => item.id).toSet();
    parties.addAll(storedParties.where((item) => partyIds.add(item.id)));
    await _readListInBackground(
        prefs.getString('customers'), 'customers', customers, Party.fromJson);
    await _readListInBackground(
        prefs.getString('sellers'), 'sellers', sellers, Party.fromJson);
    final relationalSales =
        prefs.isTestMode ? <SaleRecord>[] : await relational.loadSales();
    final storedSales = <SaleRecord>[];
    await _readListInBackground(
        prefs.getString('sales'), 'sales', storedSales, SaleRecord.fromJson);
    sales.addAll(relationalSales);
    final saleIds = sales.map((item) => item.id).toSet();
    sales.addAll(storedSales.where((item) => saleIds.add(item.id)));
    await _readListInBackground(prefs.getString('inventory'), 'inventory',
        inventory, InventoryRecord.fromJson);
    final relationalTaxes = prefs.isTestMode
        ? <DailyTaxRecord>[]
        : await AdvancedRepository(SqliteStore.instance).loadTaxes();
    if (relationalTaxes.isNotEmpty) {
      dailyTaxes.addAll(relationalTaxes);
    } else {
      await _readListInBackground(prefs.getString('daily_taxes'), 'daily_taxes',
          dailyTaxes, DailyTaxRecord.fromJson);
    }
    final relationalPayments =
        prefs.isTestMode ? <PaymentRecord>[] : await relational.loadPayments();
    final storedPayments = <PaymentRecord>[];
    await _readListInBackground(prefs.getString('payments'), 'payments',
        storedPayments, PaymentRecord.fromJson);
    payments.addAll(relationalPayments);
    final paymentIds = payments.map((item) => item.id).toSet();
    payments.addAll(storedPayments.where((item) => paymentIds.add(item.id)));
    await _readListInBackground(prefs.getString('movements'), 'movements',
        movements, AccountMovement.fromJson);
    final relationalCashBoxes =
        prefs.isTestMode ? <CashBox>[] : await relational.loadCashBoxes();
    final storedCashBoxes = <CashBox>[];
    _readList(prefs.getString('cash_boxes'), storedCashBoxes, CashBox.fromJson);
    cashBoxes.addAll(relationalCashBoxes);
    final cashBoxIds = cashBoxes.map((item) => item.id).toSet();
    cashBoxes.addAll(storedCashBoxes.where((item) => cashBoxIds.add(item.id)));
    await _readListInBackground(prefs.getString('cash_movements'),
        'cash_movements', cashMovements, CashMovement.fromJson);
    await _readListInBackground(prefs.getString('seller_settlements'),
        'seller_settlements', sellerSettlements, SellerSettlement.fromJson);
    await _migrateDeliveryLabels(prefs);
    if (cashBoxes.isEmpty)
      cashBoxes.add(CashBox(id: 'BOX-MAIN', name: 'الصندوق الرئيسي'));
    final partyAliases = await _migrateParties();
    if (partyAliases.isNotEmpty) {
      // حفظ إعادة الربط مرة واحدة حتى لا تعود القيود إلى المعرّف القديم بعد إعادة التشغيل.
      await _save();
      await LedgerStore.instance.persist();
    }
    _ensureSystemAccounts();
    _syncPartyAliases();
    feeRate = prefs.getDouble('feeRate') ?? 10;
    customerFeeRate = prefs.getDouble('customerFeeRate') ?? 3;
    taxRate = prefs.getDouble('taxRate') ?? 0;
    currency = prefs.getString('currency') ?? 'ر.س';
    showSaleProductType = prefs.getBool('show_sale_product_type') ?? true;
    showSaleProductSubtype = prefs.getBool('show_sale_product_subtype') ?? true;
    messageIncludeQuantity = prefs.getBool('message_include_quantity') ?? false;
    messageIncludeUnitPrice =
        prefs.getBool('message_include_unit_price') ?? false;
    messageMaxLength = prefs.getInt('message_max_length') ?? 1200;
    messageTemplate = prefs.getString('message_template') ?? messageTemplate;
    messageSmsMaxLength = prefs.getInt('message_sms_max_length') ?? 300;
    messageSmsTemplate = prefs.getString('message_sms_template') ?? '';
    themePreset = prefs.getString('theme_preset') ?? 'future';
    accentColorValue = prefs.getInt('accent_color') ?? 0xFF5B5FEF;
    pdfTemplate = prefs.getString('pdf_template') ?? 'aurora';
    showReportReferences = prefs.getBool('show_report_references') ?? false;
    companyName = prefs.getString('company_name') ?? 'Market Accounting';
    companySubtitle = prefs.getString('company_subtitle') ?? '';
    companyPhone = prefs.getString('company_phone') ?? '';
    companyAddress = prefs.getString('company_address') ?? '';
    companyEmail = prefs.getString('company_email') ?? '';
    companyTaxNumber = prefs.getString('company_tax_number') ?? '';
    companyLogoBase64 = prefs.getString('company_logo_base64') ?? '';
    // Reset per-tenant labels before applying optional tenant overrides.
    terms
      ..clear()
      ..addAll({
        'seller': 'الرعوي',
        'sellerPlural': 'الرعويين',
        'customer': 'العميل',
        'customerPlural': 'العملاء',
        'sale': 'بيع',
        'salePlural': 'المبيعات',
        'delivery': 'مسلمات',
        'deliveryPlural': 'المسلمات',
        'receipt': 'قبض',
        'receiptPlural': 'الدفعات',
        'expense': 'مصروف',
        'expensePlural': 'المصروفات',
        'cashBox': 'صندوق',
        'cashBoxPlural': 'الصناديق',
      });
    final savedTerms = prefs.getString('terms');
    if (savedTerms != null) {
      try {
        final decoded = jsonDecode(savedTerms);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            terms['${entry.key}'] = '${entry.value}';
          }
        }
      } catch (_) {}
    }
    loaded = true;
    notifyListeners();
  }

  Future<void> reloadFromStorage() async {
    loaded = false;
    await load();
  }

  Future<void> _migrateDeliveryLabels(SqlitePreferences prefs) async {
    const version = 1;
    if ((prefs.getInt('delivery_label_version') ?? 0) >= version) return;
    await prefs.setString('cash_movements',
        jsonEncode(cashMovements.map((item) => item.toJson()).toList()));
    await prefs.setString('seller_settlements',
        jsonEncode(sellerSettlements.map((item) => item.toJson()).toList()));
    await prefs.setInt('delivery_label_version', version);
  }

  void _syncPartyAliases() {
    for (final party in parties) {
      LedgerStore.instance.setAccountAlias(
          party.id, party.isLinkedAccount ? party.linkedAccountId : '');
    }
  }

  void _ensureSystemAccounts() {
    if (parties.any((party) => party.id == 'SYS-TAX')) return;
    parties.add(Party(
        id: 'SYS-TAX',
        name: 'الضرائب',
        phone: '',
        address: 'حساب عام للضرائب',
        type: 'account',
        roles: <String>{}));
  }

  Future<Map<String, String>> _migrateParties() async {
    if (migratedParties) return const <String, String>{};
    final byIdentity = <String, Party>{};
    final aliases = <String, String>{};

    void mergeParty(Party source, Party target) {
      target.roles.addAll(source.roles);
      if (target.phone.isEmpty) target.phone = source.phone;
      if (target.address.isEmpty) target.address = source.address;
      if (target.linkedAccountType.isEmpty) {
        target.linkedAccountType = source.linkedAccountType;
      }
      if (target.linkedAccountId.isEmpty) {
        target.linkedAccountId = source.linkedAccountId;
      }
    }

    void absorb(Party source, String role) {
      final key = '${source.name.trim().toLowerCase()}|${source.phone.trim()}';
      final existing = byIdentity[key];
      if (existing == null) {
        source.addRole(role);
        byIdentity[key] = source;
        parties.add(source);
      } else {
        existing.addRole(role);
        if (source.id != existing.id) aliases[source.id] = existing.id;
        mergeParty(source, existing);
      }
    }

    // قد تحتوي النسخ القديمة على الطرف نفسه داخل parties وداخل customers/sellers
    // أو حتى على نسختين متطابقتين داخل parties. نُبقي أول معرّف ونربط البقية به.
    final oldParties = List<Party>.from(parties);
    parties.clear();
    for (final party in oldParties) {
      final key = '${party.name.trim().toLowerCase()}|${party.phone.trim()}';
      final existing = byIdentity[key];
      if (existing == null) {
        byIdentity[key] = party;
        parties.add(party);
      } else if (party.id != existing.id) {
        aliases[party.id] = existing.id;
        mergeParty(party, existing);
      }
    }
    for (final customer in List<Party>.from(customers)) {
      absorb(customer, 'customer');
    }
    for (final seller in List<Party>.from(sellers)) {
      absorb(seller, 'seller');
    }

    String resolve(String id) {
      var current = id;
      final visited = <String>{};
      while (aliases[current] != null && visited.add(current)) {
        current = aliases[current]!;
      }
      return current;
    }

    final resolvedAliases = <String, String>{};
    for (final entry in aliases.entries) {
      final target = resolve(entry.value);
      if (entry.key != target) resolvedAliases[entry.key] = target;
    }
    for (final sale in sales) {
      sale.customerId = resolve(sale.customerId);
      sale.sellerId = resolve(sale.sellerId);
    }
    for (final item in inventory) {
      item.sellerId = resolve(item.sellerId);
    }
    for (var index = 0; index < sellerSettlements.length; index++) {
      final settlement = sellerSettlements[index];
      final sellerId = resolve(settlement.sellerId);
      if (sellerId != settlement.sellerId) {
        sellerSettlements[index] = SellerSettlement(
          id: settlement.id,
          sellerId: sellerId,
          amount: settlement.amount,
          cashBoxId: settlement.cashBoxId,
          reference: settlement.reference,
          description: settlement.description,
          createdAt: settlement.createdAt,
          kind: settlement.kind,
        );
      }
    }
    for (var index = 0; index < movements.length; index++) {
      final movement = movements[index];
      final fromPartyId = resolve(movement.fromPartyId);
      final toPartyId = resolve(movement.toPartyId);
      if (fromPartyId != movement.fromPartyId ||
          toPartyId != movement.toPartyId) {
        movements[index] = AccountMovement(
          id: movement.id,
          fromPartyId: fromPartyId,
          toPartyId: toPartyId,
          amount: movement.amount,
          kind: movement.kind,
          description: movement.description,
          createdAt: movement.createdAt,
        );
      }
    }
    for (var index = 0; index < cashMovements.length; index++) {
      final movement = cashMovements[index];
      final partyId = resolve(movement.partyId);
      if (partyId != movement.partyId) {
        cashMovements[index] = CashMovement(
          id: movement.id,
          cashBoxId: movement.cashBoxId,
          type: movement.type,
          amount: movement.amount,
          partyId: partyId,
          reference: movement.reference,
          description: movement.description,
          createdAt: movement.createdAt,
          kind: movement.kind,
        );
      }
    }
    if (resolvedAliases.isNotEmpty) {
      await LedgerStore.instance.remapAccountIds(resolvedAliases);
    }

    for (final party in parties) {
      if (party.roles.length > 1) {
        final selectedRole =
            party.roles.contains(party.type) ? party.type : party.roles.first;
        party.roles
          ..clear()
          ..add(selectedRole);
      }
    }
    customers
      ..clear()
      ..addAll(parties.where((p) => p.isCustomer));
    sellers
      ..clear()
      ..addAll(parties.where((p) => p.isSeller));
    _syncPartyAliases();
    migratedParties = true;
    return resolvedAliases;
  }

  Party? findParty(String id) =>
      parties.cast<Party?>().firstWhere((p) => p?.id == id, orElse: () => null);
  List<Party> get customerParties =>
      parties.where((p) => p.isCustomer).toList();
  List<Party> get sellerParties => parties.where((p) => p.isSeller).toList();

  Future<void> _readListInBackground<T>(String? raw, String key, List<T> target,
      T Function(Map<String, dynamic>) parser) async {
    if (raw == null || raw.trim().isEmpty) return;
    final rows = await Isolate.run(() => _decodeJsonList(raw, key));
    target.addAll(rows.map(parser));
  }

  void _readList<T>(
      String? raw, List<T> target, T Function(Map<String, dynamic>) parser) {
    if (raw == null) return;
    final decoded = jsonDecode(raw);
    if (decoded is List)
      target.addAll(decoded
          .whereType<Map>()
          .map((item) => parser(Map<String, dynamic>.from(item))));
  }

  Future<void> _save() async {
    final prefs = await SqlitePreferences.instance.load();
    await prefs.setString(
        'parties', jsonEncode(parties.map((e) => e.toJson()).toList()));
    await prefs.setString(
        'customers', jsonEncode(customers.map((e) => e.toJson()).toList()));
    await prefs.setString(
        'sellers', jsonEncode(sellers.map((e) => e.toJson()).toList()));
    await prefs.setString(
        'sales', jsonEncode(sales.map((e) => e.toJson()).toList()));
    await prefs.setString(
        'inventory', jsonEncode(inventory.map((e) => e.toJson()).toList()));
    await prefs.setString(
        'payments', jsonEncode(payments.map((e) => e.toJson()).toList()));
    await prefs.setString(
        'daily_taxes', jsonEncode(dailyTaxes.map((e) => e.toJson()).toList()));
    await prefs.setString(
        'movements', jsonEncode(movements.map((e) => e.toJson()).toList()));
    await prefs.setString(
        'cash_boxes', jsonEncode(cashBoxes.map((e) => e.toJson()).toList()));
    await prefs.setString('cash_movements',
        jsonEncode(cashMovements.map((e) => e.toJson()).toList()));
    await prefs.setString('seller_settlements',
        jsonEncode(sellerSettlements.map((e) => e.toJson()).toList()));
    if (!prefs.isTestMode) {
      final relational = RelationalRepository(SqliteStore.instance);
      await relational.replaceDirectory(parties, cashBoxes);
      await relational.replaceSalesAndPayments(sales, payments);
      await AdvancedRepository(SqliteStore.instance).replaceTaxes(dailyTaxes);
    }
    await prefs.setDouble('feeRate', feeRate);
    await prefs.setDouble('customerFeeRate', customerFeeRate);
    await prefs.setDouble('taxRate', taxRate);
    await prefs.setString('currency', currency);
    await prefs.setBool('show_sale_product_type', showSaleProductType);
    await prefs.setBool('show_sale_product_subtype', showSaleProductSubtype);
    await prefs.setBool('message_include_quantity', messageIncludeQuantity);
    await prefs.setBool('message_include_unit_price', messageIncludeUnitPrice);
    await prefs.setInt('message_max_length', messageMaxLength);
    await prefs.setString('message_template', messageTemplate);
    await prefs.setInt('message_sms_max_length', messageSmsMaxLength);
    await prefs.setString('message_sms_template', messageSmsTemplate);
    await prefs.setString('theme_preset', themePreset);
    await prefs.setInt('accent_color', accentColorValue);
    await prefs.setString('pdf_template', pdfTemplate);
    await prefs.setBool('show_report_references', showReportReferences);
    await prefs.setString('company_name', companyName);
    await prefs.setString('company_subtitle', companySubtitle);
    await prefs.setString('company_phone', companyPhone);
    await prefs.setString('company_address', companyAddress);
    await prefs.setString('company_email', companyEmail);
    await prefs.setString('company_tax_number', companyTaxNumber);
    await prefs.setString('company_logo_base64', companyLogoBase64);
    await prefs.setString('terms', jsonEncode(terms));
  }

  Future<void> addParty(
      {required String name,
      required String phone,
      required String address,
      required Set<String> roles,
      String linkedAccountType = '',
      String linkedAccountId = ''}) async {
    if (roles.length > 1)
      throw const FormatException(
          'يمكن للحساب العام أن يكون بلا دور ثابت أو بدور واحد فقط');
    final identity = '${name.trim().toLowerCase()}|${phone.trim()}';
    Party? existing;
    for (final candidate in parties) {
      if ('${candidate.name.trim().toLowerCase()}|${candidate.phone.trim()}' ==
          identity) {
        existing = candidate;
        break;
      }
    }
    final party = existing ??
        Party(
            id: _id('PTY'),
            name: name,
            phone: phone,
            address: address,
            type: roles.isEmpty ? 'account' : roles.first,
            roles: roles,
            linkedAccountType: linkedAccountType,
            linkedAccountId: linkedAccountId);
    if (existing != null) {
      party.roles.clear();
      party.roles.addAll(roles);
      party.address = address.isEmpty ? party.address : address;
      party.linkedAccountType = linkedAccountType;
      party.linkedAccountId = linkedAccountId;
    }
    if (existing == null) parties.add(party);
    customers
      ..clear()
      ..addAll(parties.where((p) => p.isCustomer));
    sellers
      ..clear()
      ..addAll(parties.where((p) => p.isSeller));
    _syncPartyAliases();
    await _commit();
    PartyUpdateHub.instance.emit();
  }

  Future<void> addCustomer(
          {required String name,
          required String phone,
          required String address}) =>
      addParty(name: name, phone: phone, address: address, roles: {'customer'});
  Future<void> addSeller(
          {required String name,
          required String phone,
          required String address}) =>
      addParty(name: name, phone: phone, address: address, roles: {'seller'});

  Future<void> updateParty(
      {required String id,
      required String name,
      required String phone,
      required String address,
      required Set<String> roles,
      String? linkedAccountType,
      String? linkedAccountId}) async {
    if (roles.length > 1)
      throw const FormatException(
          'يمكن للحساب العام أن يكون بلا دور ثابت أو بدور واحد فقط');
    final party = findParty(id);
    if (party == null) throw const FormatException('الطرف غير موجود');
    party.name = name.trim();
    party.phone = phone.trim();
    party.address = address.trim();
    party.roles.clear();
    party.roles.addAll(roles);
    party.type = roles.isEmpty ? 'account' : roles.first;
    if (linkedAccountType != null) party.linkedAccountType = linkedAccountType;
    if (linkedAccountId != null) party.linkedAccountId = linkedAccountId;
    customers
      ..clear()
      ..addAll(parties.where((p) => p.isCustomer));
    sellers
      ..clear()
      ..addAll(parties.where((p) => p.isSeller));
    _syncPartyAliases();
    await _commit();
    PartyUpdateHub.instance.emit();
  }

  Future<void> deactivateParty(String id) async {
    final party = findParty(id);
    if (party == null) throw const FormatException('الطرف غير موجود');
    party.active = false;
    await _commit();
    PartyUpdateHub.instance.emit();
  }

  bool accountExists({required String type, required String id}) {
    if (type == 'cash')
      return cashBoxes.any((box) => box.id == id && box.active);
    if (parties.any((party) => party.id == id && party.active)) return true;
    if ({
      'taxes',
      'expenses',
      'broker_income',
      'customer_fees',
      'seller_fees',
      'settlements'
    }.contains(id)) return true;
    if (id.startsWith('expense:'))
      return AdvancedStore.instance.expenseAccounts
          .any((account) => account.id == id && account.active);
    return false;
  }

  Future<void> deleteMovement(String id) async {
    final movement = movements.firstWhere((item) => item.id == id);
    final linkedLedgerIds = LedgerStore.instance.entries
        .where((entry) => entry.reference == movement.id)
        .map((entry) => entry.id)
        .toList(growable: false);
    movements.remove(movement);
    LedgerStore.instance.entries
        .removeWhere((entry) => entry.reference == movement.id);
    _pendingSyncDeletes.addAll([
      {'collection': 'account_movements', 'id': movement.id},
      ...linkedLedgerIds
          .map((id) => {'collection': 'ledger_entries', 'id': id}),
    ]);
    await _commit();
  }

  Future<void> addMovement(
      {required String fromPartyId,
      required String toPartyId,
      required double amount,
      required String kind,
      String description = ''}) async {
    if (amount <= 0)
      throw const FormatException('المبلغ يجب أن يكون أكبر من صفر');
    if (fromPartyId == toPartyId)
      throw const FormatException('يجب اختيار حسابين مختلفين');
    if (!accountExists(type: 'account', id: fromPartyId) ||
        !accountExists(type: 'account', id: toPartyId))
      throw const FormatException(
          'الحساب المصدر أو الوجهة غير موجود أو غير نشط');
    final movementBefore = movements.length;
    final ledgerBefore = LedgerStore.instance.entries.length;
    movements.add(AccountMovement(
        id: _id('MOV'),
        fromPartyId: fromPartyId,
        toPartyId: toPartyId,
        amount: amount,
        kind: kind,
        description: description,
        createdAt: DateTime.now()));
    await LedgerStore.instance.recordJournal(
        persist: false,
        notify: false,
        reference: movements.last.id,
        lines: [
          LedgerLine(
              accountId: fromPartyId,
              accountType: 'party',
              description: 'من $fromPartyId إلى $toPartyId',
              credit: amount),
          LedgerLine(
              accountId: toPartyId,
              accountType: 'party',
              description: 'استلام من $fromPartyId',
              debit: amount)
        ]);
    await _commitIncremental(
      newMovements: movements.skip(movementBefore),
      newLedgerEntries: LedgerStore.instance.entries.skip(ledgerBefore),
      notifyPayments: true,
    );
  }

  Future<void> addPaymentTransfer(
      {required String sourceId,
      required String sourceType,
      required String destinationId,
      required String destinationType,
      required double amount,
      String description = '',
      String kind = 'دفع'}) async {
    if (amount <= 0)
      throw const FormatException('المبلغ يجب أن يكون أكبر من صفر');
    if (sourceId == destinationId && sourceType == destinationType)
      throw const FormatException('يجب اختيار مصدر ووجهة مختلفين');
    if (!accountExists(type: sourceType, id: sourceId) ||
        !accountExists(type: destinationType, id: destinationId))
      throw const FormatException('مصدر أو وجهة الحركة غير موجود أو غير نشط');
    final ref = _id('PAYMENT');
    final movementBefore = movements.length;
    final cashMovementsBefore = cashMovements.length;
    final ledgerBefore = LedgerStore.instance.entries.length;
    final sourceLedgerId = sourceType == 'cash' ? 'cash:$sourceId' : sourceId;
    final destinationLedgerId =
        destinationType == 'cash' ? 'cash:$destinationId' : destinationId;
    if (sourceType == 'cash')
      await _cash(
          cashBoxId: sourceId,
          type: 'صرف',
          amount: amount,
          partyId: destinationId,
          reference: ref,
          description: description.isEmpty ? 'دفع إلى الوجهة' : description,
          kind: 'دفع',
          allowNegative: true);
    if (destinationType == 'cash')
      await _cash(
          cashBoxId: destinationId,
          type: 'قبض',
          amount: amount,
          partyId: sourceId,
          reference: ref,
          description: description.isEmpty ? 'قبض من المصدر' : description,
          kind: 'قبض');
    movements.add(AccountMovement(
        id: ref,
        fromPartyId: sourceId,
        toPartyId: destinationId,
        amount: amount,
        kind: kind,
        description: description.isEmpty ? 'حركة $kind' : description,
        createdAt: DateTime.now()));
    await LedgerStore.instance
        .recordJournal(persist: false, notify: false, reference: ref, lines: [
      LedgerLine(
          accountId: sourceLedgerId,
          accountType: sourceType,
          description: description.isEmpty ? 'من المصدر' : description,
          credit: amount),
      LedgerLine(
          accountId: destinationLedgerId,
          accountType: destinationType,
          description: description.isEmpty ? 'إلى الوجهة' : description,
          debit: amount)
    ]);
    await _commitIncremental(
      newMovements: movements.skip(movementBefore),
      newCashMovements: cashMovements.skip(cashMovementsBefore),
      newLedgerEntries: LedgerStore.instance.entries.skip(ledgerBefore),
      notifyPayments: true,
    );
  }

  Future<void> addCashBox(
      {required String name, double openingBalance = 0}) async {
    if (name.trim().isEmpty) throw const FormatException('اسم الصندوق مطلوب');
    cashBoxes.add(CashBox(
        id: _id('BOX'), name: name.trim(), openingBalance: openingBalance));
    await _commit();
  }

  Future<void> updateCashBox(
      {required String id,
      required String name,
      required double openingBalance}) async {
    final box = cashBoxes.firstWhere((item) => item.id == id);
    if (name.trim().isEmpty) throw const FormatException('اسم الصندوق مطلوب');
    box.name = name.trim();
    box.openingBalance = openingBalance;
    await _commit();
  }

  Future<void> deactivateCashBox(String id) async {
    final box = cashBoxes.firstWhere((item) => item.id == id);
    box.active = false;
    await _commit();
  }

  Future<void> deleteCashMovement(String id) async {
    final movement = cashMovements.firstWhere((item) => item.id == id);
    if (sales.any((sale) =>
            sale.id == movement.reference ||
            (movement.partyId == sale.customerId &&
                movement.description.contains(sale.id))) ||
        dailyTaxes.any((tax) => tax.id == movement.reference) ||
        AdvancedStore.instance.expenses
            .any((expense) => expense.id == movement.reference)) {
      throw const FormatException(
          'لا يمكن حذف حركة مرتبطة ببيع أو ضريبة أو مصروف من شاشة الصندوق؛ استخدم شاشة العملية الأصلية');
    }
    final linkedLedgerIds = LedgerStore.instance.entries
        .where((entry) => entry.reference == movement.reference)
        .map((entry) => entry.id)
        .toList(growable: false);
    cashMovements.remove(movement);
    sellerSettlements
        .removeWhere((item) => item.reference == movement.reference);
    LedgerStore.instance.entries
        .removeWhere((entry) => entry.reference == movement.reference);
    _pendingSyncDeletes.addAll([
      {'collection': 'cash_movements', 'id': movement.id},
      ...linkedLedgerIds
          .map((entryId) => {'collection': 'ledger_entries', 'id': entryId}),
    ]);
    await _commit();
  }

  Future<void> deleteSellerSettlement(String id) async {
    final settlement = sellerSettlements.firstWhere((item) => item.id == id);
    if (sales.any((sale) => sale.id == settlement.reference) ||
        dailyTaxes.any((tax) => tax.id == settlement.reference)) {
      throw const FormatException(
          'لا يمكن حذف مسلمة مرتبطة ببيع أو ضريبة من هذه الشاشة؛ استخدم العملية الأصلية');
    }
    final linkedCashIds = cashMovements
        .where((item) => item.reference == settlement.reference)
        .map((item) => item.id)
        .toList(growable: false);
    final linkedLedgerIds = LedgerStore.instance.entries
        .where((entry) => entry.reference == settlement.reference)
        .map((entry) => entry.id)
        .toList(growable: false);
    sellerSettlements.remove(settlement);
    cashMovements.removeWhere((item) => item.reference == settlement.reference);
    LedgerStore.instance.entries
        .removeWhere((entry) => entry.reference == settlement.reference);
    _pendingSyncDeletes.addAll([
      {'collection': 'seller_settlements', 'id': settlement.id},
      ...linkedCashIds.map(
          (movementId) => {'collection': 'cash_movements', 'id': movementId}),
      ...linkedLedgerIds
          .map((entryId) => {'collection': 'ledger_entries', 'id': entryId}),
    ]);
    await _commit();
  }

  double cashBalance(String boxId) =>
      cashBoxes.firstWhere((box) => box.id == boxId).openingBalance +
      cashMovements
          .where((m) => m.cashBoxId == boxId)
          .fold(0.0, (sum, movement) => sum + movement.effect);
  void addExpenseCashMovement(
      {required String cashBoxId,
      required String expenseId,
      required double amount,
      required String description}) {
    if (cashBoxId.trim().isEmpty || amount <= 0)
      throw const FormatException('بيانات حركة صرف المصروف غير صالحة');
    cashMovements.add(CashMovement(
        id: _id('CASH'),
        cashBoxId: cashBoxId,
        type: 'صرف',
        amount: amount,
        partyId: 'expense:$expenseId',
        reference: expenseId,
        description: description,
        kind: 'مصروف',
        createdAt: DateTime.now()));
  }

  Future<void> persistDataOnly() async {
    await _save();
    await LedgerStore.instance.persist();
  }

  Future<void> _cash(
      {required String cashBoxId,
      required String type,
      required double amount,
      required String partyId,
      required String reference,
      String description = '',
      String kind = 'نقدية',
      DateTime? createdAt,
      bool allowNegative = true}) async {
    if (amount <= 0)
      throw const FormatException('المبلغ يجب أن يكون أكبر من صفر');
    cashMovements.add(CashMovement(
        id: _id('CASH'),
        cashBoxId: cashBoxId,
        type: type,
        amount: amount,
        partyId: partyId,
        reference: reference,
        description: description,
        kind: kind,
        createdAt: createdAt ?? DateTime.now()));
  }

  Future<void> receiveFromParty(
      {required String cashBoxId,
      required String partyId,
      required double amount,
      String description = '',
      DateTime? createdAt,
      bool commit = true}) async {
    final ref = _id('REC');
    await _cash(
        cashBoxId: cashBoxId,
        type: 'قبض',
        amount: amount,
        partyId: partyId,
        reference: ref,
        description: description.isEmpty ? 'استلام من الطرف' : description,
        kind: 'قبض',
        createdAt: createdAt);
    await LedgerStore.instance.recordJournal(
        persist: false,
        notify: false,
        reference: ref,
        createdAt: createdAt,
        lines: [
          LedgerLine(
              accountId: 'cash:$cashBoxId',
              accountType: 'cash',
              description: 'قبض في الصندوق',
              debit: amount),
          LedgerLine(
              accountId: partyId,
              accountType: 'party',
              description: 'استلام نقدي',
              credit: amount)
        ]);
    if (commit) await _commit();
  }

  Future<void> receiveForParty(
      {required String cashBoxId,
      required String partyId,
      required double amount,
      String description = ''}) async {
    final ref = _id('ACCOUNT-REC');
    await _cash(
        cashBoxId: cashBoxId,
        type: 'قبض',
        amount: amount,
        partyId: partyId,
        reference: ref,
        description: description.isEmpty ? 'إضافة قبض للحساب' : description,
        kind: 'قبض');
    await LedgerStore.instance
        .recordJournal(persist: false, notify: false, reference: ref, lines: [
      LedgerLine(
          accountId: 'cash:$cashBoxId',
          accountType: 'cash',
          description: 'قبض مباشر في الصندوق',
          debit: amount),
      LedgerLine(
          accountId: partyId,
          accountType: 'party',
          description: 'قبض مباشر من الحساب',
          credit: amount)
    ]);
    await _commit();
  }

  Future<void> deliverToParty(
      {required String cashBoxId,
      required String partyId,
      required double amount,
      String description = ''}) async {
    final ref = _id('ACCOUNT-PAY');
    await _cash(
        cashBoxId: cashBoxId,
        type: 'صرف',
        amount: amount,
        partyId: partyId,
        reference: ref,
        description: description.isEmpty ? 'تسليم مبلغ للحساب' : description,
        kind: 'مسلمات');
    await LedgerStore.instance
        .recordJournal(persist: false, notify: false, reference: ref, lines: [
      LedgerLine(
          accountId: partyId,
          accountType: 'party',
          description: 'مسلمات للحساب',
          debit: amount),
      LedgerLine(
          accountId: 'cash:$cashBoxId',
          accountType: 'cash',
          description: 'صرف من الصندوق',
          credit: amount)
    ]);
    await _commit();
  }

  Future<void> deliverToSeller(
      {required String cashBoxId,
      required String sellerId,
      required double amount,
      String reference = '',
      String description = '',
      DateTime? createdAt,
      bool commit = true}) async {
    final ref = reference.isEmpty ? _id('PAY-SELLER') : reference;
    await _cash(
        cashBoxId: cashBoxId,
        type: 'صرف',
        amount: amount,
        partyId: sellerId,
        reference: ref,
        description: description.isEmpty ? 'تسليم للرعوي' : description,
        kind: 'مسلمات',
        createdAt: createdAt);
    sellerSettlements.add(SellerSettlement(
        id: _id('SET'),
        sellerId: sellerId,
        amount: amount,
        cashBoxId: cashBoxId,
        reference: ref,
        description: description.isEmpty ? 'تسليم للرعوي' : description,
        createdAt: createdAt ?? DateTime.now()));
    await LedgerStore.instance.recordJournal(
        persist: false,
        notify: false,
        reference: ref,
        createdAt: createdAt,
        lines: [
          LedgerLine(
              accountId: sellerId,
              accountType: 'seller',
              description: 'مسلمات للرعوي',
              debit: amount),
          LedgerLine(
              accountId: 'cash:$cashBoxId',
              accountType: 'cash',
              description: 'صرف من الصندوق',
              credit: amount)
        ]);
    if (commit) await _commit();
  }

  double sellerSoldNet(String sellerId) => sales
      .where((s) => s.sellerId == sellerId && !s.voided)
      .fold(0.0, (sum, s) => sum + s.net);
  double sellerSettled(String sellerId) => sellerSettlements
      .where((s) => s.sellerId == sellerId)
      .fold(0.0, (sum, s) => sum + s.amount);
  double sellerOutstanding(String sellerId) =>
      (sellerSoldNet(sellerId) - sellerSettled(sellerId))
          .clamp(0, double.infinity);

  double get brokerIncome =>
      sales.fold(0.0, (sum, sale) => sum + sale.fees + sale.customerFee) -
      dailyTaxes.fold(0.0, (sum, tax) => sum + tax.amount);
  double brokerIncomeForDate(DateTime date) {
    final day = DateTime(date.year, date.month, date.day);
    final next = day.add(const Duration(days: 1));
    return sales
        .where((s) =>
            !s.voided &&
            !s.createdAt.isBefore(day) &&
            s.createdAt.isBefore(next))
        .fold(0.0, (sum, sale) => sum + sale.fees + sale.customerFee);
  }

  double dailyTaxForDate(DateTime date) {
    final day = DateTime(date.year, date.month, date.day);
    final next = day.add(const Duration(days: 1));
    return dailyTaxes
        .where((tax) =>
            !tax.createdAt.isBefore(day) && tax.createdAt.isBefore(next))
        .fold(0.0, (sum, tax) => sum + tax.amount);
  }

  double brokerNetIncomeForDate(DateTime date) =>
      brokerIncomeForDate(date) - dailyTaxForDate(date);
  double get totalTax =>
      sales.fold(0.0, (sum, sale) => sum + sale.taxes) +
      dailyTaxes.fold(0.0, (sum, tax) => sum + tax.amount);
  double get totalBaseSales => sales.fold(0.0, (sum, sale) => sum + sale.gross);
  double get totalCustomerReceivables =>
      sales.fold(0.0, (sum, sale) => sum + sale.remaining);
  Map<String, double> _sellerOperationalBalances(Set<String> sellerIds) {
    final balances = <String, double>{
      for (final sellerId in sellerIds) sellerId: 0,
    };
    final settlementReferences = <String, Set<String>>{};
    for (final settlement in sellerSettlements) {
      if (!sellerIds.contains(settlement.sellerId)) continue;
      balances[settlement.sellerId] =
          (balances[settlement.sellerId] ?? 0) + settlement.amount;
      settlementReferences
          .putIfAbsent(settlement.sellerId, () => <String>{})
          .add(settlement.reference);
    }
    for (final sale in sales) {
      if (!sellerIds.contains(sale.sellerId) || sale.voided) continue;
      final soldNet = sale.quantity <= 0
          ? 0
          : sale.net * sale.sellableQuantity / sale.quantity;
      balances[sale.sellerId] = (balances[sale.sellerId] ?? 0) - soldNet;
      // بعض النسخ القديمة كانت تحفظ التسليم داخل البيع فقط دون صف تسوية مستقل.
      if (sale.deliveredToSeller > 0 &&
          settlementReferences[sale.sellerId]?.contains(sale.id) != true) {
        balances[sale.sellerId] =
            (balances[sale.sellerId] ?? 0) + sale.deliveredToSeller;
      }
    }
    // الحركات المباشرة من شاشة كشف الحساب لا تُضاف إلى sellerSettlements.
    for (final movement in cashMovements) {
      if (!sellerIds.contains(movement.partyId) ||
          !movement.reference.startsWith('ACCOUNT-')) continue;
      final effect =
          movement.type == 'صرف' ? movement.amount : -movement.amount;
      balances[movement.partyId] = (balances[movement.partyId] ?? 0) + effect;
    }
    for (final movement in movements) {
      if (sellerIds.contains(movement.toPartyId)) {
        balances[movement.toPartyId] =
            (balances[movement.toPartyId] ?? 0) + movement.amount;
      }
      if (sellerIds.contains(movement.fromPartyId)) {
        balances[movement.fromPartyId] =
            (balances[movement.fromPartyId] ?? 0) - movement.amount;
      }
    }
    return balances;
  }

  Map<String, double> balancesForParties(Iterable<Party> selectedParties) {
    final parties = selectedParties.toList(growable: false);
    final ids = parties.map((party) => party.id).toSet();
    final balances = LedgerStore.instance.balancesFor(ids);
    final sellerIds = parties
        .where((party) => party.isSeller)
        .map((party) => party.id)
        .toSet();
    if (sellerIds.isEmpty) return balances;

    final sellerEntryCounts =
        LedgerStore.instance.entryCountsFor(sellerIds, accountType: 'seller');
    final operational = _sellerOperationalBalances(sellerIds);
    for (final sellerId in sellerIds) {
      final hasSellerSales =
          sales.any((sale) => sale.sellerId == sellerId && !sale.voided);
      if (hasSellerSales && (sellerEntryCounts[sellerId] ?? 0) == 0) {
        final operationalBalance = operational[sellerId] ?? 0;
        if (operationalBalance.abs() > 0.005) {
          balances[sellerId] = operationalBalance;
        }
      }
    }
    return balances;
  }

  double balanceForParty(String partyId) {
    final party = findParty(partyId);
    if (party == null) return LedgerStore.instance.balanceFor(partyId);
    return balancesForParties([party])[partyId] ?? 0;
  }

  PartyAccountSummary partyAccountSummary(String partyId) {
    final party = findParty(partyId);
    if (party == null) {
      final entries = LedgerStore.instance.entriesFor(partyId);
      return PartyAccountSummary(
        owedToParty: entries.fold(0, (sum, entry) => sum + entry.credit),
        owedByParty: entries.fold(0, (sum, entry) => sum + entry.debit),
      );
    }

    final entries = LedgerStore.instance.entriesFor(partyId);
    if (entries.isNotEmpty) {
      return PartyAccountSummary(
        owedToParty: entries.fold(0, (sum, entry) => sum + entry.credit),
        owedByParty: entries.fold(0, (sum, entry) => sum + entry.debit),
      );
    }

    // دعم السجلات القديمة التي سبقت إنشاء دفتر الأستاذ للطرف.
    if (party.isSeller) {
      return PartyAccountSummary(
        owedToParty: sellerSoldNet(partyId),
        owedByParty: sellerSettled(partyId),
      );
    }
    final partySales = sales
        .where((sale) => sale.customerId == partyId && !sale.voided)
        .toList();
    final saleIds = partySales.map((sale) => sale.id).toSet();
    final paid = payments
            .where((payment) => saleIds.contains(payment.saleId))
            .fold<double>(0, (sum, payment) => sum + payment.amount) +
        cashMovements
            .where((movement) =>
                movement.partyId == partyId && movement.type == 'قبض')
            .fold<double>(0, (sum, movement) => sum + movement.amount);
    return PartyAccountSummary(
      owedToParty: paid,
      owedByParty: partySales.fold(0, (sum, sale) => sum + sale.buyerTotal),
    );
  }

  Future<void> addInventory(
      {required String sellerId,
      required double quantity,
      String note = ''}) async {
    if (quantity <= 0)
      throw const FormatException('الكمية يجب أن تكون أكبر من صفر');
    inventory.add(InventoryRecord(
        id: _id('INV'),
        sellerId: sellerId,
        quantity: quantity,
        note: note,
        createdAt: DateTime.now()));
    await _commit();
  }

  double availableFor(String sellerId) {
    final incoming = inventory
        .where((e) => e.sellerId == sellerId)
        .fold<double>(0, (sum, e) => sum + e.quantity);
    final sold = sales
        .where((e) => e.sellerId == sellerId && !e.voided)
        .fold<double>(0, (sum, e) => sum + e.sellableQuantity);
    return incoming - sold;
  }

  Future<SaleRecord> addSale(
      {required String sellerId,
      required String customerId,
      required double quantity,
      required double unitPrice,
      String productType = 'روس',
      String productSubtype = 'روس1',
      double paid = 0,
      double deliveredToSeller = 0,
      String? cashBoxId,
      double? sellerFeeRate,
      double? customerFeeRateOverride,
      double? manualCustomerFee,
      double? manualTaxRate,
      DateTime? saleDate}) async {
    if (!AdvancedStore.instance.can('sales.create'))
      throw const FormatException('لا تملك صلاحية إنشاء المبيعات');
    if (!saleProductTypes.contains(productType))
      throw const FormatException(
          'يجب اختيار نوع المنتج: روس أو عوارض أو شواجب');
    if (!(saleProductSubtypes[productType] ?? const <String>[])
        .contains(productSubtype))
      throw const FormatException('يجب اختيار تقسيم فرعي مرتبط بنوع المنتج');
    if (quantity <= 0)
      throw const FormatException('الكمية يجب أن تكون أكبر من صفر');
    if (unitPrice < 0)
      throw const FormatException('السعر لا يمكن أن يكون سالبًا');
    final gross = quantity * unitPrice;
    final sellerRate = sellerFeeRate ?? feeRate;
    final buyerRate = customerFeeRateOverride ?? customerFeeRate;
    final taxRateForSale = manualTaxRate ?? taxRate;
    if (manualCustomerFee != null && manualCustomerFee < 0)
      throw const FormatException('صلحة العميل اليدوية غير صالحة');
    if (sellerRate < 0 || buyerRate < 0 || taxRateForSale < 0)
      throw const FormatException('نسب العمولات والضريبة غير صالحة');
    final sellerFee = gross * sellerRate / 100;
    final buyerFee = manualCustomerFee ?? (gross * buyerRate / 100);
    final taxes = gross * taxRateForSale / 100;
    final sellerNet = gross - sellerFee;
    final customerTotal = gross + buyerFee + taxes;
    final paymentsBefore = payments.length;
    final cashMovementsBefore = cashMovements.length;
    final settlementsBefore = sellerSettlements.length;
    final ledgerBefore = LedgerStore.instance.entries.length;
    if (paid < 0 || paid > customerTotal)
      throw const FormatException('قيمة الدفعة غير صالحة');
    if (deliveredToSeller < 0 || deliveredToSeller > sellerNet)
      throw const FormatException('المبلغ المسلم للرعوي غير صالح');
    if (findParty(sellerId) == null || findParty(customerId) == null)
      throw const FormatException('يجب اختيار بائع وعميل موجودين');
    if ((paid > 0 || deliveredToSeller > 0) &&
        !cashBoxes.any((box) => box.id == (cashBoxId ?? '')))
      throw const FormatException('يجب اختيار صندوق نقدي صالح للعملية');
    final sale = SaleRecord(
        id: _id('SALE'),
        sellerId: sellerId,
        customerId: customerId,
        quantity: quantity,
        unitPrice: unitPrice,
        gross: gross,
        fees: sellerFee,
        taxes: taxes,
        net: sellerNet,
        paid: paid,
        customerFee: buyerFee,
        customerTotal: customerTotal,
        createdAt: saleDate ?? DateTime.now(),
        deliveredToSeller: deliveredToSeller,
        productType: productType,
        productSubtype: productSubtype);
    sales.add(sale);
    if (paid > 0)
      payments.add(PaymentRecord(
          id: _id('PAY'),
          saleId: sale.id,
          amount: paid,
          method: 'نقدي',
          createdAt: sale.createdAt));
    if (paid > 0)
      await receiveFromParty(
          cashBoxId: cashBoxId ?? cashBoxes.first.id,
          partyId: customerId,
          amount: paid,
          description: 'قبض بيع ${sale.id}',
          createdAt: sale.createdAt,
          commit: false);
    if (deliveredToSeller > 0)
      await deliverToSeller(
          cashBoxId: cashBoxId ?? cashBoxes.first.id,
          sellerId: sellerId,
          amount: deliveredToSeller,
          reference: sale.id,
          createdAt: sale.createdAt,
          commit: false);
    await LedgerStore.instance.recordSale(
        customerId: customerId,
        sellerId: sellerId,
        reference: sale.id,
        customerTotal: customerTotal,
        sellerNet: sellerNet,
        sellerFee: sellerFee,
        customerFee: buyerFee,
        taxes: taxes,
        createdAt: sale.createdAt,
        persist: false,
        notify: false);
    // receiveFromParty يسجل قيد الدفعة والقبض مرة واحدة؛ لا نكرر القيد هنا.
    await _commitIncremental(
      newSales: [sale],
      newPayments: payments.skip(paymentsBefore),
      newCashMovements: cashMovements.skip(cashMovementsBefore),
      newSettlements: sellerSettlements.skip(settlementsBefore),
      newLedgerEntries: LedgerStore.instance.entries.skip(ledgerBefore),
      notifySales: true,
    );
    return sale;
  }

  Future<void> receiveForExpense(
          {required String cashBoxId,
          required double amount,
          String accountId = 'expenses',
          String description = ''}) =>
      receiveForParty(
          cashBoxId: cashBoxId,
          partyId: accountId,
          amount: amount,
          description: description.isEmpty ? 'قبض لحساب الصرف' : description);
  Future<void> deliverToExpense(
          {required String cashBoxId,
          required double amount,
          String accountId = 'expenses',
          String description = ''}) =>
      deliverToParty(
          cashBoxId: cashBoxId,
          partyId: accountId,
          amount: amount,
          description: description.isEmpty ? 'دفع من حساب الصرف' : description);

  Future<void> updateSale(
      {required String saleId,
      required double quantity,
      required double unitPrice,
      required double sellerFeeRate,
      required double customerFeeRate,
      double? manualCustomerFee,
      String? productType,
      String? productSubtype}) async {
    if (!AdvancedStore.instance.can('sales.update'))
      throw const FormatException('لا تملك صلاحية تعديل المبيعات');
    final sale = sales.firstWhere((item) => item.id == saleId);
    if (sale.voided ||
        sale.paid > 0 ||
        sale.deliveredToSeller > 0 ||
        sale.returnedQuantity > 0)
      throw const FormatException(
          'لا يمكن تعديل بيع له دفعات أو مسلمات أو مرتجعات؛ استخدم الإلغاء والتسجيل العكسي.');
    if (quantity <= 0 ||
        unitPrice < 0 ||
        sellerFeeRate < 0 ||
        customerFeeRate < 0)
      throw const FormatException('بيانات البيع المعدلة غير صالحة');
    if (manualCustomerFee != null && manualCustomerFee < 0)
      throw const FormatException('صلحة العميل اليدوية غير صالحة');
    final nextProductType = productType ?? sale.productType;
    final nextProductSubtype = productSubtype ?? sale.productSubtype;
    if (!saleProductTypes.contains(nextProductType) ||
        !(saleProductSubtypes[nextProductType] ?? const <String>[])
            .contains(nextProductSubtype))
      throw const FormatException('نوع المنتج والتقسيم الفرعي غير صالحين');
    final gross = quantity * unitPrice;
    final sellerFee = gross * sellerFeeRate / 100;
    final buyerFee = manualCustomerFee ?? (gross * customerFeeRate / 100);
    // Keep the tax percentage originally applied to this sale; later global
    // setting changes must not rewrite historical tax when editing a sale.
    final originalTaxRate = sale.gross > 0 ? sale.taxes / sale.gross : taxRate;
    final taxes = gross * originalTaxRate;
    final sellerNet = gross - sellerFee;
    final customerTotal = gross + buyerFee + taxes;
    LedgerStore.instance.entries
        .removeWhere((entry) => entry.reference == sale.id);
    sale.quantity = quantity;
    sale.unitPrice = unitPrice;
    sale.productType = nextProductType;
    sale.productSubtype = nextProductSubtype;
    sale.gross = gross;
    sale.fees = sellerFee;
    sale.taxes = taxes;
    sale.net = sellerNet;
    sale.customerFee = buyerFee;
    sale.customerTotal = customerTotal;
    await LedgerStore.instance.recordSale(
        customerId: sale.customerId,
        sellerId: sale.sellerId,
        reference: sale.id,
        customerTotal: customerTotal,
        sellerNet: sellerNet,
        sellerFee: sellerFee,
        customerFee: buyerFee,
        taxes: taxes,
        createdAt: sale.createdAt,
        persist: false,
        notify: false);
    await _commit();
  }

  double taxOwnerPurchasesForDate(DateTime date) {
    final day = DateTime(date.year, date.month, date.day);
    final next = day.add(const Duration(days: 1));
    return sales.where((sale) {
      final customer = findParty(sale.customerId);
      final isTaxOwner = sale.customerId == 'taxes' ||
          sale.customerId == 'SYS-TAX' ||
          customer?.linkedAccountId == 'taxes';
      return !sale.voided &&
          isTaxOwner &&
          !sale.createdAt.isBefore(day) &&
          sale.createdAt.isBefore(next);
    }).fold(0.0, (sum, sale) => sum + sale.buyerTotal);
  }

  double _allocatedTaxPurchaseOffset(DateTime date, {String? excludingId}) {
    final available = taxOwnerPurchasesForDate(date);
    final allocated = dailyTaxes
        .where((tax) =>
            tax.id != excludingId &&
            tax.createdAt.year == date.year &&
            tax.createdAt.month == date.month &&
            tax.createdAt.day == date.day)
        .fold(0.0, (sum, tax) => sum + tax.purchaseOffset);
    return (available - allocated).clamp(0.0, double.infinity).toDouble();
  }

  Future<void> updateDailyTax(
      {required String id,
      required double amount,
      required DateTime date,
      required String description,
      String cashBoxId = ''}) async {
    if (amount <= 0)
      throw const FormatException('قيمة الضريبة يجب أن تكون أكبر من صفر');
    final index = dailyTaxes.indexWhere((item) => item.id == id);
    if (index < 0) throw const FormatException('الضريبة غير موجودة');
    final old = dailyTaxes[index];
    final purchaseOffset = _allocatedTaxPurchaseOffset(date, excludingId: id)
        .clamp(0.0, amount)
        .toDouble();
    final netAmount =
        (amount - purchaseOffset).clamp(0.0, double.infinity).toDouble();
    final selectedBox = cashBoxId.isEmpty ? old.cashBoxId : cashBoxId;
    final paidAmount = selectedBox.isEmpty
        ? 0.0
        : old.paidAmount.clamp(0.0, netAmount).toDouble();
    dailyTaxes[index] = DailyTaxRecord(
        id: id,
        amount: amount,
        description:
            description.trim().isEmpty ? 'ضريبة يومية' : description.trim(),
        createdAt: date,
        cashBoxId: selectedBox,
        purchaseOffset: purchaseOffset,
        paidAmount: paidAmount);
    LedgerStore.instance.entries.removeWhere((entry) => entry.reference == id);
    cashMovements.removeWhere((movement) => movement.reference == id);
    final lines = <LedgerLine>[
      LedgerLine(
          accountId: 'broker_income',
          accountType: 'system',
          description: 'استحقاق ضريبة يومية',
          debit: amount),
      if (selectedBox.isNotEmpty && paidAmount > 0)
        LedgerLine(
            accountId: 'taxes',
            accountType: 'system',
            description: 'تسوية صافي الضريبة بعد خصم مشتريات صاحب الضريبة',
            debit: paidAmount),
      LedgerLine(
          accountId: 'taxes',
          accountType: 'system',
          description: dailyTaxes[index].description,
          credit: amount),
      if (selectedBox.isNotEmpty && paidAmount > 0)
        LedgerLine(
            accountId: 'cash:$selectedBox',
            accountType: 'cash',
            description: 'دفع صافي الضريبة من الصندوق',
            credit: paidAmount),
    ];
    if (selectedBox.isNotEmpty && paidAmount > 0)
      await _cash(
          cashBoxId: selectedBox,
          type: 'صرف',
          amount: paidAmount,
          partyId: 'taxes',
          reference: id,
          description: 'دفع صافي الضريبة بعد خصم المشتريات',
          kind: 'ضريبة');
    await LedgerStore.instance.recordJournal(
        persist: false, notify: false, reference: id, lines: lines);
    await _commit();
  }

  Future<void> deleteDailyTax(String id) async {
    final tax = dailyTaxes.firstWhere((item) => item.id == id);
    final linkedCashIds = cashMovements
        .where((movement) => movement.reference == id)
        .map((movement) => movement.id)
        .toList(growable: false);
    final linkedLedgerIds = LedgerStore.instance.entries
        .where((entry) => entry.reference == id)
        .map((entry) => entry.id)
        .toList(growable: false);
    dailyTaxes.remove(tax);
    cashMovements.removeWhere((movement) => movement.reference == id);
    LedgerStore.instance.entries.removeWhere((entry) => entry.reference == id);
    _pendingSyncDeletes.addAll([
      {'collection': 'daily_taxes', 'id': id},
      ...linkedCashIds.map(
          (movementId) => {'collection': 'cash_movements', 'id': movementId}),
      ...linkedLedgerIds
          .map((entryId) => {'collection': 'ledger_entries', 'id': entryId}),
    ]);
    await _commit();
  }

  Future<void> addDailyTax(
      {required double amount,
      required DateTime date,
      String description = '',
      String cashBoxId = '',
      double? paidAmount}) async {
    if (amount <= 0)
      throw const FormatException('قيمة الضريبة يجب أن تكون أكبر من صفر');
    final purchaseOffset =
        _allocatedTaxPurchaseOffset(date).clamp(0.0, amount).toDouble();
    final netAmount =
        (amount - purchaseOffset).clamp(0.0, double.infinity).toDouble();
    final actualPaid = paidAmount ?? (cashBoxId.isEmpty ? 0 : netAmount);
    if (actualPaid < 0 || actualPaid > netAmount)
      throw const FormatException(
          'المسلّمات لا يمكن أن تتجاوز صافي الضريبة المستحقة');
    final tax = DailyTaxRecord(
        id: _id('TAX'),
        amount: amount,
        description: description.isEmpty ? 'ضريبة يومية' : description,
        createdAt: date,
        cashBoxId: cashBoxId,
        purchaseOffset: purchaseOffset,
        paidAmount: actualPaid);
    final cashBefore = cashMovements.length;
    final ledgerBefore = LedgerStore.instance.entries.length;
    dailyTaxes.add(tax);
    final lines = <LedgerLine>[
      LedgerLine(
          accountId: 'broker_income',
          accountType: 'system',
          description: 'استحقاق ضريبة يومية',
          debit: amount),
      if (actualPaid > 0)
        LedgerLine(
            accountId: 'taxes',
            accountType: 'system',
            description: 'تسليم جزء من الضريبة المستحقة',
            debit: actualPaid),
      LedgerLine(
          accountId: 'taxes',
          accountType: 'system',
          description: tax.description,
          credit: amount),
      if (cashBoxId.isNotEmpty && actualPaid > 0)
        LedgerLine(
            accountId: 'cash:$cashBoxId',
            accountType: 'cash',
            description: 'تسليم الضريبة من الصندوق',
            credit: actualPaid),
    ];
    if (cashBoxId.isNotEmpty && actualPaid > 0)
      await _cash(
          cashBoxId: cashBoxId,
          type: 'صرف',
          amount: actualPaid,
          partyId: 'taxes',
          reference: tax.id,
          description: 'دفع صافي الضريبة بعد خصم المشتريات',
          kind: 'ضريبة');
    await LedgerStore.instance.recordJournal(
        persist: false, notify: false, reference: tax.id, lines: lines);
    await _commitIncremental(
      newDailyTaxes: [tax],
      newCashMovements: cashMovements.skip(cashBefore),
      newLedgerEntries: LedgerStore.instance.entries.skip(ledgerBefore),
    );
  }

  Future<void> addPayment(
      {required String saleId,
      required double amount,
      required String method,
      String? cashBoxId}) async {
    if (!AdvancedStore.instance.can('payments.create'))
      throw const FormatException('لا تملك صلاحية تسجيل الدفعات');
    final sale = sales.firstWhere((e) => e.id == saleId);
    if (sale.voided)
      throw const FormatException('لا يمكن تسجيل دفعة على بيع ملغى');
    if (amount <= 0 || amount > sale.remaining)
      throw const FormatException('قيمة الدفعة أكبر من المتبقي أو غير صالحة');
    final selectedCashBox =
        cashBoxId ?? (cashBoxes.isEmpty ? '' : cashBoxes.first.id);
    if (selectedCashBox.isEmpty ||
        !cashBoxes.any((box) => box.id == selectedCashBox))
      throw const FormatException('لا يوجد صندوق نقدي صالح للدفعة');
    final paymentBefore = payments.length;
    final cashBefore = cashMovements.length;
    final ledgerBefore = LedgerStore.instance.entries.length;
    sale.paid += amount;
    payments.add(PaymentRecord(
        id: _id('PAY'),
        saleId: saleId,
        amount: amount,
        method: method,
        createdAt: DateTime.now()));
    await receiveFromParty(
        cashBoxId: selectedCashBox,
        partyId: sale.customerId,
        amount: amount,
        description: 'قبض دفعة إضافية $saleId',
        commit: false);
    // receiveFromParty يسجل قيد العميل، لذلك لا نكرر قيد Ledger هنا.
    await _commitIncremental(
      newSales: [sale],
      newPayments: payments.skip(paymentBefore),
      newCashMovements: cashMovements.skip(cashBefore),
      newLedgerEntries: LedgerStore.instance.entries.skip(ledgerBefore),
      notifySales: true,
      notifyPayments: true,
    );
  }

  Future<void> returnSale(
      {required String saleId, required double quantity}) async {
    if (!AdvancedStore.instance.can('sales.void'))
      throw const FormatException('لا تملك صلاحية الإرجاع');
    final sale = sales.firstWhere((e) => e.id == saleId);
    if (sale.voided) throw const FormatException('لا يمكن إرجاع بيع ملغى');
    if (sale.paid > 0 || sale.deliveredToSeller > 0)
      throw const FormatException(
          'لا يمكن إرجاع بيع له قبض أو مسلمات؛ استخدم الإلغاء والتسوية النقدية أولًا');
    if (quantity <= 0 || quantity > sale.sellableQuantity)
      throw const FormatException('كمية الإرجاع غير صالحة');
    if (sale.quantity <= 0 || sale.gross <= 0)
      throw const FormatException('بيانات البيع غير صالحة للإرجاع');
    final ratio = quantity / sale.quantity;
    final returnedSellerFee = sale.fees * ratio;
    final returnedCustomerFee = sale.customerFee * ratio;
    final returnedTaxes = sale.taxes * ratio;
    final returnedSellerNet = sale.net * ratio;
    final returnedCustomerTotal = sale.customerTotal * ratio;
    final returnReference = _id('RETURN');
    await LedgerStore.instance.recordJournal(
        persist: false,
        notify: false,
        reference: returnReference,
        lines: [
          LedgerLine(
              accountId: sale.customerId,
              accountType: 'customer',
              description: 'عكس قيمة الإرجاع $saleId',
              credit: returnedCustomerTotal),
          LedgerLine(
              accountId: sale.sellerId,
              accountType: 'seller',
              description: 'عكس مستحقات الرعوي للإرجاع $saleId',
              debit: returnedSellerNet),
          if (returnedSellerFee > 0)
            LedgerLine(
                accountId: 'seller_fees',
                accountType: 'system',
                description: 'عكس صلحة الرعوي للإرجاع $saleId',
                debit: returnedSellerFee),
          if (returnedCustomerFee > 0)
            LedgerLine(
                accountId: 'customer_fees',
                accountType: 'system',
                description: 'عكس صلحة العميل للإرجاع $saleId',
                debit: returnedCustomerFee),
          if (returnedTaxes > 0)
            LedgerLine(
                accountId: 'taxes',
                accountType: 'system',
                description: 'عكس ضريبة البيع للإرجاع $saleId',
                debit: returnedTaxes),
        ]);
    // Update the quantity only after the reversing journal was accepted.
    sale.returnedQuantity += quantity;
    await _commit();
  }

  Future<void> voidSale(String saleId) async {
    if (!AdvancedStore.instance.can('sales.void'))
      throw const FormatException('لا تملك صلاحية إلغاء البيع');
    final sale = sales.firstWhere((e) => e.id == saleId);
    if (sale.voided) throw const FormatException('البيع ملغى مسبقًا');

    final remainingRatio =
        ((sale.quantity - sale.returnedQuantity) / sale.quantity)
            .clamp(0.0, 1.0)
            .toDouble();
    if (sale.quantity <= 0 || remainingRatio < 0)
      throw const FormatException('كمية البيع غير صالحة للإلغاء');

    // Resolve the original cash boxes from the linked movements. Never refund
    // money to cashBoxes.first when the original transaction used another box.
    final refundByCashBox = <String, double>{};
    if (sale.paid > 0) {
      for (final movement in cashMovements.where((item) =>
          item.partyId == sale.customerId &&
          item.type == 'قبض' &&
          item.description.contains(sale.id))) {
        refundByCashBox.update(
          movement.cashBoxId,
          (amount) => amount + movement.amount,
          ifAbsent: () => movement.amount,
        );
      }
      final recordedRefund = refundByCashBox.values.fold<double>(
          0, (sum, amount) => sum + amount);
      if ((recordedRefund - sale.paid).abs() > 0.005) {
        throw const FormatException(
            'تعذر تحديد صناديق قبض البيع بدقة؛ أوقفنا الإلغاء لحماية أرصدة الصناديق.');
      }
    }

    final deliveryByCashBox = <String, double>{};
    if (sale.deliveredToSeller > 0) {
      for (final settlement in sellerSettlements.where(
          (item) => item.reference == sale.id)) {
        deliveryByCashBox.update(
          settlement.cashBoxId,
          (amount) => amount + settlement.amount,
          ifAbsent: () => settlement.amount,
        );
      }
      final recordedDelivery = deliveryByCashBox.values.fold<double>(
          0, (sum, amount) => sum + amount);
      if ((recordedDelivery - sale.deliveredToSeller).abs() > 0.005) {
        throw const FormatException(
            'تعذر تحديد صندوق مسلمات البيع بدقة؛ أوقفنا الإلغاء لحماية الأرصدة.');
      }
    }

    final voidReference = '${sale.id}:VOID';
    final removedPaymentIds = payments
        .where((payment) => payment.saleId == sale.id)
        .map((payment) => payment.id)
        .toList(growable: false);
    final removedSettlementIds = sellerSettlements
        .where((item) => item.reference == sale.id)
        .map((item) => item.id)
        .toList(growable: false);

    final remainingCustomerTotal = sale.customerTotal * remainingRatio;
    final remainingSellerNet = sale.net * remainingRatio;
    final remainingSellerFee = sale.fees * remainingRatio;
    final remainingCustomerFee = sale.customerFee * remainingRatio;
    final remainingTaxes = sale.taxes * remainingRatio;

    final lines = <LedgerLine>[
      if (remainingCustomerTotal > 0)
        LedgerLine(
            accountId: sale.customerId,
            accountType: 'customer',
            description: 'عكس قيمة البيع الملغى المتبقية',
            credit: remainingCustomerTotal),
      if (remainingSellerNet > 0)
        LedgerLine(
            accountId: sale.sellerId,
            accountType: 'seller',
            description: 'عكس صافي مستحقات البيع الملغى المتبقية',
            debit: remainingSellerNet),
      if (remainingSellerFee > 0)
        LedgerLine(
            accountId: 'seller_fees',
            accountType: 'system',
            description: 'عكس عمولة البائع للبيع الملغى',
            debit: remainingSellerFee),
      if (remainingCustomerFee > 0)
        LedgerLine(
            accountId: 'customer_fees',
            accountType: 'system',
            description: 'عكس عمولة العميل للبيع الملغى',
            debit: remainingCustomerFee),
      if (remainingTaxes > 0)
        LedgerLine(
            accountId: 'taxes',
            accountType: 'system',
            description: 'عكس ضريبة البيع الملغى',
            debit: remainingTaxes),
      for (final entry in refundByCashBox.entries)
        LedgerLine(
            accountId: 'cash:${entry.key}',
            accountType: 'cash',
            description: 'رد دفعة البيع من الصندوق الأصلي',
            credit: entry.value),
      if (sale.paid > 0)
        LedgerLine(
            accountId: sale.customerId,
            accountType: 'customer',
            description: 'تسوية رد دفعة العميل',
            debit: sale.paid),
      for (final entry in deliveryByCashBox.entries)
        LedgerLine(
            accountId: 'cash:${entry.key}',
            accountType: 'cash',
            description: 'استرداد المسلمات إلى الصندوق الأصلي',
            debit: entry.value),
      if (sale.deliveredToSeller > 0)
        LedgerLine(
            accountId: sale.sellerId,
            accountType: 'seller',
            description: 'تسوية استرداد مسلمات البائع',
            credit: sale.deliveredToSeller),
    ];

    // If the sale was already fully returned, only mark it voided; a zero-value
    // journal is invalid and the return journal already reversed the sale.
    if (lines.isNotEmpty) {
      await LedgerStore.instance.recordJournal(
          reference: voidReference,
          lines: lines,
          persist: false,
          notify: false);
    }

    for (final entry in refundByCashBox.entries) {
      await _cash(
          cashBoxId: entry.key,
          type: 'صرف',
          amount: entry.value,
          partyId: sale.customerId,
          reference: voidReference,
          description: 'رد دفعة البيع الملغى ${sale.id}',
          kind: 'رد دفعة');
    }
    for (final entry in deliveryByCashBox.entries) {
      await _cash(
          cashBoxId: entry.key,
          type: 'قبض',
          amount: entry.value,
          partyId: sale.sellerId,
          reference: voidReference,
          description: 'استرداد مسلمات البيع الملغى ${sale.id}',
          kind: 'استرداد مسلمات');
    }

    payments.removeWhere((payment) => payment.saleId == sale.id);
    sellerSettlements.removeWhere((item) => item.reference == sale.id);
    _pendingSyncDeletes.addAll([
      ...removedPaymentIds.map((id) => {'collection': 'payments', 'id': id}),
      ...removedSettlementIds
          .map((id) => {'collection': 'seller_settlements', 'id': id}),
    ]);
    sale.returnedQuantity = sale.quantity;
    sale.voided = true;
    await _commit();
  }

  Future<void> updateAppearance({
    required String newThemePreset,
    required int newAccentColorValue,
    required Map<String, String> newTerms,
    String? newPdfTemplate,
    bool? newShowReportReferences,
  }) async {
    themePreset = newThemePreset;
    accentColorValue = newAccentColorValue;
    if (newPdfTemplate != null) pdfTemplate = newPdfTemplate;
    if (newShowReportReferences != null)
      showReportReferences = newShowReportReferences;
    terms.addAll(newTerms);
    await _commit();
    notifyListeners();
    // الشاشات تستمع إلى AppStoreScope، لذلك يجب بث الإشعار العام بعد تغيير
    // المصطلحات حتى تظهر التسميات الجديدة فورًا، كما تظهر في PDF.
    AppUpdateHub.instance.emit();
  }

  Future<void> updateCompanyProfile(
      {required String newCompanyName,
      required String newCompanySubtitle,
      required String newCompanyPhone,
      required String newCompanyAddress,
      required String newCompanyEmail,
      required String newCompanyTaxNumber,
      required String newCompanyLogoBase64}) async {
    companyName = newCompanyName.trim().isEmpty
        ? 'Market Accounting'
        : newCompanyName.trim();
    companySubtitle = newCompanySubtitle.trim();
    companyPhone = newCompanyPhone.trim();
    companyAddress = newCompanyAddress.trim();
    companyEmail = newCompanyEmail.trim();
    companyTaxNumber = newCompanyTaxNumber.trim();
    companyLogoBase64 = newCompanyLogoBase64;
    await _commit();
    notifyListeners();
  }

  Future<void> updateSettings(
      {required double newFeeRate,
      required double newTaxRate,
      double? newCustomerFeeRate,
      String? newCurrency,
      bool? showSaleProductType,
      bool? showSaleProductSubtype,
      bool? messageIncludeQuantity,
      bool? messageIncludeUnitPrice,
      int? messageMaxLength,
      String? messageTemplate,
      int? messageSmsMaxLength,
      String? messageSmsTemplate}) async {
    if (newFeeRate < 0 ||
        newTaxRate < 0 ||
        (newCustomerFeeRate != null && newCustomerFeeRate < 0))
      throw const FormatException('النسب لا يمكن أن تكون سالبة');
    feeRate = newFeeRate;
    customerFeeRate = newCustomerFeeRate ?? customerFeeRate;
    taxRate = newTaxRate;
    if (newCurrency != null && newCurrency.trim().isNotEmpty)
      currency = newCurrency.trim();
    if (showSaleProductType != null)
      this.showSaleProductType = showSaleProductType;
    if (showSaleProductSubtype != null)
      this.showSaleProductSubtype = showSaleProductSubtype;
    if (messageIncludeQuantity != null)
      this.messageIncludeQuantity = messageIncludeQuantity;
    if (messageIncludeUnitPrice != null)
      this.messageIncludeUnitPrice = messageIncludeUnitPrice;
    if (messageMaxLength != null)
      this.messageMaxLength = messageMaxLength.clamp(300, 5000);
    if (messageTemplate != null && messageTemplate.trim().isNotEmpty)
      this.messageTemplate = messageTemplate.trim();
    if (messageSmsMaxLength != null)
      this.messageSmsMaxLength = messageSmsMaxLength.clamp(70, 1000);
    if (messageSmsTemplate != null && messageSmsTemplate.trim().isNotEmpty)
      this.messageSmsTemplate = messageSmsTemplate.trim();
    await _commit();
    notifyListeners();
  }

  String _id(String prefix) => '$prefix-${const Uuid().v4()}';

  Future<void> _enqueueSyncEvents(
    DatabaseExecutor tx, {
    required List<SaleRecord> salesRows,
    required List<PaymentRecord> paymentRows,
    required List<AccountMovement> movementRows,
    required List<CashMovement> cashRows,
    required List<SellerSettlement> settlementRows,
    required List<LedgerEntry> ledgerRows,
    required List<DailyTaxRecord> dailyTaxRows,
  }) async {
    final tenantRows = await tx.query(
      'tenant_profile',
      columns: ['tenant_id'],
      where: 'id = 1',
      limit: 1,
    );
    // يمكن للتطبيق العمل محليًا قبل إعداد Firebase؛ عندها لا ننشئ Outbox
    // غير مرتبط بمؤسسة حتى لا تختلط البيانات لاحقًا.
    if (tenantRows.isEmpty) return;
    final tenantId = '${tenantRows.first['tenant_id'] ?? ''}'.trim();
    if (tenantId.isEmpty) return;

    final deviceRows = await tx.query(
      'app_settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: ['sync.device_id'],
      limit: 1,
    );
    var deviceId =
        deviceRows.isEmpty ? '' : '${deviceRows.first['value'] ?? ''}';
    if (deviceId.trim().isEmpty) {
      deviceId = const Uuid().v4();
      await tx.insert(
          'app_settings', {'key': 'sync.device_id', 'value': deviceId},
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
    final outbox = SyncOutboxRepository(SqliteStore.instance);
    Future<void> enqueueEntity(String collection, String id,
        Map<String, dynamic> payload) =>
        outbox.enqueue(
          id: '$collection:$id',
          tenantId: tenantId,
          entityType: collection,
          entityId: id,
          operation: 'upsert',
          payload: payload,
          schemaVersion: 1,
          deviceId: deviceId,
          executor: tx,
        );
    for (final sale in salesRows) {
      await enqueueEntity('sales', sale.id, sale.toJson());
    }
    for (final payment in paymentRows) {
      await enqueueEntity('payments', payment.id, payment.toJson());
    }
    for (final movement in movementRows) {
      await enqueueEntity('account_movements', movement.id, movement.toJson());
    }
    for (final movement in cashRows) {
      await enqueueEntity('cash_movements', movement.id, movement.toJson());
    }
    for (final settlement in settlementRows) {
      await enqueueEntity('seller_settlements', settlement.id, settlement.toJson());
    }
    for (final tax in dailyTaxRows) {
      await enqueueEntity('daily_taxes', tax.id, tax.toJson());
    }
    for (final entry in ledgerRows) {
      await enqueueEntity('ledger_entries', entry.id, entry.toJson());
    }
  }

  Future<void> _enqueueFullSyncSnapshot(
    DatabaseExecutor tx, {
    Map<String, Set<String>>? onlyEntityKeys,
  }) async {
    final tenantRows = await tx.query('tenant_profile',
        columns: ['tenant_id'], where: 'id = 1', limit: 1);
    if (tenantRows.isEmpty) return;
    final tenantId = '${tenantRows.first['tenant_id'] ?? ''}'.trim();
    if (tenantId.isEmpty) return;
    final deviceRows = await tx.query('app_settings',
        columns: ['value'],
        where: 'key = ?',
        whereArgs: ['sync.device_id'],
        limit: 1);
    var deviceId =
        deviceRows.isEmpty ? '' : '${deviceRows.first['value'] ?? ''}';
    if (deviceId.trim().isEmpty) {
      deviceId = const Uuid().v4();
      await tx.insert(
          'app_settings', {'key': 'sync.device_id', 'value': deviceId},
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
    final outbox = SyncOutboxRepository(SqliteStore.instance);
    Future<void> enqueue(
            String collection, String id, Map<String, dynamic> payload) async {
      if (onlyEntityKeys != null &&
          !(onlyEntityKeys[collection]?.contains(id) ?? false)) {
        return;
      }
      await outbox.enqueue(
        id: '$collection:$id',
        tenantId: tenantId,
        entityType: collection,
        entityId: id,
        operation: 'upsert',
        payload: payload,
        schemaVersion: 1,
        deviceId: deviceId,
        executor: tx,
        forcePending: onlyEntityKeys != null,
      );
    }
    if (onlyEntityKeys == null) for (final deletion in _pendingSyncDeletes) {
      await outbox.enqueue(
        id: 'delete:${deletion['collection']}:${deletion['id']}',
        tenantId: tenantId,
        entityType: deletion['collection']!,
        entityId: deletion['id']!,
        operation: 'delete',
        payload: <String, dynamic>{},
        schemaVersion: 1,
        deviceId: deviceId,
        executor: tx,
      );
    }
    for (final party in parties) {
      await enqueue('parties', party.id, party.toJson());
    }
    for (final sale in sales) {
      await enqueue('sales', sale.id, sale.toJson());
    }
    for (final payment in payments) {
      await enqueue('payments', payment.id, payment.toJson());
    }
    for (final item in inventory) {
      await enqueue('inventory', item.id, item.toJson());
    }
    for (final tax in dailyTaxes) {
      await enqueue('daily_taxes', tax.id, tax.toJson());
    }
    for (final box in cashBoxes) {
      await enqueue('cash_boxes', box.id, box.toJson());
    }
    for (final movement in cashMovements) {
      await enqueue('cash_movements', movement.id, movement.toJson());
    }
    for (final movement in movements) {
      await enqueue('account_movements', movement.id, movement.toJson());
    }
    for (final settlement in sellerSettlements) {
      await enqueue('seller_settlements', settlement.id, settlement.toJson());
    }
    for (final entry in LedgerStore.instance.entries) {
      await enqueue('ledger_entries', entry.id, entry.toJson());
    }
    final advanced = AdvancedStore.instance;
    for (final item in advanced.expenseAccounts) {
      await enqueue('expense_accounts', item.id, item.toJson());
    }
    for (final item in advanced.expenses) {
      await enqueue('expenses', item.id, item.toJson());
    }
    for (final item in advanced.settlements) {
      await enqueue('settlements', item.id, item.toJson());
    }
    for (final item in advanced.users) {
      await enqueue('users', item.id, item.toJson());
    }
    for (final item in advanced.audit) {
      await enqueue('audit_logs', item.id, item.toJson());
    }
    final closingRows = await tx.query('daily_closings');
    for (final row in closingRows) {
      final id = '${row['id'] ?? ''}';
      if (id.isEmpty) continue;
      await enqueue('daily_closings', id, {
        'id': id,
        'closingDate': row['closing_date'],
        'status': row['status'],
        'salesCount': row['sales_count'],
        'salesTotal': row['sales_total'],
        'ledgerDebit': row['ledger_debit'],
        'ledgerCredit': row['ledger_credit'],
        'cashTotalOpening': row['cash_total_opening'],
        'cashTotalClosing': row['cash_total_closing'],
        'integrityHash': row['integrity_hash'],
        'closedBy': row['closed_by'],
        'closedAt': row['closed_at'],
        'reopenedBy': row['reopened_by'],
        'reopenedAt': row['reopened_at'],
        'note': row['note'],
      });
    }
    final fiscalYears = await tx.query('fiscal_years');
    for (final row in fiscalYears) {
      final year = row['year'];
      if (year == null) continue;
      await enqueue('fiscal_years', '$year', {
        'year': year,
        'startsAt': row['starts_at'],
        'endsAt': row['ends_at'],
        'status': row['status'],
        'archiveDriveFileId': row['archive_drive_file_id'],
        'archiveSha256': row['archive_sha256'],
        'closedAt': row['closed_at'],
        'closedBy': row['closed_by'],
        'createdAt': row['created_at'],
      });
    }
    final fiscalArchives = await tx.query('fiscal_archives');
    for (final row in fiscalArchives) {
      final id = '${row['id'] ?? ''}';
      if (id.isEmpty) continue;
      await enqueue('fiscal_archives', id, {
        'id': id,
        'fiscalYear': row['fiscal_year'],
        'driveFileId': row['drive_file_id'],
        // A local path is device-specific and must never be copied to peers.
        'localPath': '',
        'sha256': row['sha256'],
        'recordCount': row['record_count'],
        'createdAt': row['created_at'],
      });
    }
    final openingBalances = await tx.query('opening_balances');
    for (final row in openingBalances) {
      final id = '${row['id'] ?? ''}';
      if (id.isEmpty) continue;
      await enqueue('opening_balances', id, {
        'id': id,
        'fiscalYear': row['fiscal_year'],
        'accountId': row['account_id'],
        'accountType': row['account_type'],
        'partyId': row['party_id'],
        'cashBoxId': row['cash_box_id'],
        'inventoryItemId': row['inventory_item_id'],
        'debit': row['debit'],
        'credit': row['credit'],
        'balance': row['balance'],
        'sourceYear': row['source_year'],
        'createdAt': row['created_at'],
      });
    }
    final settings = <String, dynamic>{
      'feeRate': feeRate,
      'customerFeeRate': customerFeeRate,
      'taxRate': taxRate,
      'currency': currency,
      'showSaleProductType': showSaleProductType,
      'showSaleProductSubtype': showSaleProductSubtype,
      'messageIncludeQuantity': messageIncludeQuantity,
      'messageIncludeUnitPrice': messageIncludeUnitPrice,
      'messageMaxLength': messageMaxLength,
      'messageTemplate': messageTemplate,
      'messageSmsMaxLength': messageSmsMaxLength,
      'messageSmsTemplate': messageSmsTemplate,
      'themePreset': themePreset,
      'accentColorValue': accentColorValue,
      'pdfTemplate': pdfTemplate,
      'showReportReferences': showReportReferences,
      'companyName': companyName,
      'companySubtitle': companySubtitle,
      'companyPhone': companyPhone,
      'companyAddress': companyAddress,
      'companyEmail': companyEmail,
      'companyTaxNumber': companyTaxNumber,
      'companyLogoBase64': companyLogoBase64,
      'terms': jsonEncode(terms),
    };
    for (final entry in settings.entries) {
      await enqueue('settings', entry.key, {'value': '${entry.value}'});
    }
  }

  Future<void> enqueueFullSyncSnapshotForRuntime(
    DatabaseExecutor tx, {
    Map<String, Set<String>>? onlyEntityKeys,
  }) => _enqueueFullSyncSnapshot(tx, onlyEntityKeys: onlyEntityKeys);

  Future<void> _commitIncremental({
    Iterable<SaleRecord> newSales = const [],
    Iterable<PaymentRecord> newPayments = const [],
    Iterable<AccountMovement> newMovements = const [],
    Iterable<CashMovement> newCashMovements = const [],
    Iterable<SellerSettlement> newSettlements = const [],
    Iterable<LedgerEntry> newLedgerEntries = const [],
    Iterable<DailyTaxRecord> newDailyTaxes = const [],
    bool notifySales = false,
    bool notifyPayments = false,
  }) async {
    final salesRows = newSales.toList();
    final paymentRows = newPayments.toList();
    final movementRows = newMovements.toList();
    final cashRows = newCashMovements.toList();
    final settlementRows = newSettlements.toList();
    final ledgerRows = newLedgerEntries.toList();
    final dailyTaxRows = newDailyTaxes.toList();
    if (salesRows.isEmpty &&
        paymentRows.isEmpty &&
        movementRows.isEmpty &&
        cashRows.isEmpty &&
        settlementRows.isEmpty &&
        ledgerRows.isEmpty &&
        dailyTaxRows.isEmpty) {
      return;
    }
    await SqliteStore.instance.runTransaction((tx) async {
      for (final sale in salesRows) {
        await tx.insert(
            'sales',
            {
              'id': sale.id,
              'seller_id': sale.sellerId,
              'customer_id': sale.customerId,
              'product_type': sale.productType,
              'product_subtype': sale.productSubtype,
              'quantity': sale.quantity,
              'unit_price': sale.unitPrice,
              'gross': sale.gross,
              'seller_fee': sale.fees,
              'customer_fee': sale.customerFee,
              'taxes': sale.taxes,
              'net': sale.net,
              'paid': sale.paid,
              'customer_total': sale.customerTotal,
              'delivered_to_seller': sale.deliveredToSeller,
              'returned_quantity': sale.returnedQuantity,
              'voided': sale.voided ? 1 : 0,
              'created_at': sale.createdAt.toIso8601String(),
            },
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
      for (final tax in dailyTaxRows) {
        await tx.insert(
            'daily_taxes',
            {
              'id': tax.id,
              'amount': tax.amount,
              'description': tax.description,
              'cash_box_id': tax.cashBoxId,
              'purchase_offset': tax.purchaseOffset,
              'paid_amount': tax.paidAmount,
              'created_at': tax.createdAt.toIso8601String(),
            },
            conflictAlgorithm: ConflictAlgorithm.abort);
      }
      for (final payment in paymentRows) {
        await tx.insert(
            'payments',
            {
              'id': payment.id,
              'sale_id': payment.saleId,
              'amount': payment.amount,
              'method': payment.method,
              'created_at': payment.createdAt.toIso8601String(),
            },
            conflictAlgorithm: ConflictAlgorithm.abort);
      }
      for (final movement in movementRows) {
        await tx.insert(
            'account_movements',
            {
              'id': movement.id,
              'from_party_id': movement.fromPartyId,
              'to_party_id': movement.toPartyId,
              'amount': movement.amount,
              'kind': movement.kind,
              'description': movement.description,
              'created_at': movement.createdAt.toIso8601String(),
            },
            conflictAlgorithm: ConflictAlgorithm.abort);
      }
      for (final movement in cashRows) {
        await tx.insert(
            'cash_movements',
            {
              'id': movement.id,
              'cash_box_id': movement.cashBoxId,
              'type': movement.type,
              'kind': movement.kind,
              'amount': movement.amount,
              'party_id': movement.partyId,
              'reference': movement.reference,
              'description': movement.description,
              'created_at': movement.createdAt.toIso8601String(),
            },
            conflictAlgorithm: ConflictAlgorithm.abort);
      }
      for (final settlement in settlementRows) {
        await tx.insert(
            'seller_settlements',
            {
              'id': settlement.id,
              'seller_id': settlement.sellerId,
              'amount': settlement.amount,
              'cash_box_id': settlement.cashBoxId,
              'reference': settlement.reference,
              'description': settlement.description,
              'kind': settlement.kind,
              'created_at': settlement.createdAt.toIso8601String(),
            },
            conflictAlgorithm: ConflictAlgorithm.abort);
      }
      for (final entry in ledgerRows) {
        await tx.insert(
            'ledger_entries',
            {
              'id': entry.id,
              'account_id': entry.accountId,
              'account_type': entry.accountType,
              'reference': entry.reference,
              'description': entry.description,
              'debit': entry.debit,
              'credit': entry.credit,
              'journal_id': entry.journalId,
              'created_at': entry.createdAt.toIso8601String(),
            },
            conflictAlgorithm: ConflictAlgorithm.abort);
      }
      await _enqueueSyncEvents(
        tx,
        salesRows: salesRows,
        paymentRows: paymentRows,
        movementRows: movementRows,
        cashRows: cashRows,
        settlementRows: settlementRows,
        ledgerRows: ledgerRows,
        dailyTaxRows: dailyTaxRows,
      );
    });
    // الحفظ المرحلي يكتب الجداول التشغيلية أولًا للأداء، لكن يجب تحديث
    // مستندات التوافق والدفتر أيضًا حتى تبقى البيانات بعد إعادة تشغيل التطبيق.
    await _save();
    await LedgerStore.instance.persist();
    // _enqueueSyncEvents already queued only changed entities in the transaction.
    // Do not rebuild and enqueue the entire tenant snapshot after this commit.
    await SyncHooks.notifyOutboxChanged();
    ReportCacheRevision.invalidate();
    if (notifySales) SalesUpdateHub.instance.emit();
    if (notifyPayments) PaymentUpdateHub.instance.emit();
  }

  Future<void> _commit() async {
    ReportCacheRevision.invalidate();
    await _save();
    await LedgerStore.instance.persist();
    await SyncHooks.notifyCommit();
    notifyListeners();
    LedgerStore.instance.notifyListeners();
    AppUpdateHub.instance.emit();
  }
}

class AppUpdateHub extends ChangeNotifier {
  AppUpdateHub._();
  static final instance = AppUpdateHub._();
  void emit() => notifyListeners();
}

/// إشعار ضيق النطاق لتحديث الشاشات التي تعرض أسماء الأطراف المشتقة من المعرّف.
class PartyUpdateHub extends ChangeNotifier {
  PartyUpdateHub._();
  static final instance = PartyUpdateHub._();
  void emit() => notifyListeners();
}

class SalesUpdateHub extends ChangeNotifier {
  SalesUpdateHub._();
  static final instance = SalesUpdateHub._();
  void emit() => notifyListeners();
}

class PaymentUpdateHub extends ChangeNotifier {
  PaymentUpdateHub._();
  static final instance = PaymentUpdateHub._();
  void emit() => notifyListeners();
}

class AppStoreScope extends InheritedNotifier<AppUpdateHub> {
  AppStoreScope({super.key, required AppStore store, required super.child})
      : super(notifier: AppUpdateHub.instance);
  static AppStore of(BuildContext context) {
    context.dependOnInheritedWidgetOfExactType<AppStoreScope>();
    return AppStore.instance;
  }
}

List<Map<String, dynamic>> _decodeJsonList(String raw, String key) {
  final decoded = jsonDecode(raw);
  if (decoded is! List) {
    throw FormatException('المستند $key ليس قائمة JSON');
  }
  return decoded
      .whereType<Map>()
      .map((item) => Map<String, dynamic>.from(item))
      .toList(growable: false);
}
