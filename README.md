# SubWallet

A subscription manager for iPhone and iPad with a Wallet-style card fan, written in SwiftUI (iOS 17+, Liquid Glass on iOS 26).

## Features

- **Wallet**: categories fan out as cards. Touch and hold (or just drag) to slide through them with haptic detents, then release to open. Inside a category, the subscription cards work the same way, and releasing opens the detail view.
- **Add**: search 461 services with their official icons (English, Chinese, pinyin and aliases), or add a custom subscription. The brand colour fills in automatically.
- **Stats**: a ring of your subscriptions, insights, a billing calendar and a 12-month forecast.
- **Settings**: renewal reminders with a live lock-screen preview, alternate app icons, appearance, haptics, main currency with live exchange rates, archive, and JSON backup export/import.
- **Data**: everything is stored on device with SwiftData. Nothing leaves the phone except the exchange-rate request to open.er-api.com.
- **Languages**: English and Simplified Chinese (follows the system language).

## Getting the IPA

Every push runs `.github/workflows/build-ipa.yml` on a macOS runner (newest Xcode). The IPA is published in two places:

- **Releases → `latest-ipa`**: a pre-release that is replaced on every build, so it always holds the newest `SubWallet-unsigned.ipa`.
- **Actions → the run → Artifacts → `SubWallet-unsigned-ipa`**: a zip containing the same IPA.

The IPA is unsigned. Sign it with your own certificate or a sideloading tool (Sideloadly, AltStore, ESign, etc.) before installing.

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
