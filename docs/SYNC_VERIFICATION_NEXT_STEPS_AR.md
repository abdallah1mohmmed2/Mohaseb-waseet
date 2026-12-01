# خطة التحقق من المزامنة — محاسب الوسيط

**الفرع:** `feature/dashboard-floating-quick-actions-2026-11-23`
**الحالة:** بناء CI الأساسي ناجح؛ اختبارات منطق المزامنة أصبحت وظيفة CI مستقلة؛ اختبار Firebase Native على محاكي Android لم يثبت نجاحه بعد.

## ما أضيف

- Job مستقل باسم **Sync logic tests without Android emulator**.
- يجري اختبارات منطق المزامنة على Flutter VM دون تشغيل Android Emulator.
- الاختبارات المستهدفة:
  - `test/firestore_sync_transport_test.dart`: إنشاء أولي، تعارض revision، رفض وثيقة legacy، وإعادة العملية idempotently مع manifest.
  - `test/sync_outbox_dedupe_test.dart`: baselines، منع إعادة queue للبيانات غير المتغيرة، وإعادة queue للتغييرات.
  - `test/sync_startup_snapshot_diff_test.dart`: فرق snapshot، tombstones، والإعدادات.
  - `test/sync_hooks_test.dart`: إشعارات outbox مقابل snapshot.
  - `test/safe_tenant_merge_test.dart`: دمج آمن، تعارضات، tombstones، وnatural keys.
- يبقى اختبار Flutter Native SDK على Emulator يدويًا فقط؛ لا نعتبره passed ما لم يكتمل ويصل إلى assertions بنجاح.

## التشخيص السابق لاختبار Native

في التشغيل السابق، لم يصل الاختبار إلى assertions الخاصة بالتطبيق؛ ظهرت أخطاء QEMU/ColorBuffer ورسالة shutdown للـ runner. السبب الدقيق غير محسوم من السجل، ولذلك لا نُسند المشكلة إلى كود المزامنة دون دليل.

## خطوات التحقق القادمة

1. انتظر CI بعد هذا التغيير، وتأكد من نجاح Job الاختبارات المستقلة.
2. شغّل workflow يدويًا من GitHub Actions باستخدام **Run workflow** على هذا الفرع، ليجرب Native Emulator job.
3. إذا فشل مرة أخرى بسبب بيئة المحاكي، فالمسار البديل: Android حقيقي أو Firebase Test Lab (يتطلب إعداد/اعتماديات وربما تكلفة).
4. بعد إثبات المزامنة، ننتقل إلى تدقيق الحسابات والاختبارات اليدوية للتقارير والواجهة، ثم توقيع إصدار production بمفتاح خاص آمن قبل التوزيع.

## السلامة

- لا تبديل فروع ولا إنشاء فرع جديد.
- لا دمج في `main`.
- PR #3 يبقى Draft وOpen.
- CI APK الحالي Debug-signed ولا يعتبر إصدار إنتاج موقّع.
