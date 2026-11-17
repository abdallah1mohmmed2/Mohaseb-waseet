# خلاصة WhatsApp Cloud API

المصادر الرسمية:

- https://developers.facebook.com/documentation/business-messaging/whatsapp/messages/image-messages
- https://developers.facebook.com/documentation/business-messaging/whatsapp/get-started

النتائج:

1. Meta توفر Messages API لإرسال رسالة صورة إلى مستخدم WhatsApp. يمكن إرسال الصورة باستخدام `MEDIA_ID` بعد رفع الوسائط أو رابط وسائط مباشر بحسب صيغة الطلب.
2. يفشل الطلب إذا كان معرف الوسائط غير صالح أو منتهيًا، أو إذا كانت صيغة الصورة غير مدعومة، أو تجاوزت الصورة الحد الأقصى للحجم.
3. إعداد Cloud API يتطلب إنشاء تطبيق Meta وWhatsApp Business Account ورقم أعمال مفعّل.
4. الرمز المؤقت المستخدم في البداية ينتهي سريعًا، وMeta توصي بإنشاء System User وتوليد رمز دائم مع صلاحيات `business_management` و`whatsapp_business_messaging` و`whatsapp_business_management`.
5. الإرسال من تطبيق Flutter يجب ألا يحتوي على Access Token؛ يجب أن يتم عبر Backend آمن يحتفظ بالرمز ويرفع الصورة ويرسل رسالة الوسائط.
6. الرسائل النصية الحرة مرتبطة بنافذة خدمة العميل؛ خارجها يلزم استخدام قالب WhatsApp معتمد حسب سياسات Meta.
7. رابط `wa.me` أو المشاركة المحلية لا يرسل صورة تلقائيًا عبر API؛ هو يفتح التطبيق أو قائمة المشاركة فقط.

التاريخ: 2026-08-20
اللغة: العربية
