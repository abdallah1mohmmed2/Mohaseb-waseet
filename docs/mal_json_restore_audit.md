# تقرير فحص مال.json

## النتيجة العامة

الملف صالح JSON، وغلافه مطابق لتطبيق Market Accounting، والاستعادة البرمجية إلى SQLite المؤقتة نجحت.

## بيانات الملف

- الحجم: 4,187 bytes
- الترميز: UTF-8 دون BOM
- `format`: `market_accounting_local_backup`
- `version`: `1`
- `application`: `Market Accounting`
- مفاتيح `data`: 37

## تعداد البيانات

- parties: 3
- customers: 1
- sellers: 1
- sales: 1
- inventory: 0
- payments: 0
- daily_taxes: 0
- movements: 0
- cash_boxes: 1
- cash_movements: 0
- seller_settlements: 0
- ledger_entries: 4
- daily_closings: 0
- app_settings: 0

## اختبار Round-trip

```text
BACKUP_FILE_ROUNDTRIP=PASS sales=1 taxes=0 ledgerDifference=0.0
```

تم تشغيل `normalizeBackupPayload` ثم `prepareBackupDocuments` ثم `SqliteStore.importDocuments` على قاعدة SQLite مؤقتة، ولم يظهر خطأ.

## الاستنتاج

لا يوجد تلف في الملف ولا خطأ في عقد JSON ولا فشل في ترحيل SQLite لهذا الملف. إذا ظهر الخطأ على الهاتف، فالمرحلة المتبقية هي Android FilePicker/URI أو أن APK المستخدم ليس الإصدار الذي يحتوي على الإصلاح. يجب إضافة تشخيص ظاهر يعرض اسم الملف والحجم ومصدر القراءة قبل فك JSON.
