# الخطة الفنية لتقرير الإقفال اليومي

## 1. تعريف التقرير

تقرير الإقفال اليومي ليس مجرد تقرير مبيعات؛ بل هو **لقطة محاسبية معتمدة ليوم محدد** تجمع كل الحركات التي حدثت خلال الفترة، ثم تتحقق من سلامة الأرصدة قبل اعتماد اليوم.

يجب أن يجيب التقرير عن الأسئلة التالية:

| المجال | ما يجب أن يظهر |
|---|---|
| المبيعات | عدد العمليات، الكميات، الأنواع، الإجمالي، الصلحات والضرائب |
| العملاء | إجمالي المبيعات الآجلة، المقبوضات، الرصيد المتبقي |
| الرعاويون | صافي الاستحقاق، ما تم تسليمه، المتبقي |
| الصناديق | الرصيد الافتتاحي، المقبوضات، المصروفات، التسويات، التحويلات، الرصيد الختامي |
| الضرائب | الضريبة المسجلة، مشتريات صاحب الضريبة، المخصوم، الصافي المدفوع |
| المصروفات | المصروف حسب التصنيف ومصدر الدفع |
| القيود | إجمالي المدين، إجمالي الدائن، والفرق المحاسبي |
| الاعتماد | حالة اليوم: مفتوح، مقفل، أو معاد فتحه |

يجب تحديد اليوم باستخدام فترة نصف مفتوحة: `created_at >= startOfDay` و`created_at < startOfNextDay`. هذه الطريقة تمنع فقدان عمليات منتصف الليل أو تكرارها عند استخدام أجزاء من الوقت.

## 2. عدم الاعتماد على تقرير مجمع واحد

ينبغي أن يكون مصدر الإقفال هو الجداول العلائقية، لا نتائج الواجهات أو ملفات JSON. تستخدم الواجهة ViewModel واحدًا اسمه مثلًا `DailyClosingSnapshot`، لكنه يُبنى من استعلامات SQLite متخصصة.

```dart
class DailyClosingSnapshot {
  const DailyClosingSnapshot({
    required this.date,
    required this.sales,
    required this.cashBoxes,
    required this.taxes,
    required this.expenses,
    required this.ledgerDebit,
    required this.ledgerCredit,
    required this.integrity,
  });

  final DateTime date;
  final DailySalesSummary sales;
  final List<CashBoxClosing> cashBoxes;
  final DailyTaxSummary taxes;
  final DailyExpenseSummary expenses;
  final double ledgerDebit;
  final double ledgerCredit;
  final ClosingIntegrity integrity;
}
```

## 3. تصميم سجل الإقفال

يُنصح بإضافة جدول مستقل للإقفال حتى لا يكون التقرير قابلًا للتغيير بصمت بعد اعتماده.

```sql
CREATE TABLE IF NOT EXISTS daily_closings (
  id TEXT PRIMARY KEY,
  closing_date TEXT NOT NULL UNIQUE,
  status TEXT NOT NULL CHECK(status IN ('open', 'closed', 'reopened')),
  sales_count INTEGER NOT NULL DEFAULT 0,
  sales_total REAL NOT NULL DEFAULT 0,
  ledger_debit REAL NOT NULL DEFAULT 0,
  ledger_credit REAL NOT NULL DEFAULT 0,
  cash_total_opening REAL NOT NULL DEFAULT 0,
  cash_total_closing REAL NOT NULL DEFAULT 0,
  integrity_hash TEXT NOT NULL,
  closed_by TEXT,
  closed_at TEXT,
  reopened_by TEXT,
  reopened_at TEXT,
  note TEXT NOT NULL DEFAULT ''
);

CREATE INDEX IF NOT EXISTS idx_daily_closings_date
ON daily_closings(closing_date);
```

لا تُحذف الحركات عند الإقفال. الإقفال يغيّر حالة اليوم فقط ويخزن ملخصًا وتوقيعًا رقميًا للبيانات. أي تعديل بعد الإقفال يجب أن يمر عبر عملية **إعادة فتح موثقة**، مع تسجيل المستخدم والسبب والوقت.

## 4. قاعدة الأمان الأساسية

يجب تنفيذ فحص الإقفال وإنشاء سجل الإقفال داخل Transaction واحدة:

```dart
Future<DailyClosingResult> closeDay(DateTime day, String userId) async {
  final range = DayRange.from(day);
  return SqliteStore.instance.transaction((tx) async {
    final existing = await tx.query(
      'daily_closings',
      where: 'closing_date = ?',
      whereArgs: [range.dateKey],
      limit: 1,
    );

    if (existing.isNotEmpty && existing.first['status'] == 'closed') {
      throw StateError('هذا اليوم مقفل مسبقًا');
    }

    final snapshot = await _loadClosingSnapshot(tx, range);
    final integrity = _validateClosing(snapshot);
    if (!integrity.isValid) {
      throw StateError(integrity.message);
    }

    final hash = _hashSnapshot(snapshot);
    await tx.insert(
      'daily_closings',
      {
        'id': 'closing-${range.dateKey}',
        'closing_date': range.dateKey,
        'status': 'closed',
        'sales_count': snapshot.sales.count,
        'sales_total': snapshot.sales.total,
        'ledger_debit': snapshot.ledgerDebit,
        'ledger_credit': snapshot.ledgerCredit,
        'cash_total_opening': snapshot.cashOpening,
        'cash_total_closing': snapshot.cashClosing,
        'integrity_hash': hash,
        'closed_by': userId,
        'closed_at': DateTime.now().toUtc().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );

    return DailyClosingResult.success(snapshot);
  });
}
```

لا ينبغي تنفيذ `clear` أو تعديل المبيعات أو الدفعات كجزء من الإقفال. الإقفال عملية اعتماد فقط، وليس حذفًا أو ترحيلًا تدميريًا.

## 5. حساب مكونات التقرير

### المبيعات

```sql
SELECT
  COUNT(*) AS operation_count,
  COALESCE(SUM(gross), 0) AS gross_total,
  COALESCE(SUM(seller_fee), 0) AS seller_fee_total,
  COALESCE(SUM(customer_fee), 0) AS customer_fee_total,
  COALESCE(SUM(taxes), 0) AS tax_total,
  COALESCE(SUM(net), 0) AS net_total,
  COALESCE(SUM(quantity), 0) AS quantity_total
FROM sales
WHERE created_at >= ?
  AND created_at < ?
  AND voided = 0;
```

### تجميع المبيعات حسب النوع

```sql
SELECT
  product_type,
  product_subtype,
  COUNT(*) AS operation_count,
  COALESCE(SUM(quantity), 0) AS quantity_total,
  COALESCE(SUM(gross), 0) AS gross_total,
  COALESCE(SUM(net), 0) AS net_total
FROM sales
WHERE created_at >= ?
  AND created_at < ?
  AND voided = 0
GROUP BY product_type, product_subtype
ORDER BY product_type, product_subtype;
```

### حركة الصناديق

```sql
SELECT
  cash_box_id,
  COALESCE(SUM(CASE WHEN type IN ('قبض', 'receive', 'sale_payment')
                    THEN amount ELSE 0 END), 0) AS received,
  COALESCE(SUM(CASE WHEN type IN ('صرف', 'pay', 'expense', 'settlement')
                    THEN amount ELSE 0 END), 0) AS paid,
  COALESCE(SUM(CASE WHEN type IN ('تحويل وارد', 'transfer_in')
                    THEN amount ELSE 0 END), 0) AS transfer_in,
  COALESCE(SUM(CASE WHEN type IN ('تحويل صادر', 'transfer_out')
                    THEN amount ELSE 0 END), 0) AS transfer_out
FROM cash_movements
WHERE created_at >= ?
  AND created_at < ?
GROUP BY cash_box_id;
```

الرصيد الختامي لكل صندوق يجب أن يحسب من الحركات والرصيد الافتتاحي، لا من قيمة محفوظة في الواجهة:

```text
الرصيد الختامي = الرصيد الافتتاحي
              + المقبوضات
              - المدفوعات
              + التحويلات الواردة
              - التحويلات الصادرة
```

### الضرائب والمصروفات

يجب إبقاء الضرائب منفصلة عن دخل المصلح والمصروفات، ثم عرضها في قسم مستقل داخل الإقفال:

```sql
SELECT
  COALESCE(SUM(amount), 0) AS tax_total,
  COALESCE(SUM(purchase_offset), 0) AS purchase_offset_total,
  COALESCE(SUM(paid_amount), 0) AS paid_total
FROM daily_taxes
WHERE created_at >= ?
  AND created_at < ?;
```

```sql
SELECT
  category,
  source_type,
  source_id,
  COUNT(*) AS operation_count,
  COALESCE(SUM(amount), 0) AS total
FROM expenses
WHERE created_at >= ?
  AND created_at < ?
GROUP BY category, source_type, source_id;
```

### التوازن المحاسبي

```sql
SELECT
  COALESCE(SUM(debit), 0) AS debit_total,
  COALESCE(SUM(credit), 0) AS credit_total,
  COALESCE(SUM(debit), 0) - COALESCE(SUM(credit), 0) AS difference
FROM ledger_entries
WHERE created_at >= ?
  AND created_at < ?;
```

لا يُعتمد اليوم إذا تجاوز الفرق حد التقريب المسموح، مثل `0.01` من العملة. يجب أيضًا فحص القيود التي يكون فيها المدين والدائن كلاهما صفرًا أو يكون أحدهما سالبًا بطريقة غير مسموحة.

## 6. الأداء مع SQLite

للحفاظ على السرعة عند وجود 10,000 إلى 50,000 عملية، يجب تنفيذ التجميع داخل SQLite بدل تحميل كل العمليات إلى Dart.

أضف المؤشرات التالية إذا لم تكن موجودة:

```sql
CREATE INDEX IF NOT EXISTS idx_sales_created_voided
ON sales(created_at, voided);

CREATE INDEX IF NOT EXISTS idx_payments_created
ON payments(created_at);

CREATE INDEX IF NOT EXISTS idx_cash_movements_created_box
ON cash_movements(created_at, cash_box_id);

CREATE INDEX IF NOT EXISTS idx_taxes_created
ON daily_taxes(created_at);

CREATE INDEX IF NOT EXISTS idx_ledger_created
ON ledger_entries(created_at);

CREATE INDEX IF NOT EXISTS idx_expenses_created
ON expenses(created_at);
```

يجب تنفيذ استعلامات الإقفال في Repository واحد وباتصال SQLite واحد، ثم إعادة نموذج صغير للواجهة. لا ترسل آلاف الصفوف إلى Widgets إذا كان المطلوب هو إجماليات؛ أرسل فقط تفاصيل البطاقات المطلوبة.

```dart
Future<DailyClosingSnapshot> loadClosingSnapshot(
  DatabaseExecutor db,
  DayRange range,
) async {
  final results = await Future.wait([
    _salesSummary(db, range),
    _salesByProduct(db, range),
    _cashBoxSummary(db, range),
    _taxSummary(db, range),
    _expenseSummary(db, range),
    _ledgerBalance(db, range),
  ]);
  return DailyClosingSnapshot.fromResults(range.date, results);
}
```

إذا كان فك JSON أو تحويل نماذج مطلوبًا، نفذه في Isolate. أما استعلامات SQLite التجميعية فالأفضل أن تبقى داخل SQLite مع `Future` وIndexes، لأن نقل قاعدة البيانات كاملة إلى Isolate قد يكون أبطأ وأكثر استهلاكًا للذاكرة.

## 7. منع التكرار والتعديل بعد الإقفال

يجب منع تسجيل عملية مالية جديدة في يوم مقفل إلا إذا أعاد المستخدم فتح اليوم بصلاحية مناسبة. هذا الفحص يجب أن يكون في Repository أو طبقة Ledger، وليس في الواجهة فقط:

```dart
Future<void> assertDayIsOpen(
  DatabaseExecutor db,
  String dateKey,
) async {
  final rows = await db.query(
    'daily_closings',
    columns: ['status'],
    where: 'closing_date = ?',
    whereArgs: [dateKey],
    limit: 1,
  );
  if (rows.isNotEmpty && rows.first['status'] == 'closed') {
    throw StateError('لا يمكن تعديل يوم مقفل قبل إعادة فتحه');
  }
}
```

لا يكفي تعطيل الزر في الواجهة، لأن أي شاشة أخرى أو عملية استيراد قد تتجاوز ذلك. يجب تطبيق الحماية داخل كل عمليات إنشاء أو تعديل أو حذف الحركة.

## 8. واجهة التقرير

ينبغي أن يحتوي التقرير على رأس بطاقة واضح:

| الحقل | القيمة |
|---|---|
| التاريخ | اليوم المقفل |
| الحالة | مفتوح أو مقفل أو معاد فتحه |
| المستخدم | منفذ الإقفال |
| وقت الإقفال | بالتوقيت المحلي |
| رقم التقرير | اختياري ويمكن إخفاؤه |

ثم تظهر بطاقات منفصلة للمبيعات، الأنواع، الصناديق، الضرائب، المصروفات، التسويات، والرقابة المحاسبية. يجب أن يكون زر **اعتماد الإقفال** منفصلًا عن زر المعاينة والطباعة.

أثناء تحميل التقرير استخدم حالة `loading` و`error` و`data`، ولا تستدعِ بناء PDF داخل `build`. يجب إنشاء PDF بعد اكتمال `DailyClosingSnapshot` وفي Future منفصل مع عرض مؤشر تحميل.

## 9. PDF والتصدير

يُفضل أن يستخدم تقرير الإقفال نفس محرك `ReportExportService` الموحد الموجود لديك، مع قالب جديد باسم `dailyClosing`. يجب تمرير الأرقام النهائية إلى قالب PDF بدل إعادة حسابها أثناء الرسم.

يجب الحفاظ على:

- معالجة RTL وBidi للنصوص العربية.
- خط Noto Sans أو fallback مناسب.
- إجمالي عام واضح في أسفل كل قسم.
- فصل الضرائب عن الدخل والمصروفات.
- إظهار أو إخفاء رقم المرجع حسب إعداد المستخدم.
- اسم الصندوق لكل قبض أو صرف عند عرض التفاصيل.
- قيمة `integrity_hash` وحالة الإقفال في البيانات الداخلية، مع إمكانية إخفائها من PDF.

## 10. إعادة الفتح والتدقيق

إعادة فتح اليوم يجب أن تكون عملية مستقلة:

```sql
UPDATE daily_closings
SET status = 'reopened',
    reopened_by = ?,
    reopened_at = ?,
    note = ?
WHERE closing_date = ?
  AND status = 'closed';
```

ويجب إضافة سجل إلى `audit_logs` يحتوي على اليوم، المستخدم، السبب، القيمة القديمة، والقيمة الجديدة. بعد التعديل يجب إعادة إنشاء التقرير وإعادة اعتماد اليوم، مع تغيير `integrity_hash`.

## 11. الاختبارات المطلوبة

| الاختبار | معيار النجاح |
|---|---|
| يوم بلا حركات | تقرير صحيح بإجماليات صفرية ورصيد الصندوق الافتتاحي |
| يوم فيه مبيعات فقط | تطابق إجمالي المبيعات مع مجموع العمليات |
| يوم فيه قبض وصرف وتحويل | تطابق الرصيد الختامي لكل صندوق |
| يوم فيه ضريبة ومشتريات لصاحب الضريبة | ظهور الضريبة والخصم والصافي منفصلة |
| عملية ملغاة | لا تدخل في الإجماليات العادية وتظهر في تقرير الإلغاءات |
| محاولة إقفال اليوم مرتين | رفض العملية الثانية دون تغيير البيانات |
| محاولة تعديل يوم مقفل | رفضها من Repository حتى لو تجاوزت الواجهة |
| قيود غير متوازنة | منع الاعتماد وإظهار الفرق والمرجع المتسبب |
| 10,000 عملية | لا تجمد الواجهة ووقت الاستعلام مقبول |
| 50,000 عملية | اكتمال التقرير دون تحميل كل العمليات إلى الذاكرة |
| تصدير PDF وExcel | تطابق الأرقام مع شاشة التقرير والعربية غير معكوسة |
| انقطاع أثناء الإقفال | Transaction تعمل Rollback ولا يظهر إقفال جزئي |

## 12. ترتيب التنفيذ في مشروعك

الترتيب الأكثر أمانًا هو إنشاء `daily_closings` أولًا، ثم إضافة Repository للاستعلامات التجميعية، ثم دالة التحقق المحاسبي، ثم حماية عمليات الإدخال من الأيام المقفلة، وبعد ذلك إضافة شاشة التقرير، ثم قالب PDF، وأخيرًا اختبارات الضغط والتصدير.

لا يُنصح ببدء العمل من PDF؛ لأن التقرير يجب أن يعتمد على Snapshot موحد تم التحقق منه قبل عرضه أو طباعته. بهذه الطريقة تصبح شاشة التقرير وPDF وExcel والمشاركة كلها تستخدم نفس النتائج، وتقل احتمالات اختلاف الأرقام بين الوسائط.
