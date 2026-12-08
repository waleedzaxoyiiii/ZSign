# Installation research notes

## Feather (upstream source)

- Repository README: https://github.com/khcrysalis/Feather
- Local installer source: https://raw.githubusercontent.com/khcrysalis/Feather/main/Feather/Backend/Server/ServerInstaller.swift
- TLS/server setup: https://raw.githubusercontent.com/khcrysalis/Feather/main/Feather/Backend/Server/ServerInstaller%2BTLS.swift
- Status view model: https://raw.githubusercontent.com/khcrysalis/Feather/main/Feather/Backend/Observable/InstallerStatusViewModel.swift

Observed: Feather's installer starts an in-app Vapor server on a random port and serves manifest, icons, and the IPA itself. Its TLS setup optionally uses a configured certificate/key or selects a local address; it does not generate a universally trusted server certificate inside the shown code. Feather's project also acknowledges an external backloop.dev host for localhost with a public-CA-signed certificate. This is materially different from ZSign's current HTTP loopback file server plus remotely generated HTTPS manifest. Do not claim the two routes are equivalent or fully local without validating a trusted TLS setup and device behavior.

## Apple OTA documentation

- Apple Deployment guide, proprietary in-house app wireless distribution: https://support.apple.com/en-gw/guide/deployment/depce7cefc4d/web

Observed: Apple's documented website OTA path requires an IPA and XML manifest, download from an HTTPS website with a TLS certificate trusted by the device, app signed with a trusted certificate, and an in-house provisioning profile. The docs say first launch certificate validation requires contacting Apple's OCSP service. This means the current loopback HTTP IPA address and arbitrary profile type are not assured to meet Apple's documented website OTA conditions.

## Local provisioning profile parsing API

- Apple Security CMSDecoder docs: https://developer.apple.com/documentation/security/cmsdecodercopycontent%28_%3A_%3A%29

Observed: Although Apple documents `CMSDecoderCopyContent`, the iOS Xcode build confirmed that `CMSDecoder` symbols are unavailable in the iOS SDK. Apple TN3125 describes a provisioning profile as a property list wrapped in CMS, but explicitly warns profile format details are not API and can change.

## Provisioning profile inspection constraints

- Apple TN3125: https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles
- ProcessOne Swift parsing example: https://www.process-one.net/blog/reading-ios-provisioning-profile-in-swift/
- Apple Security framework overview: https://developer.apple.com/documentation/security

The app uses best-effort extraction of the embedded plist to check metadata, expiration, certificate membership, and Bundle ID authorization. It does not independently verify the CMS signature or Apple trust chain. The app also does not claim to verify this phone's UDID registration; its UI reports profile device scope and registered-device count only.


## Bundle ID authorization and ZSign entitlement investigation

- Apple TN3125, provisioning-profile `application-identifier` structure and wildcard behavior: https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles
- Apple QA1713, wildcard App IDs must end with `*`; an explicit App ID authorizes one exact Bundle ID: https://developer.apple.com/library/archive/qa/qa1713/_index.html
- Apple QA1879, App ID Prefix must match between app signature and embedded profile; a wildcard applies to compatible Bundle ID suffixes but the prefix must match: https://developer.apple.com/library/archive/qa/qa1879/_index.html
- Apple TN2311, legacy App ID prefixes can differ from Team ID: https://developer.apple.com/library/archive/technotes/tn2311/_index.html
- ZSign source repository and pinned submodule revision: https://github.com/khcrysalis/Zsign-Package/tree/c4ba9da4283031c07efa03bce42c4b8602d22e73

Observed: The app's first-period split extracts the App ID prefix from `application-identifier`; it does not assume that the prefix equals Team ID. Apple's docs support that distinction. The existing validator's exact comparison and trailing-asterisk prefix matching conform to the documented explicit/wildcard pattern for a concrete Bundle ID, so the reported pair `org.spotube.spo-tube` vs `app.cassava426.copper3226` is not evidence of false rejection: if those are the actual profile and IPA values, the profile does not authorize the IPA ID.

A separate signing defect was confirmed in pinned ZSign source. `ZSignAsset::Init` reads the profile's `Entitlements.application-identifier` and defaults the signing entitlements to the entire profile entitlement dictionary. `customIdentifier` rewrites the app's Info.plist and code-directory identifier, but does not rewrite the application-identifier in the signed entitlements. With a wildcard profile, that can leave a wildcard authorization pattern in the app's signature instead of the concrete selected Bundle ID. Apple TN3125 distinguishes profile allowlist patterns from entitlements claimed by the app and says wildcard strings do not belong in the app signature. The app now writes a temporary entitlement plist using the prefix extracted from the profile's own application-identifier and the user-selected, validated Bundle ID; matching keychain wildcard groups are concretized while unrelated wildcard groups are not claimed.

The imported profile itself was not available during this investigation. Therefore its real entitlement values, CMS integrity, and whether it authorizes the user's actual identifier could not be independently confirmed. The current parser still extracts the readable XML plist from the CMS-wrapped file and does not independently verify Apple's CMS signature/trust; Apple warns that provisioning-profile internals are not a stable API.


## مقارنة فعلية لمسار التوقيع مع Feather وتصحيح تضمين البروفايل

- Feather `SigningHandler.swift`: https://raw.githubusercontent.com/khcrysalis/Feather/main/Feather/Utilities/Handlers/SigningHandler.swift
- Feather `ZsignHandler.swift`: https://raw.githubusercontent.com/khcrysalis/Feather/main/Feather/Utilities/Handlers/ZsignHandler.swift
- إصدار ZSign المضمّن في المشروع: https://github.com/khcrysalis/Zsign-Package/tree/c4ba9da4283031c07efa03bce42c4b8602d22e73
- Apple TN3125: https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles

النتيجة المهمة: Feather لا يستخدم محرك توقيع مختلفاً هنا؛ `ZsignHandler.sign()` يستدعي ZSign مباشرة. لكنه يأخذ ملف البروفايل وP12 من `Storage.shared.getFile(..., from: cert)`، أي من زوج الشهادة الذي اختاره، ويمرر `removeProvision: !_options.removeProvisioning`. أما تطبيقنا فيحتفظ بملف P12 وملف بروفايل نشطين بشكل مستقل، ثم يمرر `profileURL` نفسها مباشرة إلى فاحص البروفايل وZSign؛ لا يوجد في هذا المسار اختيار خفي لبروفايل آخر. لذلك يمكن أن يستخدم Feather بروفايلاً مقترناً بالشهادة مختلفاً عن البروفايل المستورد حالياً في تطبيقنا، حتى لو كانت الشهادة نفسها. UUID و`application-identifier` الظاهران في التشخيص الجديد يحددان الملف المستخدم فعلياً، ولا يمكن استنتاج تساوي الملفين من تساوي الشهادة وحده.

مصدر Bundle ID في تطبيقنا هو `CFBundleIdentifier` من `Info.plist` داخل IPA عند الاستيراد، أو القيمة التي اختارها المستخدم لاحقاً في إعدادات المشروع. التحقق المسبق يطبق على القيمة المختارة قبل استدعاء ZSign. بالتالي رسالة المثال `org.spotube.spo-tube` مقابل `app.cassava426.copper3226` صادرة من فاحص التطبيق وليست رفضاً من محرك ZSign؛ إذا كانت هذه هي قيم البروفايل وIPA الفعلية، فالملف المحدد لا يسمح بذلك المعرف. لم نغيّر القيمة أو نعطّل الفحص. الآن تعرض الإعدادات UUID البروفايل، و`ApplicationIdentifierPrefix`، و`TeamIdentifier`؛ كما يذكر خطأ الرفض اسم البروفايل وكل هذه القيم صراحة. لا يساوي التطبيق بين App ID Prefix وTeam ID، اتساقاً مع TN3125 ودعم البادئات القديمة.

عُثر أيضاً على خطأ منفصل لكنه حاسم بعد اجتياز التحقق: في revision المثبت من ZSign، `SignFolder` يحذف `embedded.mobileprovision` أولاً، ثم يكتبه مجدداً فقط عندما تكون قيمة `bRemoveProvision` هي `true`. كان تطبيقنا يمرر `false`، ولذلك كان هذا الفرع يحذف البروفايل المختار بدلاً من تضمينه. Feather يمرر القيمة المعكوسة لإعداد الإزالة، ما يؤدي إلى `true` عند عدم طلب إزالة البروفايل. أصلح التطبيق ذلك بتمرير `true` وفق السلوك الفعلي للمصدر، ثم يقارن بايتات `Payload/<App>.app/embedded.mobileprovision` مع الملف الذي اختاره المستخدم ويوقف العملية إن اختلفا. هذا إصلاح لمسار التضمين بعد التوقيع، وليس تفسيراً لرسالة عدم السماح السابقة التي تحدث قبل استدعاء ZSign.

كان ZSign يعيد استخدام Entitlements البروفايل الافتراضية، بينما Feather يمكنه إنشاء ملف Entitlements عند تفعيل `mergeEntitlements`: يقرأ قيم البروفايل، ويستخرج TeamIdentifier منفصلاً، ويعالج wildcard للتطبيق المختار. تطبيقنا السابق يكتب Entitlements ملموسة لـBundle ID المسموح به باستخدام App ID Prefix المستخرج من `application-identifier`، وهذا الإصلاح السابق باقٍ كما هو.
