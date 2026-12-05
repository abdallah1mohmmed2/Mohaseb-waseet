/// محاسبة صافي دخل الوسيط: عمولات البائع والعميل ناقص الضرائب التشغيلية
/// والمصروفات. إجمالي قيمة البضاعة وضريبة المبيعات المحصلة ليست دخل الوسيط.
double calculateBrokerNetIncome({
  required double commissionIncome,
  required double operatingTaxes,
  required double expenses,
}) => commissionIncome - operatingTaxes - expenses;
