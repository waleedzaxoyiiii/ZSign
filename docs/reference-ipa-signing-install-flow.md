# مرجع مسار التوقيع والتثبيت لملف ZSign OTA

هذا الملف يحفظ طريقة العمل في ملف IPA المرجعي الذي حدده المستخدم، حتى يُقارن به أي تعديل مستقبلي ولا يُفقد مسار التوقيع والتثبيت.

## هوية ملف المرجع

- الاسم: `ZSign-unsigned.ipa`
- SHA-256: `fa85faad15f92ad9833ce2c076523572b0c987822f347f0de21a59c24cde27bd`
- المسار في مساحة العمل عند الفحص: `/home/ubuntu/upload/ZSign-unsigned.ipa`
- يطابق بايتياً الملف المحفوظ سابقاً في `ZSign-ota-prompt-unsigned/ZSign-unsigned.ipa`.
- Bundle ID لتطبيق ZSign نفسه: `com.zsign.app`، والحد الأدنى لـiOS: `16.0`. ملف IPA هذا غير موقع ولا يحتوي `embedded.mobileprovision`.
- وفق ترتيب النسخ المحفوظة في مساحة العمل، هو بناء OTA prompt الذي جاء بعد builds: البداية، Native Picker، Crash Fix، حفظ/حذف الهوية، وDirect Install. من المرجح أن شجرته تطابق commit `29407b8` (`Replace pairing install flow with iOS OTA prompt`) الذي سبق بناءه زمنياً. لا يضم الـIPA رقم الإصدار أو commit hash، لذا فالـcommit ارتباط زمني ومصدري مرجح، وليس إثباتاً تشفيرياً لنسخة المصدر.

## كيف تعامل هذا الإصدار مع P12 والبروفايل

1. يختار المستخدم P12 وProvisioning Profile كملفين مستقلين عبر منتقي الملفات.
2. التطبيق يتحقق من امتداد كل ملف (`.p12` أو `.mobileprovision`) وينسخه إلى `Application Support/ZSign/Credentials` مستخدماً `NSFileCoordinator` وsecurity-scoped access.
3. يحفظ مساري الملفين في `UserDefaults`، ويعيد فتح الملفين عند تشغيل التطبيق إذا كان المسار ما زال صالحاً.
4. يحمي مجلد الاعتمادات والملفين بآلية حماية الملفات في iOS، ويستبعدهما من النسخ الاحتياطي.
5. كلمة مرور P12 تحفظ في iOS Keychain تحت خدمة `com.zsign.app.signing-identity` والحساب `p12-password`، وبصلاحية `AfterFirstUnlockThisDeviceOnly`. حذف الهوية يمسح مساري الملفين وكلمة المرور.
6. الملف المرجعي لا يقرأ شهادة X.509 من P12 ولا يعرض انتهاءها ولا يقارن شهادة P12 مع `DeveloperCertificates` في البروفايل. هو يمرر مسار P12 وكلمة المرور إلى ZSign، ويترك للمحرك فك PKCS#12 والتحقق اللازم للتوقيع. ويمرر مسار البروفايل المستورد نفسه؛ لذلك لم يكن هناك اختيار مخفي لبروفايل آخر.
7. P12 والبروفايل منفصلان في التخزين، وليسا CertificatePair مرتبطاً ببعضهما تلقائياً. نجاح اعتماد المستخدم على الملف نفسه في تطبيق آخر لا يثبت أن البروفايل المستورد هنا هو البروفايل ذاته.

## تسلسل التوقيع في المرجع

- يفك `IPAProcessor.sign` ملف IPA مؤقتاً ويحدد التطبيق داخل `Payload`.
- يمرر إلى `Zsign.sign` مسار التطبيق، ومسار `.mobileprovision` النشط، ومسار P12 النشط، وكلمة مرور P12. يمرر `adhoc: false`، فلا يستخدم توقيعاً بديلاً.
- كان الاستدعاء يمرر أيضاً `removeProvision: false`، ويمرر completion غير حاجز. النسخة الحالية تعيد استخدام هذين الخيارين المرجعيين، ولا توقف التوقيع بفحص مسبق للشهادة أو للبروفايل.
- بعد نجاح ZSign، يعيد التطبيق تغليف مجلد العمل إلى `Signed-<اسم IPA>.ipa`.

في مصدر محرك Zsign المثبت، تُحذف `embedded.mobileprovision` أثناء التوقيع، ولا يعاد تضمين البروفايل المحدد إلا إذا كانت `removeProvision` تساوي `true`. لذلك يطابق التطبيق الآن استدعاء المرجع كما طلب المستخدم، لكن كود المحرك الحالي يجعل تضمين البروفايل غير مضمون بهذا الخيار. اجتياز CI لا يختبر توقيعاً ببيانات المستخدم أو تثبيت IPA على iPhone.

## طريقة تسليم التطبيق إلى iOS

1. يبدأ التطبيق خادماً TCP/HTTP مؤقتاً مربوطاً حصراً على `127.0.0.1` ومنفذ عشوائي، مع مسار token عشوائي لرابط `app.ipa`.
2. الخادم يقرأ IPA الموقّع من مخزن التطبيق الخاص، ويدعم `GET` و`HEAD` وطلبات byte-range. لا يُرفع محتوى IPA إلى خدمة manifest.
3. يرسل التطبيق metadata (Bundle ID والاسم والنسخة ورابط loopback المؤقت) إلى مولّد manifest عبر HTTPS عند `api.palera.in/genPlist`، ثم يتحقق أن الاستجابة plist صالحة وأن رابط IPA هو رابط loopback المتوقع.
4. يكوّن التطبيق رابط `itms-services://?action=download-manifest&url=...` ويفتحه عبر `UIApplication.shared.open`.
5. iOS يعرض مسار التثبيت/الموافقة النظامي. بقاء الخادم مؤقتاً مدعوماً بـ`beginBackgroundTask`، ويتوقف الخادم بعد تسليم الملف أو انتهاء المهمة الخلفية. وصول طلب كامل يعني أن iOS استلم البايتات فقط؛ لا يثبت وحده أن النظام أكمل تثبيت التطبيق.

## ما يجب الحفاظ عليه وما تحسن منذ المرجع

الحفاظ على نقل IPA محلياً من الخادم المؤقت إلى iOS عبر manifest و`itms-services` هو جوهر طريقة التنزيل في المرجع. كما يجب تمرير ملفي P12 والبروفايل النشطين نفسيهما إلى ZSign، وعدم استبدال Bundle ID أو تعطيل متطلبات النظام.

التطبيق الحالي يحافظ على شاشة إدارة الشهادات والميزات الجديدة، لكنه يمرر P12 والبروفايل وكلمة المرور مباشرة إلى ZSign كما في المرجع؛ ولا يرفض Bundle ID قبل التوقيع ولا يستبدله بصمت. بعد نجاح ZSign يستخدم مسار loopback وmanifest و`itms-services` نفسه لفتح التثبيت في iOS.

تنجح عملية فتح واجهة التثبيت في iOS كخطوة منفصلة عن إتمام النظام للتثبيت؛ التطبيق لا يدّعي تأكيداً لا يستطيع iOS إرساله إليه.

## مصدر الشيفرة المرجعية

- Commit المقترح للشجرة: [`29407b8`](https://github.com/zaxoyiiiiii/ios-ipa-signer/commit/29407b8) — `Replace pairing install flow with iOS OTA prompt`.
- مسارات التنفيذ: `ZSignApp/SignerStore.swift`, `ZSignApp/IPAProcessor.swift`, `ZSignApp/LocalInstallServer.swift`, `ZSignApp/OTAInstallManifest.swift`.
- مرجع محرك التوقيع المثبت في submodule: [Zsign-Package revision c4ba9da](https://github.com/khcrysalis/Zsign-Package/tree/c4ba9da4283031c07efa03bce42c4b8602d22e73).
