# إصلاحات سلامة المزامنة — 30 نوفمبر 2026

## نطاق التنفيذ
تم العمل مباشرة على فرع `feature/dashboard-floating-quick-actions-2026-11-23` وPR #3 المفتوح Draft، دون إنشاء فرع أو تغيير base أو الدمج.

## الإصلاحات المطبقة
1. **سباق Outbox عند اكتمال رفع قديم:** أصبحت `markSynced` تقبل عناصر Outbox نفسها، وتحدّث حالة الصف فقط عندما يظل `id` و`payload_json` مطابقين للحمولة التي رُفعت، والحالة `processing`. يمنع هذا تعليم الحمولة الأحدث synced إذا تغيّرت أثناء رفع النسخة القديمة.
2. **إعادة المحاولة/Conflict:** أصبحت تحديثات `markRetry` و`markConflict` مشروطة كذلك بمطابقة الحمولة والحالة processing، لتجنب تغيير صف تمت إعادة استبداله أثناء الطلب.
3. **إعدادات المؤسسة:** لم يعد اختلاف مفاتيح `app_settings` يتجاوز التعارض تلقائياً. السماح المحلي يقتصر على `accentColorValue` و`themePreset`; اختلاف إعدادات العمل مثل العملة يوقف الدمج ويظهر كـ conflict بدلاً من انتقاء محلي صامت.
4. **حقل اختيار الحساب:** عند تعديل النص يلغى المفتاح المختار السابق؛ ولا يؤدي تحديث الاختيار إلى مسح النص الذي يكتبه المستخدم.
5. **حقل طرف البيع:** إذا تغير نص البائع/العميل بعد اختيار حساب، يتم إبطال ID القديم. تغيير الاختيار إلى null لا يمسح النص الجاري كتابته.

## اختبارات Regression المضافة
- Outbox: تأكيد أن اكتمال رفع حمولة قديمة لا يوسم حمولة أحدث بأنها synced.
- Safe merge: تأكيد أن تعارض إعدادات عمل (currency) يوقف الدمج ولا يختار المحلي.

## نقاط لم تُغلق بعد — لا تعتبر المزامنة محمية بالكامل
- **Firestore optimistic concurrency:** لا يزال Transport يكتب `batch.set(... merge:true)` دون مقارنة Revision/Version على المستند في الخادم. قد يحدث overwrite من جهازين؛ يحتاج تصميم versioning/transaction أو server-side compare-and-set واختبارات multi-device قبل اعتباره محلاً.
- **تعارضات المبيعات الثمانية المذكورة سابقاً:** لم تُقرأ أو تُحسم من قاعدة الهاتف أو Firestore. لم تُحذف أو تعدل، ويجب الحفاظ عليها كما هي إلى أن يتوفر مقارنة موثوق لكل سجل.
- **Legacy tax normalization:** لم يثبت بعد مسار التطبيع عند Pull Firestore؛ يلزم فحصه وإضافة اختبار بيانات قديمة.
- **اختبارات UI للحقلين:** لم تُنفذ بعد اختبارات Widget تغطي اختيار طرف ثم تغيير النص، واختيار حساب ثم تعديل النص.
- **Pull delta/merge:** مسار Pull يعيد مجموعات كـ snapshot delta ثم SafeTenantMerge يجمعها مع المحلي. يجب اختبار دورة كاملة على Firestore emulator/بيئة اختبار مع tombstones، وإعدادات manifest، وسجل محذوف/متغير، ولا يمكن اعتماد سلامة السحب من اختبارات diff فقط.
- **اختبارات تشغيل CI:** لم تُعلن نتيجة نجاح بعد هذا commit. يجب انتظار Actions والتعامل مع أي فشل.

## حماية البيانات
لا reset، ولا حذف أو force-merge، ولا رفع يدوي للثمانية المتعارضة. لم يتم نشر Firestore Rules أو Firebase Functions، ولم يتم تغيير إعدادات Firebase Console.

## التحقق التالي
1. راقب GitHub Actions على PR #3 للـAnalyze والاختبارات وAPK Debug/Release والـZIP.
2. أصلح فشل الاختبارات فقط بعد مراجعة سجلاتها.
3. بعد نجاح CI، أضف Emulator/Integration test للمزامنة على جهازين قبل معالجة السجلات المتعارضة.


---

## تقدم تنفيذ الحماية — 30 نوفمبر 2026 (commit 91e06f66)

### تغييرات الكود التي بدأت
- ترقية SQLite من schema v12 إلى v13.
- إنشاء جدول محلي `sync_entity_revisions` لحفظ revision السحابي لكل (tenant/entity/entityId) منفصلًا عن بيانات المحاسبة.
- إضافة عمود `expected_revision` إلى Outbox، مع migration آمنة لقاواعد v12.
- توسيع `SyncOutboxItem` ليحمل expectedRevision؛ عند enqueue تُقرأ baseline من جدول revision المحلي وتُحفظ مع العملية.
- السجلات القديمة في Outbox تظل expected_revision=null؛ لا تُعتبر آمنة تلقائيًا.

### التحقق الحالي
- Commit: `91e06f66a86ffe7e29b9fa2e25abb4b8a98ce3d3`
- GitHub Actions run 304: queued وقت تحديث الوثيقة.
- هذا commit هو تأسيس البنية المحلية فقط، **ولا يفعّل Transaction compare-and-set بعد**. Pull لم يربط revision ledger بعد، وTransport ما زال يحتاج استبدال batch.set بمقارنة transaction. لذلك لا تعتبر المزامنة متعددة الأجهزة محمية حتى اكتمال المرحلة التالية.

### المتبقي قبل إعلان الإصلاح
1. Pull: التقاط cloud revision لكل مستند وحفظه بعد reconciliation/import الناجح فقط.
2. Outbox: المحافظة على expectedRevision الأصلي عند إعادة enqueue لنفس العملية/الحمولة وعدم ترقية baseline تلقائيًا.
3. Transport: transaction compare-and-set؛ رفض stale writes وlegacy cloud docs بلا revision، مع idempotency operationId.
4. Conflict: إبقاء payload محليًا وتسجيل التعارض بوضوح.
5. Tests: migration v12→v13، revision ledger، جهازين، idempotent retry، stale write، tombstones وsettings.
6. CI Analyze/Tests/Build؛ لا إعلان نجاح قبل النتيجة.

### ضمانات
لم يتم نشر Rules أو Functions، ولم يتم لمس Firebase production أو بياناتها. لا reset أو force-merge أو حذف سجلات.

## إكمال حماية التزامن (CAS) — متابعة 30 نوفمبر 2026
- Pull يلتقط revision من مستندات السحابة، بما فيها legacy بدون revision (تبقى null).
- حفظ baseline في SQLite بعد نجاح reconciliation/import فقط.
- Outbox الجديد الذي لم يظهر في revision ledger يحمل baseline=0؛ Transaction تتأكد أن المستند غير موجود.
- Transport يكتب كل مستند داخل Transaction ويقارن expected revision، ثم يرفع revision+1.
- Legacy cloud docs الموجودة بلا revision تُرفض بأمان بدل bootstrap تلقائي قد يطمس تعديل جهاز.
- retry بعد commit وقبل local acknowledgement idempotent عبر _sync.operationId.
- إعدادات المؤسسة تستخدم generation marker transactionally لإبطال cache.
- تعارض Revision غير retryable؛ يحول Outbox إلى conflict ويحتفظ payload محلياً.
- لم تُنشر Firestore Rules أو أي تغييرات على Firebase الإنتاج. يجب أن تُفرض حماية revision في rules أيضاً قبل اعتماد التزامن ضد عميل قديم/غير موثوق.

## اختبارات التأسيس
- أضيف اختبار baseline=0 للكيانات الجديدة.
- أضيف اختبار expectedRevision من revision ledger (مثال revision=4).
- أضيف اختبار legacy baseline null لضمان fail-closed.
- اختبارات Firestore transaction الحقيقية بين جهازين تحتاج Emulator أو مشروع اختبار منفصل؛ لم تُجرَ على الإنتاج.

## Firestore Rules — حماية من العملاء القديمة
- أضيفت قواعد draft تمنع create/update بلا revision صحيح: إنشاء entity revision=1، وتحديث entity يساوي revision الحالي +1.
- settings_manifest محمي بـ generation monotonic؛ إنشاء generation=1، وتحديث generation الحالي +1.
- التحديثات على مستندات legacy بلا revision تُرفض؛ لا يسمح بالحذف الفيزيائي من قواعد التطبيق (الحذف tombstone).
- **لم يتم نشر rules إلى Firebase**. يجب اختبارها على Emulator ثم مراجعة صلاحيات tenant/admin قبل النشر.

- بعد تأكيد نجاح Transaction، يتم تحديث baseline المحلي إلى revision المتوقع + 1 فقط إذا كان Outbox نفسه (ID والحمولة) ما يزال processing؛ حماية من stale completion.
- أضيف اختبار للتأكد أن الإقرار الناجح يجعل التعديل التالي على نفس السجل يبدأ من revision الجديد.

## اختبارات Firestore Emulator المضافة — commit e4c34d8e

أضيفت مجموعة اختبارات قواعد Firestore قابلة للتشغيل محليًا وفي GitHub Actions:
- إنشاء مستند محاسبي يتطلب revision=1 وoperationId.
- رفض revision غير صحيح أو غياب operationId.
- تحديث مستند revision=3 إلى 4 مقبول؛ تحديث بنفس revision (stale) أو قفزة إلى 6 مرفوض.
- رفض تحديث مستند legacy بدون revision.
- رفض الحذف الفيزيائي.
- settings_manifest: قبول generation 1 ثم 2، ورفض إعادة generation أو القفز.
- رفض generation غير صالح عند الإنشاء.

تشغيلها:
```bash
npm install
npx firebase-tools@14.22.0 emulators:exec --only firestore --project demo-mohaseb-waseet "npm test"
```

تضاف خطوة Emulator إلى GitHub Actions قبل التحليل والاختبارات والبناء. لا تستخدم هذه الاختبارات Firebase الإنتاجي.
**محدودية:** هذه اختبارات Rules على Emulator وليست Flutter integration test كاملة للـFirestoreSyncTransport transaction. اختبار transaction الحقيقي مع جهازين (وأثر retry/idempotency) لا يزال مطلوبًا؛ لا نعلن اكتمال التزامن multi-device حتى نجاحه.
## استكمال اختبارات المعاملات وخطة السجلات القديمة — 1 ديسمبر 2026

### اختبارات Emulator إضافية
- اختبار Transaction متزامنتين من عميلين باستخدام نفس expectedRevision؛ يجب أن تنجح واحدة فقط وتُرفض الثانية بتعارض revision، مع بقاء revision=2 وعدم ضياع تحديث.
- اختبار retry للعملية نفسها operationId بعد نجاح أول commit؛ يجب أن يرجع المسار idempotent دون زيادة revision أو تكرار أثر العملية.
- الاختبارات تستخدم Firestore Emulator فقط ولا تتصل بالإنتاج.

**تنبيه نطاق الاختبار:** الاختبارات تعيد تمثيل مقارنة revision داخل transaction باستخدام Firestore JS SDK، وتثبت سلوك معاملات Emulator وقواعد revision. ليست Flutter integration test تستدعي FirestoreSyncTransport Dart مباشرة؛ لذلك تظل تلك الطبقة بحاجة إلى اختبار منفصل أو harness موثوق.

### التعامل مع مستندات Firestore القديمة بلا revision
- لا تتم إضافة revision تلقائيًا من التطبيق ولا قبول overwrite.
- قبل migration: نسخة احتياطية/export من المؤسسة، حصر المستندات legacy، ومقارنة مع قاعدة SQLite المحلية/سجلات Outbox عند توفرها.
- لا تُرقّى إلا المستندات التي تم التحقق من مصدرها ونسختها. تُسجل قائمة IDs، revision الجديد، وتاريخ migration.
- أي مستند غير محسوم يبقى بلا revision ويظل fail-closed، ويحتاج مراجعة يدوية قبل السماح بمزامنته.
- migration يجب أن تكون أداة إدارية منفصلة، idempotent، تعمل على مؤسسة واحدة في كل مرة، وتُختبر على Emulator ونسخة بيانات غير إنتاجية أولًا. لا تنفذها قواعد التطبيق ولا هذه الاختبارات.
- لا توجد migration إنتاجية ضمن هذا العمل، ولا تم تغيير أو حذف أي بيانات Firebase.

### الحالة
اختبارات concurrency وidempotent retry أضيفت إلى suite. يلزم انتظار CI والتحقق من نتائج Emulator وFlutter والتحليل والبناء قبل إعلان نجاحها.


## إصلاح retry لإعدادات المؤسسة — 1 ديسمبر 2026
- اكتُشف أن إعادة محاولة Outbox التي تجد `operationId` نفسه وتُعتبر idempotent كانت لا تزال ترفع `settings_manifest.generation` مرة أخرى بعد Transaction المستند.
- تم تعديل `FirestoreSyncTransport` ليحدد `alreadyApplied` داخل transaction، ويمنع زيادة manifest عند retry الذي لم يكتب المستند مجددًا.
- أضيفت اختبارات Emulator: متنافسان بنفس baseline Revision؛ يجب أن ينجح واحد فقط. واختبار إعادة العملية ذات `operationId` نفسه مع ضمان عدم تكرار زيادة manifest.
- الاختبارات emulator-level تنفذ CAS contract بواسطة JS SDK؛ لا تزال ليست Flutter integration test تستدعي Dart transport مباشرة. لا نبالغ في ضمان الاختبار.


## اختبار مباشر لطبقة Dart Transport — 1 ديسمبر 2026

- أضيف `test/firestore_sync_transport_test.dart` ويستدعي `FirestoreSyncTransport.push()` الحقيقي بدل نسخ منطق CAS في JavaScript.
- الاختبارات تغطي: إنشاء سجل Revision=1 من baseline=0، رفض stale baseline مع إثبات بقاء القيمة السحابية، رفض مستند legacy بلا revision، وإعادة إرسال operationId نفسه لإعدادات المؤسسة دون تكرار رفع manifest.
- يعتمد الاختبار على `fake_cloud_firestore` و`firebase_auth_mocks`، ويعمل ضمن `flutter test` في CI؛ لا يتصل بFirebase الإنتاجي ولا يحتاج إعداد Console.
- **حدود الاختبار:** Fake Firestore يحاكي واجهة SDK لتغطية منطق Dart وقرارات النقل. لا يثبت سلوك transaction المتزامن على Firestore Emulator أو Native SDK. اختبارات Emulator JS السابقة تبقى الاختبار المستقل لقواعد ومعاملات CAS المتنافسة. نحتاج Integration test على Emulator مع Flutter/native SDK كخطوة أوسع قبل اعتماد المزامنة multi-device نهائيًا.

### تحقق CI لهذه الإضافة
- أضيفت dependency الاختبار إلى `pubspec.yaml`؛ يجب أن يولد CI/Flutter Pub lock resolution تحديث lockfile عند `flutter pub get`.
- لا تعتبر الاختبارات ناجحة إلا بعد ظهور نتائج run على commit الجديد.


## اختبار Native Flutter/Firestore Emulator — 1 ديسمبر 2026

- أضيف `integration_test/firestore_sync_transport_emulator_test.dart` لتشغيل `FirestoreSyncTransport` على Android emulator مع Firebase Auth وFirestore Emulator، أي عبر Firebase Flutter Native SDK وليس Fake.
- الاختبار ينشئ عميلين Firebase منفصلين، يرسل العميل الأول إنشاء سجل Revision=1، ثم يحاول العميل الثاني الكتابة على baseline=0 ويجب أن يحصل على `REVISION_CONFLICT` مع بقاء القيمة الأولى.
- يختبر كذلك إعادة إرسال عملية إعدادات بنفس operationId؛ المتوقع ألا يتكرر تحديث manifest (generation يبقى 4 بعد إعادة الإرسال).
- أضيفت ملفات قواعد/إعداد Emulator خاصة بالاختبار: `firestore.integration.rules` و`firebase.integration.json`. قواعد الاختبار تسمح بالكتابة للمستخدم المسجل فقط **للمحاكي وحده**؛ لا تستخدم أو تنشر هذه القواعد للإنتاج. قواعد الإنتاج `firestore.rules` لم تتغير.
- أضيف job مستقل إلى GitHub Actions يشغل Android emulator API 35 وFirebase Auth/Firestore Emulators ثم اختبار Integration.
- لا يعد اختبار emulator ناجحًا حتى يظهر job الجديد completed/success على commit المحدث. وهو اختبار SDK حقيقي ضد Emulator، لكنه لا يغني عن اختبار أجهزة فعلية وشبكة متقطعة في مرحلة قبول المزامنة.


## تحليل فشل Native Emulator CI وإصلاحه — 1 ديسمبر 2026

- فشل job `Firestore Flutter SDK emulator integration` بسبب **مساحة userdata partition التي طلبها Android Emulator**: كان يطلب 7372.80 MB بينما المساحة المتاحة في مجلد AVD هي 6370.91 MB. لم يصل الاختبار إلى تشغيل Flutter أو Firebase Emulator؛ لذلك هذا فشل بيئة تشغيل emulator وليس فشل اختبار CAS.
- عدلنا خيار تشغيل emulator بإضافة `-partition-size 4096` لإنشاء userdata أصغر (4GB) لتناسب المساحة المتاحة في runner.
- التعديل على Workflow فقط، دون تغييرات Firebase production أو Rules الإنتاجية.
- Run السابق: `46651781817` — Native integration job فشل boot؛ Job التحليل والاختبارات بدأ build APK.
- Commit إصلاح CI: `a3a2fb6ad3f9ff9007cd05dda0c853c9c3546c74`.
- **التحقق بعد الإصلاح:** ينتظر تشغيل Actions على commit الجديد؛ لا نعلن نجاح اختبار Native Emulator حتى إكماله بنجاح.


## إصلاحات فشل CI اللاحق — 1 ديسمبر 2026

- أظهر Run `46654615160` أن تحليل Dart واختبارات Flutter وبناء Debug نجحت، لكن بناء Release فشل لأن `GeneratedPluginRegistrant.java` حاول تسجيل `integration_test` رغم أنه اعتماد مخصص للاختبارات. أضفنا خطوة `flutter pub get --no-dev` بعد انتهاء التحليل والاختبارات وقبل بناء APK حتى لا تدخل إضافات الاختبار في حزمة التطبيق.
- فشل Native Emulator job قبل تشغيل الاختبار بسبب عدم ظهور `emulator-5554` وانتهاء مهلة الإقلاع. خُفّض API إلى 34، وضُبطت ذاكرة المحاكي إلى 2GB ونواتين، وقُلل partition إلى 2GB مع إيقاف snapshot ومسح بيانات AVD عند الإنشاء.
- التغييرات في CI فقط؛ لا تعديل على كود الإنتاج أو قواعد Firebase الإنتاجية.
- Commit: `ff9116c4a765e543056acb6a45e74326b99df66e`.
- نتيجة التحقق من الإصلاحات: بانتظار GitHub Actions على هذا commit؛ لم نعتبر البناء أو اختبار المحاكي ناجحاً بعد.
