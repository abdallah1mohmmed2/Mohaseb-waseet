# وثيقة التسليم النهائية — Market Accounting

**تاريخ المراجعة:** 2026-10-07 02:04 (بتوقيت الجلسة)

## 1. محتويات التسليم

هذه الوثيقة تصف آخر نسخة مصدرية تم فحصها، وإعداد Firebase الحالي، وهيكل قاعدة البيانات، ونظام الصلاحيات، وآلية الحسابات والمزامنة، وحالة توقيع Android.

> تم استبعاد كلمات مرور التوقيع وملف المفتاح الخاص من حزمة المصدر لأسباب أمنية. ملف APK النهائي الموقّع متاح منفصلًا، ومعلومات الشهادة غير السرية موثقة أدناه.

## 2. هوية التطبيق والبناء

| العنصر | القيمة |
|---|---|
| اسم Flutter | `market_accounting` |
| الوصف | تطبيق محاسبي وإداري عربي لإدارة السوق والمبيعات والمخزون |
| إصدار التطبيق | `0.1.0+1` |
| Android applicationId | `com.marketaccounting.market_accounting` |
| compileSdk | `36` |
| Java/Kotlin target | Java/Kotlin 17 |
| منصة البناء المفحوصة | Android Release |
| Web | المشروع غير مهيأ حاليًا لمنصة Web؛ لا يوجد مجلد `web/` |

### الاعتماديات الرئيسية

- Flutter / Flutter Localizations
- Firebase Core
- Firebase Auth
- Cloud Firestore
- SQLite / sqflite للتخزين المحلي
- Riverpod وGo Router
- PDF / Excel / Printing
- Google Sign-In وGoogle APIs
- File Picker وShare Plus
- fl_chart للتقارير والرسوم

## 3. بنية المصدر

### مجلدات مهمة

```text
lib/main.dart                         نقطة تشغيل التطبيق
lib/features/auth/                    تسجيل الدخول واختيار المؤسسة
lib/features/dashboard/               لوحة التحكم والشاشات التشغيلية
lib/features/sales/                   نماذج ومحرك حسابات المبيعات
lib/core/store/                       AppStore والبيانات المحاسبية الرئيسية
lib/core/ledger/                      دفتر الأستاذ والقيود المزدوجة
lib/core/storage/                     SQLite والتخزين المحلي
lib/core/sync/                        المزامنة وTenant Context وFirestore
lib/core/reports/                     التقارير والتصدير والإغلاق اليومي
lib/core/fiscal/                      السنوات المالية والأرصدة المرحلة
lib/core/advanced/                    المصروفات والحسابات المتقدمة
assets/                               الخطوط والأصول
android/                              إعداد Android وFirebase والتوقيع
firestore.rules                       قواعد أمان Firestore النهائية
firebase.json                         ربط قاعدة default بالقواعد
.firebaserc                           مشروع Firebase الافتراضي
pubspec.yaml                           الاعتماديات وإصدار التطبيق
test/                                 اختبارات الحسابات والتقارير والنسخ
```

### التخزين المحلي

يستخدم التطبيق SQLite كمخزن علائقي أساسي، مع توافق رجعي مع بيانات JSON القديمة في Shared Preferences. توجد جداول للعمليات المحاسبية، القيود، الصناديق، الأطراف، المصروفات، الضرائب، المستخدمين، السجلات، والأرصدة الافتتاحية.

## 4. Firebase الحالي

| العنصر | القيمة |
|---|---|
| Firebase project ID | `market-accounting-release` |
| Database ID | `default` |
| Database type | Firestore Native / Enterprise |
| Database location | `me-central2` |
| Firebase project number | `680905789102` |
| Android App ID | `1:680905789102:android:7c90a9fb5a734d45fba73f` |
| Android package | `com.marketaccounting.market_accounting` |
| Firebase config | `firebase.json` و`android/app/google-services.json` |
| قواعد Firestore | `firestore.rules` منشورة على `default` |

## 5. هيكل Firestore الحالي

```text
tenants/{tenantId}
  members/{firebaseUid}
  parties/{id}
  sales/{id}
  payments/{id}
  cash_boxes/{id}
  cash_movements/{id}
  account_movements/{id}
  ledger_entries/{id}
  settings/{id}
  settings/app_control
  notifications/{id}

users/{firebaseUid}
system_admins/{firebaseUid}
```

### المؤسسات الموجودة وقت الفحص

| المؤسسة | الاسم | الحالة |
|---|---|---|
| `Market-001` | `Market` | نشطة |
| `m-2` | `الهلال` | نشطة |

### المستخدمون المربوطون وقت الفحص

| UID | البريد | المؤسسة | الدور | نشط |
|---|---|---|---|---|
| `c91MFzpyOINugdeLU4lV1A28Kse2` | `abdallah1mohmmed2@gmail.com` | `Market-001` | المدير العام | نعم |
| `WuuNGBzBUDe6WhXMUXx8Dr7M8g23` | `mohmmed1abdallah2@gmail.com` | `m-2` | `Accountant` | نعم |

تم ربط كل مستخدم قديم بملف مركزي:

```text
users/{uid}
```

ويحتوي على `tenantId` و`active` و`role` و`name` و`email`.

## 6. قواعد الأمان الحالية

المدير العام الوحيد محدد في القواعد بالبريد الموثق:

```text
abdallah1mohmmed2@gmail.com
```

### صلاحية المحاسب

المحاسب النشط المرتبط بمؤسسة واحدة يستطيع القراءة والكتابة في مجموعات التشغيل:

```text
parties
sales
payments
cash_boxes
cash_movements
account_movements
ledger_entries
settings
```

هذا يعني أن المحاسب هو المستخدم التشغيلي الرئيسي ويستطيع تنفيذ العمل المحاسبي اليومي كاملًا.

### الوظائف المحصورة بالمدير العام

- إنشاء المؤسسات.
- إنشاء أو ربط المستخدمين.
- تعديل العضويات.
- إدارة ملفات `users/{uid}` المركزية.
- إنشاء وحذف الإشعارات.
- تعديل `app_control`.
- إدارة المؤسسة نفسها.

### عزل المؤسسة

لا يسمح للمستخدم العادي بالوصول إلا إذا تحقق شرطان:

```text
users/{uid}.tenantId == tenantId
members/{uid}.active == true
```

كما أن المستخدم العادي يقرأ عضويته الذاتية فقط، ولا يستطيع قراءة عضويات الآخرين.

## 7. طريقة عمل التطبيق

```text
تسجيل الدخول Firebase Auth
        ↓
قراءة users/{uid}
        ↓
تحديد tenantId المرتبط
        ↓
قراءة tenants/{tenantId}/members/{uid}
        ↓
التحقق من active == true
        ↓
قراءة app_control
        ↓
فتح المؤسسة وبدء المزامنة
        ↓
تحميل SQLite + Firestore
        ↓
العمل المحلي ثم دفع العمليات إلى Firestore
```

المستخدم العادي لا يقرأ `system_admins` أثناء الدخول؛ التحقق من المدير العام يتم بالبريد الموثق، حتى لا تؤدي حماية `system_admins` إلى رفض دخول المحاسب.

## 8. الحسابات المحاسبية الأساسية

### البيع

```text
الإجمالي الأساسي = الكمية × سعر الوحدة
عمولة البائع = الإجمالي الأساسي × نسبة عمولة البائع ÷ 100
عمولة العميل = الإجمالي الأساسي × نسبة عمولة العميل ÷ 100
الضريبة = الإجمالي الأساسي × نسبة الضريبة ÷ 100
صافي البائع = الإجمالي الأساسي − عمولة البائع
إجمالي العميل = الإجمالي الأساسي + عمولة العميل + الضريبة
المتبقي = إجمالي العميل − المدفوع
```

القيم الافتراضية في `AppStore`:

```text
feeRate = 10%
customerFeeRate = 3%
taxRate = 0%
```

### القيد المزدوج

كل بيع ينشئ قيدًا متوازنًا:

```text
مدين: العميل بقيمة إجمالي العميل
دائن: البائع بصافي مستحقه
دائن: عمولة البائع
دائن: عمولة العميل
دائن: الضريبة
```

ويتم رفض أي قيد إذا لم يتساوَ المدين والدائن بفارق أكبر من `0.005`.

### الصناديق

```text
رصيد الصندوق = الرصيد الافتتاحي + المقبوضات − المدفوعات
```

### العملاء والبائعون

```text
رصيد العميل = المدين − الدائن
مستحق البائع = صافي المبيعات − المسلمات
```

### المصروفات والتحويلات

```text
المصروف: مدين حساب المصروف، دائن مصدر الدفع
التحويل: دائن المصدر، مدين الوجهة
```

### الضرائب اليومية

```text
صافي الضريبة = الضريبة المستحقة − مشتريات صاحب الضريبة
المتبقي = صافي الضريبة − المسلّمات
```

### الإرجاع والإلغاء

الإرجاع الجزئي يعكس نسبة الكمية المرتجعة من البيع، ويعكس قيمة البيع والعمولات والضريبة وصافي مستحق البائع. الإلغاء يعكس الرصيد المتبقي ويحظر الإرجاع في حالات معينة إذا كان هناك قبض أو مسلمات.

## 9. المزامنة

المصدر المحلي هو SQLite وذاكرة التطبيق. عند الحفظ تُنشأ عناصر Outbox، ثم يرفع `FirestoreSyncTransport` العمليات إلى:

```text
tenants/{tenantId}/{entityType}/{entityId}
```

خصائص المزامنة:

- `entityId` ثابت، لذلك إعادة الإرسال لا تنشئ نسخة ثانية.
- دفعة الرفع لا يمكن أن تحتوي أكثر من مؤسسة.
- الدفعات مقسمة إلى أجزاء من 450 مستندًا.
- يضاف `_sync.operationId` و`submittedBy` و`schemaVersion`.
- الحذف يحفظ بعلامة `deleted = true`.
- أخطاء الشبكة قابلة لإعادة المحاولة، وأخطاء الصلاحيات غير قابلة لإعادة المحاولة تلقائيًا.

## 10. حالة التوقيع

تم بناء APK Release والتحقق منه باستخدام `apksigner`.

### شهادة التوقيع

| العنصر | القيمة |
|---|---|
| Alias | `market-accounting` |
| نوع الإدخال | `PrivateKeyEntry` |
| الاسم | `Market Accounting` |
| بداية الصلاحية | 2026-09-19 |
| نهاية الصلاحية | 2054-02-04 |
| SHA-256 للشهادة | `18:4A:FB:F9:97:C2:91:F8:D6:68:8D:6E:3C:32:2D:BD:7A:A7:F7:BB:BB:DF:ED:10:27:D7:79:F1:4C:0F:CD:B2` |

### الملفات السرية المستبعدة من حزمة المصدر

```text
android/app/market-accounting-release.jks
android/key.properties
android/local.properties
```

لإعادة بناء نسخة موقعة، توضع هذه الملفات محليًا، ثم يستخدم Gradle إعداد `signingConfigs.release` الموجود في:

```text
android/app/build.gradle.kts
```

> لا تُرفع كلمات مرور التوقيع إلى Git أو تُرسل في الدردشة.

## 11. الاختبارات والتحقق

تم فحص آخر نسخة قبل التسليم عبر:

- `flutter analyze` للملفات المعدلة.
- `flutter build apk --release`.
- `apksigner verify --verbose`.
- اختبار سلامة ZIP عبر `unzip -t`.
- فحص تجميع قواعد Firestore عبر Firebase CLI.
- نشر قواعد Firestore على قاعدة `default` بنجاح.

توجد في `test/` اختبارات للحسابات، المبيعات، دفتر الأستاذ، التقارير، النسخ والاستعادة، الأداء، والتنسيق.

## 12. ملاحظات فنية حالية

1. يوجد محرك حسابات مستقل في `lib/features/sales/domain/calculation_engine.dart`، لكنه ليس المسار الذي يستدعيه البيع الفعلي حاليًا؛ المسار الفعلي في `AppStore.addSale` يستخدم `double`.
2. القيم المالية لا تمر حاليًا عبر تقريب مالي مركزي موحد؛ لذلك يجب الانتباه للفروقات العشرية الصغيرة.
3. تعديل البيع يستخدم نسبة الضريبة الحالية، وليس بالضرورة النسبة التاريخية المخزنة وقت البيع.
4. المشروع الحالي غير مهيأ لبناء Web؛ يحتاج `flutter create . --platforms web` أو إعداد Web مستقل قبل إنتاج نسخة Web.
5. حزمة المصدر لا تتضمن بيانات Firestore كاملة أو المفتاح الخاص بالتوقيع. تم توثيق الحالة والبنية فقط، لتجنب تسريب بيانات تشغيلية أو أسرار.

## 13. أوامر البناء

```bash
flutter pub get
flutter analyze
flutter build apk --release
```

وللنشر المستقل لقواعد Firestore:

```bash
firebase deploy --only firestore:rules --project market-accounting-release
```
