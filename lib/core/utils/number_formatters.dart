/// تنسيق القيم المعروضة دون منازل عشرية.
///
/// التقريب هنا إلى الأسفل كما طلب المستخدم، وليس تقريبًا رياضيًا إلى الأقرب.
String formatWholeDown(num value) => value.floor().toString();

/// تنسيق مبلغ مع العملة دون منازل عشرية.
String formatMoneyWholeDown(num value, String currency) =>
    '${formatWholeDown(value)} $currency';

/// يصف اتجاه الرصيد صراحة بدل الاعتماد على إشارة الرقم.
String balanceDirection(num value,
    {String positiveLabel = 'عليه', String negativeLabel = 'له'}) {
  if (value.abs() <= 0.005) return 'متوازن';
  return value > 0 ? positiveLabel : negativeLabel;
}

/// يعرض مبلغ الرصيد مع اتجاهه وقيمته المطلقة دون إشارة موجبة أو سالبة.
String formatBalanceWithDirection(num value,
    {String positiveLabel = 'عليه',
    String negativeLabel = 'له',
    String currency = ''}) {
  final suffix = currency.trim().isEmpty ? '' : ' $currency';
  return '${balanceDirection(value, positiveLabel: positiveLabel, negativeLabel: negativeLabel)} ${formatWholeDown(value.abs())}$suffix';
}
