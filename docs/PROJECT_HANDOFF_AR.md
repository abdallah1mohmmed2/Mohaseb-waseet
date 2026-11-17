# وثيقة تسليم مشروع محاسب وسيط

**تاريخ التسليم:** 2026-10-08  
**نوع التسليم:** Flutter Android + Firebase Firestore + SQLite محلية  
**المشروع:** `market-accounting-release`

## 1. محتويات الحزمة

تحتوي هذه الحزمة على:

- الكود المصدري الكامل لتطبيق Flutter.
- إعدادات Android وFirebase اللازمة لبناء التطبيق.
- ملف قواعد Firestore المنشور.
- مخطط قاعدة SQLite المحلية والجداول العلائقية.
- وثيقة بنية التطبيق والمزامنة والصلاحيات.
- ملف مثال لإعداد مفاتيح التوقيع دون القيم السرية.

لا تحتوي الحزمة على:

- ملف `android/key.properties` الحقيقي.
- ملف keystore أو المفتاح الخاص بالتوقيع.
- رموز Firebase CLI أو رموز Google OAuth.
- نسخة خام من بيانات العملاء والإنتاج.

> ملف `google-services.json` وFirebase API key الموجودان في تطبيق Android إعدادان مخصصان لتطبيق العميل، وليسا بديلًا عن مفاتيح الخادم أو مفاتيح التوقيع.

## 2. هوية Firebase

| العنصر | القيمة |
|---|---|
| Firebase Project ID | `market-accounting-release` |
| Firestore Database | `default` |
| Android package | `com.marketaccounting.market_accounting` |
| Firebase Android App ID | `1:680905789102:android:7c90a9fb5a734d45fba73f` |
| حساب المدير العام | `abdallah1mohmmed@gmail.com` |
| منطقة قاعدة البيانات | حسب إعداد مشروع Firebase الحالي |

## 3. بنية Firestore

الجذر الرئيسي لبيانات المؤسسة:

```text
/tenants/{tenantId}
```

عضوية المستخدم:

```text
/tenants/{tenantId}/members/{uid}
```

ملف الربط المركزي للمستخدم:

```text
/users/{uid}
```

التحكم في تفعيل المؤسسة:

```text
/tenants/{tenantId}/settings/app_control
```

مجموعات بيانات التطبيق المتزامنة:

```text
/tenants/{tenantId}/parties/{id}
/tenants/{tenantId}/sales/{id}
/tenants/{tenantId}/payments/{id}
/tenants/{tenantId}/inventory/{id}
/tenants/{tenantId}/daily_taxes/{id}
/tenants/{tenantId}/cash_boxes/{id}
/tenants/{tenantId}/cash_movements/{id}
/tenants/{tenantId}/account_movements/{id}
/tenants/{tenantId}/seller_settlements/{id}
/tenants/{tenantId}/ledger_entries/{id}
/tenants/{tenantId}/settings/{id}
```

مجموعات النظام:

```text
/tenants/{tenantId}/notifications/{notificationId}
/system_admins/{uid}
```

## 4. قواعد الصلاحيات

القواعد الحالية تطبق الآتي:

1. المدير العام الوحيد هو الحساب:
   `abdallah1mohmmed@gmail.com`.
2. المستخدم العادي يجب أن يملك ملفًا في `/users/{uid}` يحتوي على `tenantId`.
3. يجب أن تتطابق عضوية المستخدم المباشرة مع UID الحالي.
4. المستخدم العادي لا يستطيع إنشاء أو تعديل المؤسسات أو العضويات أو المستخدمين المركزيين.
5. المحاسب يستطيع قراءة وكتابة بيانات مؤسسته.
6. المدير العام يستطيع إدارة جميع المؤسسات.
7. مستند `app_control` محمي بقاعدة مستقلة.
8. الإشعارات للمستخدم العادي مقيدة بـ `recipientUid`.

ملف القواعد المصدر:

```text
firestore.rules
```

تم نشر آخر نسخة إلى مشروع Firebase بنجاح في 2026-10-08.

## 5. قاعدة SQLite المحلية

يستخدم التطبيق SQLite محلية بإصدار مخطط حالي:

```text
relationalVersion = 8
```

أهم الجداول:

```text
parties
party_roles
cash_boxes
sales
inventory
payments
daily_taxes
account_movements
cash_movements
seller_settlements
ledger_entries
expense_accounts
expenses
settlements
users
audit_logs
sync_queue
sync_outbox
sync_state
tenant_profile
fiscal_years
opening_balances
fiscal_archives
daily_closings
app_settings
documents
```

قاعدة البيانات المحلية هي مصدر العمل السريع دون اتصال، ثم تُنسخ التغييرات إلى Firestore من خلال `sync_outbox`.

## 6. دورة المزامنة

عند تشغيل المؤسسة:

1. يتم إنهاء دورة المزامنة السابقة.
2. يتم استرداد عناصر `processing` القديمة.
3. يتم رفع العمليات المحلية المعلقة قبل السحب السحابي.
4. يتم سحب البيانات السحابية للمجموعات المتزامنة.
5. يتم استيرادها إلى SQLite داخل معاملة.
6. يتم إنشاء لقطة رفع محلية للمزامنة.
7. تبدأ المراقبة عند عودة الاتصال.

حالات عنصر المزامنة:

```text
pending
processing
failed
synced
conflict
```

الحذف يُرسل كعنصر مستقل بالعملية:

```text
operation = delete
deleted = true
```

ولا يعتمد على اختفاء المستند المحلي فقط.

## 7. العمليات المحاسبية الرئيسية

### البيع

```text
gross = quantity × unitPrice
sellerFee = gross × sellerFeeRate / 100
customerFee = manualCustomerFee أو gross × customerFeeRate / 100
taxes = gross × taxRate / 100
sellerNet = gross - sellerFee
customerTotal = gross + customerFee + taxes
```

### الإلغاء

الإلغاء لا يحذف الأثر المحاسبي؛ بل ينشئ قيدًا عكسيًا مستقلًا يشمل:

- العميل.
- صافي مستحق البائع.
- عمولة البائع.
- عمولة العميل.
- الضريبة.
- رد دفعة العميل إن وجدت.
- استرداد المسلمات للبائع إن وجدت.

### الإرجاع الجزئي

ينشئ قيدًا عكسيًا مستقلًا بنسبة:

```text
quantityReturned / quantityOriginal
```

## 8. Android والتوقيع

تم تحويل النشاط الرئيسي إلى:

```kotlin
FlutterFragmentActivity
```

لدعم `local_auth` والبصمة الحيوية.

بصمة SHA-1 لمفتاح الإصدار:

```text
AA:64:96:F7:4C:CE:50:23:5D:94:1D:83:0E:72:13:00:91:3A:A8:0D
```

تم التحقق من APK باستخدام:

```text
APK Signature Scheme v2: true
```

ملف إعداد التوقيع الحقيقي مستبعد من الحزمة لأسباب أمنية. استخدم الملف:

```text
android/key.properties.example
```

ثم أنشئ `android/key.properties` محليًا بالقيم الحقيقية.

## 9. بناء المشروع

المتطلبات:

- Flutter SDK مستقر.
- Android SDK.
- JDK 17.
- ملف `android/key.properties`.

الأوامر:

```bash
flutter pub get
flutter analyze
flutter build apk --release
```

نشر قواعد Firestore:

```bash
firebase login
firebase deploy --only firestore:rules --project market-accounting-release
```

## 10. ملاحظات الاختبارات

نجح بناء APK Release، لكن مجموعة الاختبارات الكاملة تحتوي على اختبارات قديمة أو بيئية تحتاج تنظيفًا لاحقًا:

- اختبارات تشير إلى دوال تقارير غير موجودة.
- اختبارات تشير إلى ملفات fixtures غير مرفقة.
- اختبارات SQLite تحتاج `libsqlite3.so` في بيئة Linux.
- اختبارات Flutter التي تحتاج تنفيذًا أصليًا لـ `path_provider`.
- اختلاف قديم في تنسيق `1250` مقابل `1250.00`.

هذه المشاكل لا تمنع بناء أو تثبيت APK Release.

## 11. ملفات مهمة

| الملف | الوظيفة |
|---|---|
| `lib/` | كود Flutter الرئيسي |
| `android/` | مشروع Android |
| `firestore.rules` | قواعد Firestore |
| `firebase.json` | إعداد نشر Firebase |
| `.firebaserc` | مشروع Firebase الافتراضي |
| `lib/core/sync/` | المزامنة والسحب والرفع |
| `lib/core/storage/sqlite_store.dart` | مخطط SQLite والاستيراد |
| `lib/core/ledger/ledger_store.dart` | دفتر الأستاذ والقيود |
| `lib/core/store/app_store.dart` | العمليات والبيانات الرئيسية |
| `test/` | اختبارات المشروع |

## 12. ملاحظة البيانات الحالية

هذه الحزمة تسلم **المخطط والقواعد والكود**، ولا تتضمن تصديرًا خامًا لبيانات Firestore الإنتاجية أو SQLite الخاصة بالمستخدمين. بيانات الإنتاج تبقى داخل مشروع Firebase الحالي ولا يتم نسخها إلى أرشيف المصدر تلقائيًا.
