# SubWallet

A subscription manager for iPhone and iPad with a Wallet-style card fan, written in SwiftUI (iOS 17+, Liquid Glass on iOS 26).

## Features

- **Wallet**: categories fan out as cards. Touch and hold (or just drag) to slide through them with haptic detents, then release to open. Inside a category, the subscription cards work the same way, and releasing opens the detail view.
- **Due dates**: enter the next due date; SubWallet works out when the current period started and keeps every later due date going (month-end dates such as the 31st don't drift).
- **Add**: search 461 services with their official icons (English, Chinese, pinyin and aliases), or add a custom subscription. The brand colour fills in automatically.
- **Stats**: a ring of your subscriptions, insights, a billing calendar and a 12-month forecast.
- **Settings**: renewal reminders with a live lock-screen preview, alternate app icons, appearance, haptics, main currency with live exchange rates, archive, and JSON backup export/import.
- **Data**: everything is stored on device with SwiftData. Nothing leaves the phone except the exchange-rate request to open.er-api.com.
- **Languages**: English and Simplified Chinese (follows the system language).

## Android

`android/` holds the native Android version (Kotlin + Jetpack Compose, Android 9+): wallet, add and edit with the same 461-service catalog, due dates, reminders, stats, multi-currency, JSON backup, sync through your own server, and in-app updates. It uses the same backup format and the same end-to-end encrypted sync as the iOS app, so iPhone, iPad and Android devices can share one server and key (`CompatTest` checks this against CryptoKit's format). Voice quick add and Wi‑Fi sync are iOS-only for now.

**Install**: download `SubWallet.apk` from the `latest-apk` release on the phone and open it (allow installing from your browser when Android asks). Later builds are offered inside the app under Settings → Version.

**Builds**: `.github/workflows/build-apk.yml` runs the compatibility tests and builds a release APK on every Android change. It publishes only when the signing key is set as repository secrets, because every update must be signed with the same key to install over the previous one:

| Secret | Value |
|---|---|
| `SW_KEYSTORE_BASE64` | the keystore file, base64-encoded |
| `SW_KEYSTORE_PASSWORD` | keystore password |
| `SW_KEY_ALIAS` | key alias |
| `SW_KEY_PASSWORD` | key password |

Keep a copy of the keystore and its password somewhere safe; without them nobody can install a newer build over an existing one.

**Building locally**: install the Android SDK (platform 36), then `cd android && ./gradlew assembleDebug`.

## Getting the IPA

Every push runs `.github/workflows/build-ipa.yml` on a macOS runner (newest Xcode). The IPA is published in two places:

- **Releases → `latest-ipa`**: a pre-release that is replaced on every build, so it always holds the newest `SubWallet-unsigned.ipa`.
- **Actions → the run → Artifacts → `SubWallet-unsigned-ipa`**: a zip containing the same IPA.

The IPA is unsigned. Sign it with your own certificate or a sideloading tool (Sideloadly, AltStore, ESign, etc.) before installing.

**In-app updates**: each build carries its CI run number as the build number and publishes `update.json` in the same release. SubWallet checks it when it opens; under Settings → Update it shows what's new, downloads the new IPA and opens the share sheet so you can hand it to your signing app and install it over the current version (same Bundle ID keeps your data).

## iCloud sync between iPhone and iPad

SubWallet picks the sync method from how the IPA was signed:

- **Signed with iCloud (CloudKit) access**: requires a paid Apple Developer account. Data syncs automatically through CloudKit, and everything already in iCloud is added on a new device the first time it launches. To set it up:
  1. In the developer portal, create the iCloud container `iCloud.app.subwallet.SubWallet`. You can use another name, but it must be `iCloud.<your bundle id>` or contain "SubWallet"; containers with any other name are ignored, because profiles from shared certificates often carry other apps' containers.
  2. Turn on iCloud (CloudKit) and Push Notifications for your App ID.
  3. Sign with a profile that includes them, using `SubWallet-iCloud.entitlements` from the release (edit the container id if you used your own).

  The app reads its own signature at launch and uses whichever container you signed it with.
- **Signed with iCloud Documents or iCloud key-value storage** (some signing tools add these): syncs automatically through that channel, with no setup.
- **Settings → iCloud Sync → Signing Details** lists what the installed build was signed with (App Groups, iCloud containers, services, push), with a button to copy it.
- **Any other signing** (free Apple ID, sideloading tools, third-party certificates): open Settings → iCloud Sync → **Choose iCloud Drive Folder…**, and pick the same folder on each device. SubWallet keeps a `SubWallet Sync.json` file there and merges it when the app opens and after every change. Everything already in the folder is added automatically. Within each record, the newest edit wins, and deletions sync too.

- **Your own server**: run the tiny sync server in `server/` (Docker or plain Python 3) and connect to it under Settings → Your Server. Data is end-to-end encrypted on the device; the server only stores ciphertext. See `server/README.md`.
- **Wi‑Fi**: devices paired with the same code sync whenever both are open on the same network.

## Building locally

```bash
brew install xcodegen
xcodegen generate
open SubWallet.xcodeproj
```

## Layout

- `project.yml`: XcodeGen project definition
- `SubWallet/Model`: SwiftData model, billing maths, aggregation
- `SubWallet/Services`: exchange rates, reminders, service catalog, backup
- `SubWallet/Views`: Wallet (fan, scrub physics, transitions), Add, Stats, Settings
- `SubWallet/Resources`: icon sprite (`ServiceIcons.webp`), catalog (`services.json`), asset catalog, localizations
