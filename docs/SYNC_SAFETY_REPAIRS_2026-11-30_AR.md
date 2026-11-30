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

## متابعة فنية: منع الكتابة فوق تعديل أحدث من جهاز آخر (30 نوفمبر 2026)

### نتيجة إعادة الفحص
تم التحقق من رأس PR #3 قبل أي تعديل:
- Branch: `feature/dashboard-floating-quick-actions-2026-11-23`
- PR #3: Open + Draft
- Base: `fix/comprehensive-accounting-audit-pr1-2026-11-23`
- Head وقت الفحص: `7fb74354976f09060c5382fc7c99fe1c9fbc9c7f`
- تشغيل CI رقم 297 على commit `3cbe248e13927a2da8104e7c73b38173b88645a5` ناجح، لكنه أقدم من head الحالي ولا يثبت نجاح head الحالي.
- تشغيلان CI (300 و301) على head الحالي كانا In progress وقت التحقق.

### موضع الخطر المؤكد بالكود
1. `FirestoreSyncTransport.push` يبني دفعات حتى 450 مستنداً ويستخدم `batch.set(ref, payload, SetOptions(merge:true))` بلا شرط revision. هذا يسمح للحمولة الأقدم أن تكتب فوق أحدث قيمة.
2. `SyncOutboxItem` وSQLite Outbox لا يحملان `expectedRevision` (revision الذي قرأه الجهاز قبل التعديل).
3. Pull يزيل حقول metadata مثل `_sync` و`serverReceivedAt` من payload قبل تسليمها للدمج؛ لا يوجد تخزين محلي موثق لـ revision لكل entity.
4. لذلك إضافة revision في Transport وحده غير كافية: بدون حفظ revision الأساسي عند Pull/التعديل لا يمكن معرفة إن كانت الكتابة stale.

### خطة الإصلاح المطلوبة — لا تتجاوز المراحل أو تتخط اختبارات الحماية
#### المرحلة 1: Local revision ledger + migration
- رفع SQLite schema من 12 إلى 13.
- إنشاء جدول revision ledger keyed by tenant/entityType/entityId، يحتفظ بـ cloud revision ووقت القراءة/آخر sync.
- Migration آمنة، لا تمس جداول المحاسبة ولا تعيد بناء بيانات المستخدم.
- إضافة اختبارات schema migration من v12، وتهيئة test database.

#### المرحلة 2: Pull retains revision separately
- Pull يقرأ revision من كل Firestore document.
- فصل revision عن business payload، وعدم تسريب metadata إلى نماذج UI أو JSON المحاسبي.
- Persist revisions مع استيراد/merge snapshot في نفس transaction قدر الإمكان.
- إذا وثيقة قديمة بلا revision: لا تعتبرها revision=0 تلقائياً لتعديلها بأمان؛ سياسة bootstrap صريحة واختبارها.

#### المرحلة 3: Outbox expected revision
- إضافة `expected_revision` إلى SQLite Outbox وSyncOutboxItem.
- Enqueue يأخذ baseline revision من revision ledger، ويحتفظ به عند إعادة إرسال نفس operationId/الحمولة.
- التعديل المحلي المتكرر على نفس record يجب ألا يغيّر expectedRevision إلى revision حديث بشكل أعمى.
- Delete tombstones تخضع للمقارنة أيضاً.

#### المرحلة 4: Firestore compare-and-set transactions
- لكل entity: Transaction تقرأ الوثيقة، تتحقق من tenant، operationId (idempotency)، revision الحالي مقابل expectedRevision، ثم تكتب revision+1.
- إذا operationId موجود بالفعل بنفس العملية: إعادة تأكيد النجاح idempotently دون كتابة نسخة جديدة.
- إذا revision mismatch: رفض non-retryable Conflict؛ لا merge ولا overwrite.
- مراجعة settings manifest لتفادي تحديث marker قبل تثبيت revisions لكل setting.
- تسجيل partial-success IDs بدقة عند فشل transaction واحدة في مجموعة.

#### المرحلة 5: Conflict handling & UI
- لا تمسح/تعدل النسخة المحلية عند conflict.
- حفظ/إتاحة النسخة cloud الحالية والنسخة المحلية للمراجعة، دون اختيار قيمة محاسبية تلقائي.
- عرض Conflict في قائمة مزامنة واضحة مع خيارات مراجعة/إعادة تطبيق بعد Pull/مراجعة المستخدم. لا تعيد enqueue ب expectedRevision جديد تلقائياً.
- القيم المالية، أرصدة الأطراف، قيود اليومية، والمخزون تتطلب مراجعة صريحة.

#### المرحلة 6: Test matrix
- Device A وDevice B يقرآن revision N؛ A يكتب N+1، ثم B يرفض stale write.
- تعديلين متزامنين لنفس entity.
- Retry بعد نجاح Firestore transaction وقبل markSynced SQLite.
- operationId duplicate idempotency.
- الوثائق legacy بلا revision.
- delete/tombstone مقابل تعديل.
- settings manifest revisions.
- partial batch success وnetwork interruption.
- migration v12→v13.
- Firestore Emulator integration tests؛ لا تستخدم بيانات الإنتاج.

### احتياطات أثناء العمل
- لا نوقف sync أو نغيّر Firebase production حتى لا نعطل الأجهزة/المحاسبة.
- لا نشر Firestore Rules/Functions ولا تعديل Console ضمن هذه المهمة.
- لا force merge ولا حذف/تصفير بيانات.
- لا يتم اعتماد الحماية حتى تنفذ مراحل الكود والاختبارات ويؤكد CI على commit الجديد.

### الحالة في هذا التحديث
هذا التحديث هو **توثيق إعادة الفحص وخطة تنفيذ محددة**؛ لم يتم بعد تنفيذ Revision Ledger أو Outbox expectedRevision أو Transaction compare-and-set. الخطر ما زال قائماً، ويجب عدم اعتبار التزامن بين جهازين آمناً حتى إغلاق المراحل أعلاه.
