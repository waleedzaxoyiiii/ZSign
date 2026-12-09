# ZSign for iOS

ZSign is a SwiftUI IPA signing and on-device installation app. The maintained iOS source is in `ZSignApp/`; XcodeGen configuration is in `project.yml`, with the signing engine pinned as the `Zsign` submodule.

**Latest IPA:** [Download ZSign 1.1.12 (19) — unsigned IPA](https://github.com/waleedzaxoyiiii/ZSign/releases/download/v1.1.12/ZSign-1.1.12-19-unsigned.ipa) · [Release notes](https://github.com/waleedzaxoyiiii/ZSign/releases/tag/v1.1.12)

The CI-generated IPA is unsigned and cannot be installed until signed with a valid identity and provisioning profile.

The previous `ZSign-Phase2.zip` upload is retained in the repository, but the build workflow now builds and tests the real source tree instead of extracting that prototype archive.

## Build

Open the project with Xcode after generating it using XcodeGen:

```sh
xcodegen generate --spec project.yml
xcodebuild -resolvePackageDependencies -project ZSign.xcodeproj -scheme ZSignApp
```

GitHub Actions runs the unit tests and packages an unsigned iOS IPA as a build artifact.

## Signing and installation flow

The app passes the selected P12, provisioning profile, password, and chosen Bundle ID directly to Zsign. It does not preflight profile authorization or silently replace the chosen Bundle ID. The certificate-management and app-customization features remain available.

The installation handoff uses the local IPA server, manifest, and `itms-services` URL. iOS handles the final installation after the system prompt. The app cannot confirm that iOS completed installation.

## Pinned Zsign profile behavior

The current Zsign source removes `embedded.mobileprovision` during signing and writes the selected profile back only when `removeProvision` is `true`. This release preserves the reference call with `removeProvision: false`, as requested. CI tests and the unsigned IPA do not verify profile embedding or on-device installation.
