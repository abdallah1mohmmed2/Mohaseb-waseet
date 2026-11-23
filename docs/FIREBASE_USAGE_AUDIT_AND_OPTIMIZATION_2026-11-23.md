# تدقيق استهلاك Firebase وخطة القياس المحلي — 23 نوفمبر 2026

## 1. النطاق والضوابط

- المستودع: `abdallah1mohmmed2/Mohaseb-waseet`
- فرع العمل: `feature/dashboard-floating-quick-actions-2026-11-23`
- Commit أساس التدقيق: `fb1aa6177dbbabea79edbf23f7e9844f3385bc5e`
- PR #3: مفتوح وDraft، ولم يتم دمجه.
- لم يتم تعديل `main`، ولم يتم تغيير قواعد Firebase أو بيانات الإنتاج.
- وافق المستخدم على حفظ القياسات محلياً داخل SQLite وإظهارها للمدير العام فقط، دون إرسال سجلات القياس إلى Firebase.
- لا تُسجل هذه الوثيقة بيانات عملاء أو مبالغ أو محتوى مستندات.

## 2. الحالة السابقة والتحقق من الفرع

تم التأكد من وجود الفرع المطلوب، ومن أن PR #3 يستهدف `fix/comprehensive-accounting-audit-pr1-2026-11-23` وليس `main`.

### GitHub Actions قبل التغييرات

- التشغيل: [Run #36](https://github.com/abdallah1mohmmed2/Mohaseb-waseet/actions/runs/45213697311)
- Commit: `fb1aa6177dbbabea79edbf23f7e9844f3385bc5e`
- Workflow conclusion: `success`
- Analyze: `success`
- Full Flutter test step: `success`
- Android Debug APK build: `success`
- رفع Artifact: `success`

هذه نتيجة سابقة لمرحلة القياس، ولا تثبت نجاح أي تغييرات لاحقة. يلزم تشغيل جديد بعد التعديلات.

## 3. الملفات التي تمت مراجعتها

### المزامنة والوصول

- `lib/core/sync/firestore_sync_pull.dart`
- `lib/core/sync/firestore_sync_transport.dart`
- `lib/core/sync/sync_engine.dart`
- `lib/core/sync/sync_runtime.dart`
- `lib/core/sync/sync_coordinator.dart`
- `lib/core/sync/sync_hooks.dart`
- `lib/core/sync/tenant_access_service.dart`
- `lib/core/sync/tenant_context.dart`
- `lib/core/sync/firebase_connectivity_diagnostics.dart`
- `lib/core/sync/firestore_instance.dart`
- `lib/core/admin/admin_provisioning_service.dart`
- `lib/core/storage/sqlite_store.dart`
- `lib/core/store/app_store.dart`

### المصادقة والواجهات

- `lib/features/auth/data/firebase_auth_service.dart`
- `lib/features/auth/data/local_auth_session.dart`
- `lib/features/auth/presentation/login_page.dart`
- `lib/features/auth/presentation/session_pages.dart`
- `lib/features/auth/presentation/tenant_gate.dart`
- `lib/features/dashboard/presentation/admin_management_page.dart`
- `lib/features/dashboard/presentation/dashboard_page.dart`

تم فحص شجرة المشروع التي تضم 96 ملف Dart. عمليات Firestore المباشرة التي ظهرت في الفحص متمركزة في الملفات المحددة أعلاه، بينما عمليات SQLite المحلية في المستودعات الأخرى ليست عمليات Firestore.

## 4. جرد عمليات Firestore

| العملية | الملف | المجموعة/المسار | متى تنفذ | العدد البرمجي المتوقع | ملاحظات |
|---|---|---|---|---:|---|
| Query/Read | `tenant_gate.dart` | `tenants/{tenant}/members/{uid}` | التحقق من العضوية عند فتح المؤسسة | 1 | Server read؛ عند unavailable أو deadline قد ينتقل لمسار REST احتياطي |
| Read | `tenant_gate.dart` | `tenants/{tenant}/settings/app_control` | كل تحقق من المؤسسة | 1 | قراءة إعداد الوصول |
| Read | `tenant_access_service.dart` | `users/{uid}` | ربط المستخدم بمؤسسة عند الدخول لغير المدير العام | 1 | Server read؛ لا تنفذ إذا كان المستخدم مديراً عاماً وفق السياسة الحالية |
| Read | `tenant_access_service.dart` | `tenants/{tenant}/members/{uid}` | عند استدعاء currentRole | 1 | ليست جزءاً مؤكداً من كل دخول؛ تعتمد على المستدعي |
| Query | `tenant_access_service.dart` | `tenants/{tenant}/notifications` | فتح الإشعارات | 2 | استعلام all واستعلام recipientUid، وكل منهما limit 50؛ تُزال المكررات محلياً |
| Query/Read | `firestore_sync_pull.dart` | 19 مجموعة مؤسسية + `settings` | configureAndStart عند الدخول/استعادة الجلسة | **20** | استعلامات Server كاملة دون cursor أو pagination في المسار الحالي |
| Batch Write | `firestore_sync_transport.dart` | مجموعة الكيان داخل المؤسسة | عند وجود Outbox pending | طلب واحد لكل عنصر؛ دفعات حتى 450 | كل عنصر ينفذ batch.set؛ لا يوجد مقارنة payload مع الخادم قبل الكتابة |
| Read + Write | `admin_provisioning_service.dart` | `tenants` | إنشاء مؤسسة | 1 قراءة + 1 كتابة | فحص وجود المعرف ثم إنشاء المستند |
| Read + Batch Write | `admin_provisioning_service.dart` | `tenants`, `users`, `members` | ربط مستخدم بمؤسسة | 2 قراءة + 2 كتابة | قراءة المؤسسة والمستخدم ثم batch.set لمستند المستخدم والعضوية |
| Query | `admin_management_page.dart` | `tenants` | طلب قائمة المؤسسات عند إنشاء مستخدم | 1 | limit 100 |
| Listener | `admin_management_page.dart` | `tenants` | فتح تبويب المؤسسات | 1 listener | القراءة الأولى والتغييرات اللاحقة تعتمد على عدد المستندات والتغييرات |
| Query | `admin_management_page.dart` | `tenants` | فتح تبويب المستخدمين | 1 | limit 100؛ FutureBuilder |
| Listener | `admin_management_page.dart` | `tenants/{tenant}/members` | عرض أعضاء المؤسسة | 1 listener | القراءة الأولى والتغييرات اللاحقة تعتمد على المستندات المتغيرة |
| REST Read محتمل | `firebase_connectivity_diagnostics.dart` | مستند المؤسسة الأب | عند طلب فحص الاتصال يدوياً | 1 | HTTP GET؛ قد يرجع 403 بسبب حماية المستند الأب |
| Query/Read + REST fallback | `firebase_connectivity_diagnostics.dart` | `members/{uid}` | عند طلب فحص الاتصال يدوياً | حتى 3 محاولات SDK ثم REST عند الفشل | مسار تشخيص يدوي وليس دورة تشغيل عادية |

### ملاحظات المصادقة

- `FirebaseAuth.signInWithEmailAndPassword` و`createUserWithEmailAndPassword` و`signOut` و`authStateChanges` و`getIdToken` عمليات Firebase Authentication وليست Firestore document reads.
- لا تُضاف هذه العمليات إلى عداد قراءات Firestore.
- `SyncEngine` و`SyncOutboxRepository` ينفذان عمليات SQLite محلية؛ الاتصال السحابي الفعلي في `FirestoreSyncTransport.push`.

## 5. نتائج مراجعة السحب والرفع

### السحب

خريطة `FirestoreSyncPull._collections` تحتوي 19 مجموعة: parties, sales, payments, inventory, daily_taxes, cash_boxes, cash_movements, account_movements, seller_settlements, ledger_entries, expense_accounts, expenses, settlements, users, audit_logs, daily_closings, fiscal_years, fiscal_archives, opening_balances. ثم استعلام إضافي على settings. الإجمالي الصحيح من المصدر: 20 استعلاماً.

كل استعلام يستخدم `GetOptions(source: Source.server)` ويسترجع مستندات المجموعة كاملة. لا يوجد حالياً مؤشر تغييرات أو pagination في هذا المسار.

### إعادة تجهيز Outbox

- `SyncRuntime.configureAndStart` يربط `SyncHooks.onCommit = queueLocalSnapshot`.
- `AppStore._commit` و`_commitIncremental` يستدعيان `SyncHooks.notifyCommit()`.
- `queueLocalSnapshot` يستدعي `enqueueFullSyncSnapshotForRuntime`.
- `_enqueueFullSyncSnapshot` يمر على جميع القوائم المحلية ويجهز upsert لعناصرها، بالإضافة إلى pending deletes والإعدادات.
- `SyncOutboxRepository.enqueue` يستخدم معرفاً ثابتاً من نوع collection:id، لكن `ConflictAlgorithm.replace` يستبدل payload ويعيد status إلى pending حتى لو كان الحدث السابق synced.
- `SyncEngine.runOnce` يأخذ حتى 100 عنصر في الدورة.
- `FirestoreSyncTransport.push` يرفع كل عنصر في دفعة باستخدام `batch.set(..., merge: true)` ويضيف serverReceivedAt.

**النتيجة المؤكدة برمجياً:** كل حفظ بعد تفعيل hook يعيد تجهيز لقطة محلية كاملة إلى Outbox، ويعيد العناصر ذات المعرفات المتطابقة إلى pending. وبذلك يمكن إعادة كتابة مستندات لم تتغير عند دفع هذه العناصر. لم يتم بعد قياس عدد الكتابات الفعلية في جلسة استخدام.

### الحذف وإعادة الإرسال

- عملية Outbox المسماة delete لا تستدعي Firestore DocumentReference.delete؛ بل تضيف `deleted=true` ثم تستخدم batch.set. لذلك هي كتابة/حذف منطقي وليست عملية حذف Firestore فعلية.
- معرف المستند الثابت يقلل إنشاء مستندات مكررة عند إعادة إرسال العنصر نفسه، لكنه لا يمنع احتساب كتابة تحديث متكررة.
- توجد مخاطرة سباق تستحق اختباراً: قد يعاد استبدال Outbox item أثناء وجود نسخة قديمة منه قيد الرفع، ثم تُعلّم markSynced بالمعرف نفسه. لا يتم تعديل هذا المسار قبل اختبار مصمم لإثبات السلوك.

## 6. حماية البيانات المحلية والسحابية

السلوك الحالي في `SyncRuntime.configureAndStart` يحافظ على البيانات المحلية: إذا أعاد السحب بيانات سحابية ووجدت قاعدة محلية محمية، يتوقف بدء المزامنة الصادرة ويترك النسختين دون دمج تلقائي. يجب الحفاظ على هذا القفل وعدم تجاوزه بغرض تقليل الاستهلاك أو تفعيل المزامنة.

## 7. القياس الفعلي — الحالة عند إنشاء هذه الوثيقة

- لم يتم تركيب نظام القياس المحلي بعد.
- لا توجد أرقام baseline من جلسات تشغيل اصطناعية حتى الآن.
- لم يتم تسجيل مستندات مقروءة أو كتابات فعلية أو بايتات من SDK بعد.
- لم يتم الوصول إلى Firebase Console أو تصدير usage/billing؛ لذلك لا توجد أرقام موثقة للقراءات والكتابات المفوترة أو تكلفة نقدية.
- عدد استعلامات SDK لا يساوي تلقائياً عدد القراءات المفوترة.
- قياس bytes في التطبيق سيكون تقديراً لحجم JSON/الحمولة، وليس قياساً لشبكة النقل الفعلية.

## 8. مصادر الاستهلاك ذات الأولوية

1. **P0 مثبت برمجياً، لم يقس بعد:** إعادة تجهيز snapshot كامل عند كل commit محلي وإعادة pending للعناصر نفسها.
2. **P1 مثبت برمجياً:** السحب الكامل لعشرين استعلاماً عند تهيئة المؤسسة، مع تنزيل كل مستندات المجموعات.
3. **P2:** مستمعو إدارة المؤسسات والأعضاء، وطلبات قائمة المؤسسات.
4. **P2:** استعلاما الإشعارات عند فتحها.
5. **تشخيص يدوي:** فحص الاتصال قد يقرأ مستندات عبر SDK/REST، لذلك يجب إدخاله في القياس حتى لا يختلط بالاستهلاك التشغيلي المعتاد.

## 9. حدود ما تم إثباته

- ثبت وجود مسار إعادة تجهيز Outbox، ولم يثبت بعد عدد الكتابات الفعلية أو مقدار التكلفة الناتجة عنه.
- ثبت وجود 20 استعلاماً في السحب الكامل، ولم يثبت عدد المستندات التي تعيدها بيانات المؤسسة الفعلية.
- لم يتم اختبار عميلين أو اختبار Firebase Emulator/مشروع اختباري.
- لم يتم قياس الفوترة من Firebase Console.
- لا يجوز استنتاج سعر بالدولار قبل معرفة منطقة Firestore وخطة الفوترة والاستخدام الفعلي.

## 10. المرحلة التالية

1. إضافة سجل قياس SQLite محلي فقط، مع حجب payload وUID والبريد والمبالغ ومعرفات العملاء.
2. ربط عمليات القراءة والكتابة والحذف والاستماع وإعادة المحاولة بالمقياس، بما في ذلك مسارات الإدارة والتشخيص.
3. إضافة شاشة تشخيص محمية من داخل الصفحة وخدمة البيانات باستخدام `TenantAccessService.isSuperAdmin` الحالية، لا بمجرد إخفاء زر.
4. إضافة اختبارات وحدات تثبت عدم اتصال خدمة القياس بـFirebase وعدم تخزين محتوى المستندات.
5. تشغيل سيناريوهات اصطناعية وتسجيل baseline قبل أي تعديل على Outbox أو Pull.
6. مقارنة baseline مع Firebase Console عندما تتاح بيانات usage/billing.
7. بعد إثبات النتائج فقط، تنفيذ تحسينات P0/P1 على مراحل منفصلة مع اختبارات عدم الفقد والتكرار وتعدد الأجهزة.

## 11. سجل الإنجاز

| المرحلة | النتيجة | Commit |
|---|---|---|
| التحقق من الفرع وPR وCI | مكتمل؛ Run #36 ناجح على commit الأساس | `fb1aa6177dbbabea79edbf23f7e9844f3385bc5e` |
| مراجعة مسارات السحب والرفع وOutbox | مكتمل على مستوى المصدر | `fb1aa6177dbbabea79edbf23f7e9844f3385bc5e` |
| جرد عمليات Firestore المباشرة | جرد أولي من شجرة ملفات Dart؛ يحتاج تأكيداً اختبارياً بعد تركيب instrumentation | `fb1aa6177dbbabea79edbf23f7e9844f3385bc5e` |
| القياس المحلي وواجهة المدير العام | لم يبدأ بعد | — |
| baseline للسيناريوهات | لم يبدأ بعد | — |
| تحسين التكلفة | ممنوع قبل baseline | — |

## 12. تعليمات الاستكمال دون تكرار

- استمر على `feature/dashboard-floating-quick-actions-2026-11-23` فقط.
- لا تنشئ فرعاً جديداً، ولا تدمج PR #3، ولا تعدل main.
- ابدأ بقراءة هذه الوثيقة ثم قارن الملفات مع commit الحالي قبل أي تعديل.
- لا تغير سلوك المزامنة أو حماية البيانات المحلية قبل قياس baseline واختبارات السلامة.
- لا ترفع قواعد بيانات أو سجلات حقيقية.
- بعد كل مرحلة، حدّث هذا الملف والوثائق ذات الصلة مع commit ونتائج الاختبارات وActions.

## 13. تنفيذ البنية المحلية وربط قياس المسارات الأساسية — Commit `ba4f9b5ce0b3cc8042a121ed5f098d85430e73d7`

### المنفذ

- ترقية SQLite schema إلى الإصدار 9 وإضافة جداول محلية منفصلة: `firebase_usage_sessions` و`firebase_usage_events` و`firebase_usage_meta`.
- إضافة `FirebaseUsageMeter` دون أي import من Firebase؛ يسجل metadata وأعداداً فقط، ولا يحفظ payload أو UID أو البريد أو أسماء الأطراف أو المبالغ أو نصوص الأخطاء.
- جعل كتابة القياس best-effort ومعزولة عن مسارات العمل؛ أي خطأ في القياس لا يوقف عملية البيع أو المزامنة.
- إضافة خدمة بيانات تشترط `TenantAccessService.isSuperAdmin` قبل قراءة السجل أو تصفيره، مع تحقق مستقل في واجهة الشاشة.
- إضافة شاشة التشخيص إلى إعدادات المدير العام فقط، وتصدير JSON وتصفير محمي بتأكيد.
- إضافة اختبار SQLite محلي باستخدام قاعدة in-memory للتحقق من تسجيل العدادات دون payload، واختبار التصفير.
- ربط القياس حتى الآن بـ:
  - استعلامات Pull العشرين: لكل مجموعة عدد المستندات والبايتات التقريبية والمدة والمصدر والنجاح/الفشل.
  - دفعات Push: عدد عمليات batch.set، عدد عناصر الحذف المنطقي، حجم JSON التقريبي، المدة، وعدد محاولات Outbox السابقة.
  - قراءة ملف المستخدم والعضوية والدور.
  - قراءة app_control عند التحقق من المؤسسة.
  - مسار REST الاحتياطي لقراءة العضوية.
  - استعلاما الإشعارات وكتابة الإشعار.

### ما لم يكتمل بعد

- لم يتم بعد ربط مستمعي `AdminManagementPage` واستعلامات المؤسسات بقياس تغييرات snapshots.
- لم يتم بعد ربط قراءات وكتابات `AdminProvisioningService`.
- لم يتم بعد ربط كل طلبات `FirebaseConnectivityDiagnostics` اليدوية.
- لا تزال سيناريوهات الحسابات والتقارير والبحث والبيع والقبض والحذف بحاجة إلى تسجيل markers/نتائجها، حتى تظهر السيناريوهات ذات الصفر السحابي بوضوح.
- لم يتم بعد تشغيل Analyze أو الاختبارات أو APK على هذا commit؛ لا تعلن نجاحها حتى يظهر Actions.
- لم يتم قياس baseline حقيقي بعد، ولم يتم إجراء اختبار جهازين أو قياس Firebase Console.
- لم يتم تغيير Outbox أو Pull أو أي قواعد محاسبية/مزامنة.

### دقة القياس وحدوده

- المستندات المقروءة تمثل ما أعاده SDK في الاستعلام أو snapshot، لا تقديراً للقراءات الإضافية التي قد تسببها Security Rules أو الفوترة.
- البايتات محسوبة من JSON داخل التطبيق، ولا تمثل حجم النقل الشبكي الفعلي.
- `batch.set` لعنصر `operation=delete` يسجل كتابة مستند مع عداد حذف منطقي منفصل؛ لا يتم احتسابه كـFirestore DocumentReference.delete.
- Authentication events ليست Firestore reads.

## 14. استكمال ربط عمليات الإدارة والتشخيص اليدوي — Commit `67c19694cfd6dfb9e4444f99af8a65bf6b73287c`

تم ربط القياس المحلي أيضاً بالعمليات المباشرة المتبقية التي ظهرت في جرد المشروع:

- `AdminProvisioningService`: قراءة مستند المؤسسة والتحقق من ملف المستخدم قبل الربط، وإنشاء المؤسسة، وكتابة مستند المستخدم والعضوية في batch واحد.
- `AdminManagementPage`: استعلام قائمة المؤسسات، ومستمع tenants، ومستمع members. يسجل المستمع قراءة المستندات المتغيرة عبر `docChanges` مع فصل بداية المستمع عن تحديثاته اللاحقة.
- `FirebaseConnectivityDiagnostics`: قراءة مستند المؤسسة الأب عبر REST، محاولات قراءة العضوية عبر SDK، وREST fallback عند تعذر القراءة.
- لا يتم حفظ محتوى الرد أو payload أو UID أو البريد؛ يحسب حجم JSON مؤقتاً أو يسجل عدد المستندات فقط.
- أخطاء stream في إدارة المؤسسات تستمر بالانتشار إلى StreamBuilder بعد تسجيل metadata؛ لا يتم ابتلاعها.

### ما تبقى قبل baseline

1. إضافة علامات سيناريوهات الاستخدام التي لا تستدعي Firebase (فتح الحسابات والتقارير والبحث والعمليات المحلية) لتظهر بصفر عمليات سحابية بدلاً من غيابها عن جدول السيناريوهات.
2. إضافة اختبارات موجهة لمسارات القياس والمستمعين والدفعات.
3. تشغيل Analyze والاختبارات وAPK على أحدث commit، وإصلاح أي أخطاء قبل قياس سيناريوهات الاستخدام.
4. اختبار التطبيق على بيئة Firebase اختبارية ببيانات اصطناعية؛ لا تستخدم بيانات إنتاج حقيقية.
5. اختبار عميلين وقياس Console ما زالا غير منفذين.

**الحالة:** تم ربط مصادر عمليات Firestore المباشرة التي ظهرت في جرد ملفات Dart. لم يتم بعد إثبات baseline تشغيلي، ولا توجد أرقام فوترة من Firebase Console. لم يتم تعديل منطق Outbox أو Pull أو Security Rules.

## 15. تسجيل سيناريوهات الاستخدام وحماية الخصوصية — Commit `b51b4141cc27232fbc4e2db32126a29bea414754`

### علامات السيناريوهات المحلية

أضيفت أحداث محلية من نوع `Scenario` بعدادات Firebase صفرية، حتى لا يُفهم غياب الاستعلامات على أنه غياب السيناريو. العلامات التي تمت إضافتها:

- تشغيل دون تسجيل دخول وبدء تسجيل الدخول (مع توضيح أن Firebase Authentication ليس Firestore read).
- فتح الصفحة الرئيسية.
- فتح سجل الأطراف وفتح حساب طرف.
- البحث عن طرف والبحث داخل التقارير.
- فتح التقارير.
- فتح نموذج البيع/القبض.
- حفظ عملية بيع، تسجيل دفعة/قبض، وتعديل عملية.
- بدء المزامنة وتجهيز Outbox بعد الحفظ.
- انقطاع الاتصال وعودته أثناء الجلسة.

هذه العلامات لا تضيف أي استدعاء Firebase؛ تسجل محلياً في SQLite فقط. العمليات المحلية التي لا تتصل بـFirestore تظهر في جدول السيناريو بعدادات صفرية.

### تحسينات السلامة والخصوصية

- أصبحت كتابة الجلسة والحدث في معاملة SQLite واحدة لتقليل عمليات التخزين المحلية لكل قياس.
- تمت إضافة إنشاء جداول القياس إلى `initializeForTesting` أيضاً.
- شاشة التشخيص تعرض عدد سجلات الفشل بدلاً من جمع رقم المحاولة التراكمي بشكل قد يضخم عدد الإخفاقات.
- أزيل عرض البريد الإلكتروني وUID ومقتطف جسم REST من تقرير تشخيص الاتصال؛ تظهر حالة الجلسة ورموز الأخطاء ومسارات عامة مقنّعة فقط.
- راجعت `SqliteStore.exportBackupDocuments` و`LocalBackupService` و`GoogleDriveBackupService`: جداول `firebase_usage_*` ليست ضمن وثائق النسخ الاحتياطي المصدرة؛ لذلك تبقى سجلات القياس على الجهاز ولا تُرفع ضمن النسخ الاحتياطية المعتادة.

### اختبار القياس المحلي

أضيف اختبار اصطناعي يثبت أن علامة السيناريو المحلية تسجل `sdk_calls=0` و`query_count=0` و`documents_read=0`. كما تختبر بقية الاختبارات تسجيل العدادات دون حقول payload/UID/amount وتصفير السجل.

هذه اختبارات لمستودع القياس المحلي، وليست محاكاة لفوترة Firestore ولا اختباراً فعلياً لاتصال Firebase.

## 16. مصفوفة سيناريوهات الاستخدام وحالة التنفيذ

| السيناريو | حالة الربط في التطبيق | حالة الاختبار الفعلي |
|---|---|---|
| تشغيل دون تسجيل دخول | علامة محلية مضافة؛ لا يُحسب Auth كقراءة Firestore | لم ينفذ بعد على جهاز |
| تسجيل الدخول | علامة محلية؛ عضوية المؤسسة وusers/app_control تقاس | لم ينفذ بعد على مشروع Firebase اختباري |
| فتح الرئيسية | علامة محلية؛ Pull يقاس عند تهيئة المؤسسة | لم ينفذ بعد |
| فتح حساب طرف | علامة محلية؛ القراءة المحلية لا تضيف Firestore | لم ينفذ بعد |
| البحث عن طرف | علامة محلية؛ البحث محلي | لم ينفذ بعد |
| فتح تقرير | علامة محلية؛ قراءة SQLite محلية | لم ينفذ بعد |
| إضافة بيع | علامة عند الحفظ؛ Outbox push يقاس | لم ينفذ بعد |
| قبض/دفعة | علامة عند الحفظ؛ Outbox push يقاس | لم ينفذ بعد |
| تعديل عملية | علامة تعديل البيع مضافة؛ الرفع يقاس على مستوى الدفعة | لم ينفذ بعد |
| حذف عملية | عداد الحذف المنطقي موجود ضمن دفعة set؛ لا توجد علامة سيناريو خاصة بعد | لم ينفذ بعد |
| قطع/عودة الاتصال | علامتا انقطاع وعودة عند انتقال حالة الشبكة | لم ينفذ بعد باختبار انقطاع مصطنع |
| إعادة تشغيل التطبيق | سحب بداية الجلسة مسجل؛ علامة restart منفصلة غير مضافة | لم ينفذ بعد |
| تسجيل جهاز ثانٍ | لا يوجد جهاز اختبار ثانٍ مرتبط | لم ينفذ بعد |
| مزامنة بين جهازين | push/pull مقاسان في المصدر، لكن لا توجد تجربة عميلين | لم ينفذ بعد |

## 17. الوضع الحالي والقيود

- لم يتم تغيير منطق المزامنة أو Outbox أو Pull أو قواعد Firestore.
- لم يتم تنفيذ تحسينات التكلفة قبل baseline.
- لم يتم إجراء اختبار Firebase Emulator أو مشروع اختبار مستقل.
- لم يتم اختبار جهازين.
- لا توجد أرقام فعلية من Firebase Console أو Billing Export.
- بناء APK ونتيجة GitHub Actions للـcommit `b51b4141cc27232fbc4e2db32126a29bea414754` ما زالا بانتظار التشغيل المرتبط بأحدث commit.
- لا تعلن المهمة مكتملة حتى تنجح بوابات Analyze والاختبارات وبناء APK، ثم يتم تنفيذ سيناريوهات Firebase الفعلية على بيانات اصطناعية.

## 18. تحليل تفصيلي لمخاطر Outbox — اكتشاف مؤكد من المصدر

مراجعة إضافية لـ`sync_engine.dart` و`sync_coordinator.dart` أثبتت ما يلي:

1. `SyncOutboxRepository.enqueue` يستخدم `ConflictAlgorithm.replace` على `id` الثابت، ويكتب `attempts=0` و`status=pending` و`created_at=now` في كل استبدال.
2. `takePending` يجلب حتى 100 صف، ثم يحولها إلى `processing`.
3. `SyncEngine.runOnce` يعالج هذه الدفعة الواحدة فقط، ثم يرجع؛ لا توجد حلقة داخلية تسحب الدفعة التالية.
4. `SyncCoordinator.runNow` يستدعي `engine.runOnce` مرة واحدة ويشارك Future قيد التنفيذ عند الاستدعاء المتزامن.
5. `markSynced` يحدّث `status=synced` باستخدام `id` فقط، ولا يقارن revision أو payload hash أو updated sequence.

### خطر سباق قد يؤدي إلى فقد تعديل

إذا حدث التسلسل التالي:
- تم تحميل Outbox item بالمعرف X والحمولة القديمة إلى قائمة processing.
- أثناء رفعه، نفذت عملية حفظ جديدة `enqueue` للمعرف X نفسه، فاستبدلت الحمولة وأعادت status إلى pending.
- نجح رفع الحمولة القديمة، ثم نفذ `markSynced([X])`.

فإن `markSynced` قد يعلّم الحمولة الجديدة synced رغم أن Firestore استقبل الحمولة القديمة. هذا خطر سلامة بيانات مؤكد من تصميم التزامن الحالي، إذا تزامن الحفظ مع الرفع كما في السيناريو.

### أثر حد 100

عندما يتجاوز Outbox مئة عنصر، لا تضمن دورة `runOnce` الواحدة إفراغ الطابور. ومع إعادة تجهيز snapshot كامل قد يعاد ترتيب `created_at` وحالة العناصر. توجد إمكانية تأخير أو تجويع عناصر لاحقة إذا أعيدت الدفعات الأولى قبل أن تصل الدورة إلى بقية العناصر؛ يجب إثبات ذلك باختبار اصطناعي قبل أي تعديل.

### قرار التنفيذ

- لم يتم تعديل هذه الآليات في هذه المرحلة؛ التغيير قبل وجود baseline واختبار سباق قد يضر بسلامة المحاسبة.
- أولوية الإصلاح بعد baseline: إضافة revision/version لكل Outbox row، وجعل markSynced مشروطاً بنفس revision/hash الذي تم رفعه، ثم تصميم drain loop آمن يحافظ على ترتيب الأحداث وحدود الدفعات.
- يجب إضافة اختبار race يثبت أن تعديل payload أثناء push لا يمكن أن يوسم النسخة الجديدة synced قبل رفعها، واختبار طابور يتجاوز 100 عنصر.

## 19. تصحيح عدّ الاستعلامات وتأكيد مسار إعادة الرفع

### عدّ Pull الصحيح

خريطة `FirestoreSyncPull._collections` في المصدر تحتوي على **19 مجموعة**. ثم ينفذ الكود استعلاماً مستقلاً على `settings`. العدد الصحيح لمسار Pull الكامل هو **20 استعلاماً** (19 + settings)، وليس 21 كما ورد في التقدير الأولي.

استعلام `settings` يجلب المستندات كلها، ثم يستبعد `app_control` عند تحويل النتائج إلى بيانات محلية. الاستبعاد يحدث بعد رجوع Snapshot؛ لذلك لا يمنع قراءة المستند من الخادم. وبما أن مسار الدخول يقرأ `settings/app_control` مباشرة أيضاً، فهناك قراءة مكررة محتملة لهذا المستند إذا كان موجوداً. لم يتم تعديل الاستعلام قبل baseline.

### إعادة تجهيز اللقطة الكاملة بعد الحفظ — مسار مؤكد

تتبع المصدر يثبت التسلسل التالي:
1. `AppStore._commit` و`_commitIncremental` ينفذان `SyncHooks.notifyCommit()`.
2. `SyncRuntime` يربط `SyncHooks.onCommit` بـ`queueLocalSnapshot`.
3. `queueLocalSnapshot` يستدعي `enqueueFullSyncSnapshotForRuntime` دون مقارنة hash أو revision للحمولات.
4. `SyncOutboxRepository.enqueue` يستبدل الصف ذي المعرف نفسه ويعيده إلى `pending`.
5. `SyncEngine.runOnce` يختار الصفوف pending حتى 100 في الدورة.
6. `FirestoreSyncTransport.push` ينفذ `batch.set` لكل عنصر في الدفعة.

**الاستنتاج المؤكد من مسار التنفيذ:** عند حدوث حفظ محلي مع تفعيل المزامنة، يعاد تجهيز أحداث للّقطة الكاملة، والعناصر غير المتغيرة التي تدخل الدفعة المرسلة تُرسل أيضاً كـ`batch.set`. لا توجد مقارنة payload تمنع هذا الإرسال في المسار الذي تمت مراجعته. هذا يثبت وجود مسار لإعادة كتابة بيانات غير متغيرة، لكنه لا يحدد عدد الكتابات الفعلية في جلسة معينة؛ ذلك يتأثر بعدد العناصر وحد 100 وحالة الشبكة وتوقيت الدفعات، ويجب قياسه.

لم يتم إصلاح ذلك قبل baseline، حفاظاً على البيانات إلى حين تصميم اختبار idempotency وrevision ومعالجة سباق `markSynced`.

## 20. تحسين دقة القياس حسب المجموعة وحالات الفشل — Commit `b9c78ee240ca681fbf6f6ec55708b51909227b10`

- تم تحسين حساب الحجم التقريبي للتعامل مع `Timestamp` و`DateTime` و`GeoPoint` و`DocumentReference` و`Blob` و`FieldValue` دون حفظ أي من هذه القيم؛ المخزن هو عدد البايتات التقديري فقط.
- دفعات Outbox أصبحت تسجل الكتابات والحذف المنطقي **لكل مجموعة Firestore على حدة** بدلاً من اسم مجموعة مركب مثل `sales,payments`. يبقى عدد استدعاءات batch.commit محسوباً مرة واحدة للدفعة.
- دفعة إنشاء المستخدم تسجل مستند `users` ومستند `members` منفصلين في تفصيل المجموعات مع احتساب commit واحد.
- أصبحت محاولات الكتابة الفاشلة تسجل عدد الكتابات المطلوبة والحجم التقديري أيضاً؛ المؤشر يقيس ما طلب التطبيق إرساله، وليس ما تم تأكيد فوترة Firestore له.
- مستمعو الإدارة يستبعدون تغييرات `removed` من عداد المستندات المقروءة، ويحسبون المستندات الكاملة عند الانتقال من لقطة Cache إلى تأكيد Server.
- تم تسجيل أخطاء REST في تشخيص الاتصال، وقياس حجم الرد دون حفظ نصه. أزيل عرض مقتطف جسم REST نهائياً.
- تم ضبط عداد retry حتى لا يجمع العدد التراكمي نفسه عدة مرات عبر محاولات متتابعة، كما يسجل REST fallback في TenantGate إعادة المحاولة الثانية.
- أضيف اختبار اصطناعي لحساب حجم قيم Firestore Timestamp وDateTime.

### تحقق البناء السابق

نجح GitHub Actions رقم 46 على commit `b51b4141cc27232fbc4e2db32126a29bea414754`:
- Flutter Analyze: success.
- Flutter tests: success.
- Android Debug APK: success.
- Artifact ID: `14842255720`.
- SHA-256 لأرشيف Artifact: `ea11dc2c0c84733a6403c6bcd211d51d954af06031a6cb7885acf9179caac7c4`.

**مهم:** هذا التشغيل سبق تحسينات القياس في commit `b9c78ee240ca681fbf6f6ec55708b51909227b10`. يجب انتظار Workflow جديد على commit الأحدث قبل إعلان نجاح أحدث نسخة.

## 21. جرد عمليات Firestore حسب الملف والسيناريو

هذا الجدول يفرق بين استدعاءات SDK والـqueries والكتابات المنفذة. الأعداد المتغيرة موضحة كحد متوقع أو شرط، وليست أرقام فوترة.

| العملية / الملف | المجموعة أو المورد | متى تنفذ | عدد الطلبات من المصدر | التصنيف |
|---|---|---|---|---|
| `FirestoreSyncPull.download` — `firestore_sync_pull.dart` | 19 مجموعة مؤسسية + `settings` | Pull كامل عند تهيئة المزامنة | 20 server queries لكل Pull كامل | مزامنة |
| قراءة `settings/app_control` — `tenant_gate.dart` | settings | التحقق من التحكم عند الدخول | get واحد عند تحقق الشرط | صلاحيات/دخول |
| قراءة `users/{uid}` و`members/{uid}` — `tenant_gate.dart` | users / members | تحديد المؤسسة والعضوية | get لكل مستند عند الحاجة | صلاحيات/دخول |
| `boundTenantId` و`_readMembership` — `tenant_access_service.dart` | users / members | استعادة سياق المؤسسة والتحقق منه | get مشروط لكل مستند | صلاحيات |
| `fetchNotifications` — `tenant_access_service.dart` | notifications | فتح/تحميل الإشعارات | استعلامان في المسار الحالي | فتح شاشة |
| `sendNotification` — `tenant_access_service.dart` | notifications | إرسال إشعار | add واحد | كتابة |
| `_trackedRead` — `admin_provisioning_service.dart` | tenants / users | إنشاء مؤسسة أو ربط مستخدم | get واحد لكل فحص مباشر | تحقق/قراءة |
| `_trackedWrite` — `admin_provisioning_service.dart` | tenants / users / members | إنشاء مؤسسة أو ربط مستخدم | set واحد أو batch commit واحد | كتابة |
| `_loadTenants` — `admin_management_page.dart` | tenants | فتح إدارة المؤسسات | query واحد لكل تحميل | فتح شاشة |
| `_watchTenants` و`_watchMembers` — `admin_management_page.dart` | tenants / members | فتح إدارة المؤسسات أو اختيار مؤسسة | listener لكل اشتراك؛ تحديثاته لاحقاً حسب التغييرات | snapshots |
| `FirebaseConnectivityDiagnostics.run` | tenants / members | تشغيل التشخيص يدوياً | REST GET لمستند المؤسسة، وSDK membership attempts حتى 3، ثم REST fallback عند الحاجة | تشخيص |
| `FirestoreSyncTransport.push` | المجموعة المحددة في كل Outbox item | بعد حفظ محلي أو عودة اتصال | batch commit واحد لكل دفعة؛ كل item يترجم إلى batch.set | كتابة/مزامنة |
| `FirebaseAuthService.signIn` | Firebase Authentication | تسجيل الدخول | Auth فقط؛ لا يمثل Firestore read | مصادقة |
| `SyncOutboxRepository` و`SyncEngine` | SQLite المحلي | تجهيز/قراءة/تحديث Outbox | لا استدعاءات Firestore بذاتها | محلي |
| `FirebaseUsageMeter` | جداول SQLite `firebase_usage_*` | كل قياس أو علامة سيناريو | صفر Firebase | قياس محلي |

### نتائج البحث عن واجهات Firestore

- تم العثور على `WriteBatch` في مسار رفع Outbox ومسار ربط/إنشاء المستخدم.
- تم العثور على `.snapshots()` في مستمعي إدارة المؤسسات/الأعضاء؛ تم ربطها بالقياس.
- لم يظهر استخدام Firestore `runTransaction` في الجرد الحالي.
- لم يظهر استدعاء Firestore `.delete()` مباشر في مسارات المزامنة التي تمت مراجعتها؛ الحذف المنطقي في Outbox يتحول إلى `batch.set` مع علامة `deleted`.
- لا تحتسب `FirebaseAuth.signInWithEmailAndPassword` كقراءة Firestore.
- استعلامات الصلاحيات والـREST fallback مشروطة؛ لا تجمع أعدادها على أنها تحدث في كل تسجيل دخول.


## 22. طريقة قياس baseline ومقارنته بفوترة Firebase

### إعداد تجربة اصطناعية

1. استخدم مشروع Firebase أو Tenant اختبار منفصلاً، ولا تنفذ عمليات البيع/القبض الاصطناعية في بيانات العملاء الحقيقية.
2. افتح شاشة تشخيص Firebase بصلاحية المدير العام فقط، وتحقق من أن الجهاز يعرض بياناته المحلية.
3. صفّر القياس بعد تأكيد التصفير، وسجل وقت البداية والمنطقة الزمنية.
4. نفّذ سيناريو واحداً فقط في كل مرة، وانتظر اكتمال المزامنة وهدوء المستمعين قبل بدء السيناريو التالي.
5. صدّر JSON المحلي، وسجل وقت النهاية وحالة الاتصال.
6. كرر السيناريو ثلاث مرات على الأقل مع نفس حجم بيانات الاختبار لتحديد التذبذب، ولا تخلط تشغيل التطبيق وفتح التقارير والحفظ في تجربة واحدة.

### المقارنة مع Firebase

- من Firebase Console افتح مشروع الاختبار ثم Firestore Database واستخدم مؤشرات Usage للفترة نفسها.
- قارن فروق القراءة والكتابة والحذف خلال نفس نافذة الوقت، مع مراعاة المنطقة الزمنية وتأخر تحديث الرسوم.
- عند توفر Cloud Billing Export أو Cloud Monitoring، استخدم بيانات المشروع والمنطقة نفسها، ولا تجمع مؤشرات مشروع آخر.
- سجل عدد الأجهزة والعمليات الخلفية والمستمعين النشطين خلال الفترة؛ لأن Console يشمل جميع الأجهزة والخدمات، بينما القياس المحلي يخص هذا الجهاز فقط.
- قارن عداد التطبيق مع Console على مستوى الاتجاهات والفروقات، لا باعتبارهما متساويين واحداً لواحد.

### ما لا يقيسه عداد التطبيق

- قراءات Rules أو المستندات الإضافية التي تُقرأ لتقييم Security Rules.
- عمليات قراءة index entries أو تفاصيل الفوترة الداخلية.
- إعادة المحاولات الداخلية التي لا تظهر كتكرار استدعاء من التطبيق.
- حركة الشبكة الفعلية كاملة؛ الحجم المسجل JSON تقريبي ولا يشمل framing أو ضغط النقل أو metadata.
- استهلاك الأجهزة الأخرى أو الخدمات الخلفية.
- لا توجد صلاحية Console أو Billing Export متاحة في جلسة التدقيق الحالية، لذلك لم تُسجل أرقام فوترة فعلية أو تكلفة نقدية. كما أن منطقة Firestore وخطة الفوترة والأسعار المطبقة لم تثبت من ملفات المستودع؛ لا يصح حساب دولار قبل توفيرها.


## 23. نتيجة التحقق النهائي للنسخة الحالية

### Commit الكود

`b9c78ee240ca681fbf6f6ec55708b51909227b10`

### أحدث Commit للفرع

`6fffbd238d5df421b1431054ca618f20745d8b00`

هذا commit وثائقي فقط فوق كود `b9c78ee`، وقد تم تشغيل CI عليه أيضاً.

### GitHub Actions

- Run 51 على commit الكود `b9c78ee`: **success** — Flutter Analyze، الاختبارات، APK build، ورفع Artifact.
- Run 55 على أحدث commit `6fffbd2`: **success** — Flutter Analyze، الاختبارات، APK build، ورفع Artifact.
- Artifact المعتمد لأحدث commit: `14844925147`.
- رابط التشغيل: https://github.com/abdallah1mohmmed2/Mohaseb-waseet/actions/runs/45223869570
- رابط تنزيل Artifact: https://github.com/abdallah1mohmmed2/Mohaseb-waseet/actions/runs/45223869570/artifacts/14844925147
- SHA-256 لأرشيف Artifact: `b67a01cd11c0071d41552ea9770ce5a55d80e8ac0fe79e539229f97f89ecae06`.
- انتهاء صلاحية Artifact: 30 نوفمبر 2026.

**حالة البوابات البرمجية:** ناجحة على أحدث commit. لا يعني ذلك أن baseline الفعلي في Firebase Console أو اختبار جهازين قد اكتمل؛ هذه مراحل تشغيلية مستقلة ما زالت مطلوبة.



## 24. مراجعة اعتماد عدادات Push/Pull وعزل القياس المحلي — 23 نوفمبر 2026

### نتيجة مراجعة Push

- يمر الرفع من خلال `FirestoreSyncTransport.push` لعناصر Outbox فقط، وتُجمع العناصر في دفعات لا تتجاوز 450 عملية.
- يسجل العداد لكل `entityType` عدد العناصر المرفوعة، وعدد علامات الحذف المنطقي، والحجم JSON التقديري، ومدة الدفعة، والمحاولات السابقة، ونجاح/فشل الدفعة.
- كل دفعة Firestore تنفذ `batch.commit()` واحداً، لذلك يسجل `sdk_calls=1` على أول مجموعة في الدفعة و0 للمجموعات الأخرى؛ مجموع القياس عبر مجموعات الدفعة يساوي طلب الدفعة الواحد. لا ينبغي تفسير قيمة sdk_calls لكل مجموعة منفردة على أنها طلب مستقل لتلك المجموعة.
- `documentsDeleted` هنا يعني tombstone منطقي يرسل كـ `batch.set` مع `deleted=true`، وليس Firestore hard delete. واجهة التشخيص تسميه الحذف المنطقي، وهذا هو الوصف الصحيح.
- لا تُسجل حمولة المستند أو UID أو معرفات الأطراف أو المبالغ في سجل القياس. تُستخدم الحمولة فقط لحساب طول JSON التقريبي، ثم يحفظ العدد لا المحتوى.

### نتيجة مراجعة Pull

- `FirestoreSyncPull.download` ينفذ 19 استعلام مجموعة مؤسسية واستعلاماً واحداً لمجموعة `settings`؛ المجموع 20 استعلام Server في Pull كامل.
- يسجل لكل استعلام عدد المستندات المسترجعة والحجم التقديري ومدة الاستعلام والمصدر، ويسجل فشل الاستعلام ورمز Firebase فقط دون جسم المستند.
- `Source.server` يطلب القراءة من الخادم؛ لا يضيف العداد أي استعلام Firestore ولا يعيد تنفيذ الاستعلام.
- مستند `settings/app_control` مستثنى من استيراد الإعدادات بعد قراءة مجموعة settings، ويظل فحصه المباشر في مسار الدخول عملية منفصلة لا تُحسب مرتين ضمن Pull.

### إثبات بقاء القياسات محلية

تم تتبع مسار الكتابة والقراءة ومقارنته بمسار المزامنة:

1. `FirebaseUsageMeter` لا يستورد `cloud_firestore` أو `firebase_auth` أو أي عميل شبكي؛ مصدر قاعدة البيانات هو `SqliteStore`، والكتابة تتم داخل معاملات SQLite.
2. جداول `firebase_usage_sessions` و`firebase_usage_events` و`firebase_usage_meta` تُنشأ ضمن مخطط SQLite المحلي فقط.
3. `AppStore._enqueueFullSyncSnapshot` يضيف مجموعات العمل المحاسبي والإعدادات المسموح بها صراحة إلى Outbox؛ لا يقرأ جداول `firebase_usage_*` ولا يضيفها إلى Outbox.
4. `FirestoreSyncTransport` لا يقرأ جداول القياس؛ لا يرفع إلا عناصر Outbox التي استلمها.
5. شاشة التشخيص وخدمة الصلاحيات تقرآن القياسات من SQLite. فحص صلاحية المدير العام المستخدم هنا يعتمد على جلسة Firebase Auth الحالية ولا ينفذ قراءة Firestore عند فتح الشاشة.
6. التصدير في الشاشة ينشئ ملف JSON مؤقتاً ويستدعي واجهة المشاركة في الجهاز؛ لا يرسل التقرير إلى Firebase. مشاركة الملف خارج الجهاز بيد المستخدم وليست مزامنة تلقائية.

**الخلاصة:** بحسب مسارات الكود التي تمت مراجعتها، سجلات مراقبة الاستهلاك محلية على الجهاز ولا يوجد مسار يرسلها إلى Firestore/Firebase. تبقى بيانات العمل المحاسبي نفسها متزامنة وفق Outbox كما صُمم التطبيق؛ هذا منفصل تماماً عن telemetry.

### حدود ما تم إثباته

- هذا إثبات من مراجعة المصدر ومسارات الاستدعاء، وليس اختبار اعتراض شبكة حي أو فحص Firebase Console.
- لم يُنفذ اختبار جهازين أو مقارنة عدادات الجهاز مع Firebase Console في هذه المرحلة.
- الأحجام المسجلة تقديرية وليست أرقام فوترة.
- GitHub Actions رقم 56 على commit `a3afb90b15ae32f0855ea8d240424a18088ad40c` انتهى بنجاح: Analyze، مجموعة الاختبارات، بناء Android Debug APK، ورفع Artifact رقم `14845372758`. لا يتضمن هذا الـ workflow بناء Release APK.



## 25. جرد عمليات Firestore في التطبيق — 23 نوفمبر 2026

تم فحص شجرة Dart في `lib/` على commit `1626d175be732842c742d810c7de2adad1ddede7`، مع تتبع مواقع استعمال Firestore SDK وREST. هذا جرد لمسارات الكود، وليس عداداً لعدد العمليات التي نفذها مستخدم فعلي.

| الملف/المسار | العملية | العدد/النمط | القياس |
|---|---|---|---|
| `firestore_sync_pull.dart` | قراءة مجموعات المؤسسة | 19 استعلام مجموعة + استعلام settings = 20 في Pull كامل | مسجل لكل استعلام |
| `firestore_sync_transport.dart` | رفع عناصر Outbox | دفعة واحدة لكل chunk، بحد أقصى 450 عنصر | مسجل لكل دفعة وموزع حسب المجموعة |
| `tenant_gate.dart` | قراءة عضوية المستخدم | SDK Server read؛ عند unavailable/deadline يوجد REST fallback | كلا المسارين مسجلان |
| `tenant_gate.dart` | قراءة `settings/app_control` | مستند واحد عند فحص الوصول | مسجل |
| `tenant_access_service.dart` | قراءة العضوية والمستخدم | قراءتان Server عند استدعاء مسارات التحقق ذات الصلة | مسجلتان |
| `tenant_access_service.dart` | إرسال إشعار وقراءة الإشعارات | إضافة مستند إشعار + استعلام قائمة الإشعارات | مسجلان |
| `admin_provisioning_service.dart` | فحص المؤسسة والمستخدم | قراءتا مستند | مسجلتان |
| `admin_provisioning_service.dart` | إنشاء مؤسسة وربط مستخدم | كتابة مؤسسة مفردة؛ ثم batch من كتابتين `users` و`members` | مسجل |
| `admin_management_page.dart` | جلب المؤسسات | Query بحد أقصى 100 مستند | مسجل |
| `admin_management_page.dart` | متابعة المؤسسات والأعضاء | مستمعان snapshots (tenant list وmember list) | مسجل عبر تغييرات المستندات مع تمييز انتقال cache إلى server |
| `firebase_connectivity_diagnostics.dart` | تشخيص REST | قراءة مستند المؤسسة، وقراءة العضوية كـ SDK، وREST fallback عند تعذر SDK | مسجل لكل محاولة/مسار |

### عمليات ليست Firestore

- `FirebaseAuthService` وتحديث ID token و`getIdToken` وsign-in/sign-out تخص Firebase Authentication، ولا تُحتسب Firestore document reads.
- `Firebase.app()` وقراءة project/app options وDNS وفحص الاتصال لا تمثل Firestore document read بحد ذاتها.
- `enableNetwork()` لا ينفذ استعلام بيانات بذاته.
- `AdvancedStore.uploadCloudBackup` و`syncNow` يستخدمان Dio إلى `API_BASE_URL` (Backend API) مع Firebase ID token؛ لا يرسلان مباشرة إلى Firestore SDK. يجب قياس تكاليف Backend بشكل منفصل.
- عمليات SQLite في المستودعات وعدادات القياس ليست عمليات Firestore.

### حدود الجرد

- تم حصر استدعاءات Firestore الظاهرة في مصادر Dart التطبيقية ومساراتها المباشرة؛ قد توجد عمليات إضافية في خدمات Backend أو Cloud Functions أو Firebase Console أو نسخ أخرى من التطبيق غير موجودة في هذا المستودع.
- مستمع snapshots لا يمكن تحويل عدد تغييرات المستندات في كل جلسة إلى تكلفة فعلية من الكود وحده؛ يتوقف على البيانات والتغييرات الفعلية ومدة اتصال المستخدم.
- قراءات cache لا تعادل دائماً قراءات خادم فوترة؛ العداد يسجل source لتفريقهما، وتظل أرقام الفوترة المرجع النهائي من Firebase Console/Billing Export.
- لم تُجرَ تغييرات على قواعد Firestore أو منطق المزامنة خلال الجرد.

### التحقق الآلي على أحدث commit وقت الفحص

- أحدث commit وقت بدء التحقق: `1626d175be732842c742d810c7de2adad1ddede7`.
- GitHub Actions Run 57: `45256685166`، حدثه `pull_request` على PR #3.
- Flutter Analyze: `success`.
- Flutter test suite: `success`.
- Android Debug APK: كان قيد البناء عند آخر استعلام؛ لا يوجد Artifact منشور في ذلك الاستعلام.
- الـ workflow الحالي لا ينفذ `flutter build apk --release`؛ يقتصر على Debug APK.
- لا يعتبر هذا التوثيق إكمالاً لنتيجة البناء حتى تتوفر حالة نهائية وArtifact على نفس commit.
