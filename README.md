# ZSign for iOS

ZSign is a SwiftUI IPA signing and on-device installation app. The maintained iOS source is in `ZSignApp/`; XcodeGen configuration is in `project.yml`, with the signing engine pinned as the `Zsign` submodule.

The previous `ZSign-Phase2.zip` upload is retained in the repository, but the build workflow now builds and tests the real source tree instead of extracting that prototype archive.

## Build

Open the project with Xcode after generating it using XcodeGen:

```sh
xcodegen generate --spec project.yml
xcodebuild -resolvePackageDependencies -project ZSign.xcodeproj -scheme ZSignApp
```

GitHub Actions runs the unit tests and packages an **unsigned** iOS IPA as a build artifact. An unsigned IPA is not installable on an iPhone until it is signed with a valid identity and provisioning profile.

## Latest IPA

Download [ZSign 1.1.10 (17) — unsigned IPA](https://github.com/waleedzaxoyiiii/ZSign/releases/download/v1.1.10/ZSign-1.1.10-17-unsigned.ipa) from Releases.

## Signing and installation flow

P12 and provisioning-profile import, password storage in iOS Keychain, the ZSign invocation, and the loopback-server/OTA-manifest/`itms-services` iOS handoff are maintained in the existing signing implementation. The app validates the selected Bundle ID against the actual profile and never changes the user's chosen identifier silently.
