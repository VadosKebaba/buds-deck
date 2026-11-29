# BudsDeck

An iPhone app for **OnePlus Buds Pro 3** (and related OnePlus / OPPO / realme earbuds) that does the HeyMelody jobs: noise-control modes and strength, EQ presets, custom 6-band EQ, gestures, game mode, spatial audio, dual connection, find-my-buds, fit test, battery.

It is built as an **unsigned IPA** for [LiveContainer](https://github.com/LiveContainer/LiveContainer). LiveContainer re-signs it with its own certificate, and its host app already has the Bluetooth permission and `bluetooth-central` background mode that this app needs.

## Install

1. On the iPhone, sign in to github.com in Safari (the repo is private), then download `BudsDeck.ipa` from <https://github.com/VadosKebaba/buds-deck/releases/latest>.
2. In Files, tap the IPA, then **Share → LiveContainer**. Or open LiveContainer, tap **+** and pick the IPA.
3. Launch BudsDeck from LiveContainer. Allow Bluetooth when asked. The prompt names LiveContainer.
4. Pair the buds in **Settings → Bluetooth** as usual and take them out of the case.
5. In BudsDeck, tap **Find my earbuds** and pick your buds. After the first time, it reconnects on its own.

## How it works

iOS doesn't let apps open the Bluetooth Classic (RFCOMM) channel the Android app uses. The buds also expose the same control protocol over **Bluetooth LE GATT**, and that is the route HeyMelody's iOS version takes. BudsDeck uses that route:

| | UUID |
|---|---|
| Service | `0000079A-D102-11E1-9B23-00025B00A5A5` (0x079A is OPPO's Bluetooth company ID) |
| Write (no response) | `0100079A-D102-11E1-9B23-00025B00A5A5` |
| Notify | `0200079A-D102-11E1-9B23-00025B00A5A5` |

Frames: `AA <len LEB128> 00 00 <cmd LE16> <seq> <payloadLen LE16> <payload>`. A response is the command with bit 15 set. On BLE the app sends handshake `0x0100`, then a legacy register frame `0x8500 00 B5 50 A0 69`, then subscribes to events (`0x0205`), and then reads all state.

Everything protocol-related lives in `Packages/OPOKit` (pure Swift, unit-tested on Linux and macOS). The app target is just CoreBluetooth plus SwiftUI.

## When something doesn't work

Noise-control codes differ between models. The app picks the table from the product ID the buds report. It knows the OnePlus Buds Pro 3 (`064014`, measured: off `01`→`0x0008`, transparency `04`→`0x0100`, Max `10`, Moderate `20`; Mild `40` and Adaptive `80` are inferred from the Buds 4). It also knows the OnePlus Buds 4, and it falls back to the standard OPPO table for anything else. If the mode shown on the Buds tab is wrong:

1. Open **Lab**. Change noise modes with the stem gesture and watch **Noise mode (raw)**.
2. Note which raw value belongs to which mode, or just **Copy log** / share it.
3. That's enough to add a Buds Pro 3 table.

The **Lab** tab also has handshake toggles, framed and raw command sending, a read-only query probe, the GATT table, and a full TX/RX log.

## Build

CI does this: `.github/workflows/build.yml` runs on `macos-15`, runs the OPOKit tests, generates the Xcode project with XcodeGen, builds unsigned for `iphoneos`, zips `Payload/BudsDeck.app` into `BudsDeck.ipa`, and publishes it as the `latest` release.

Locally on a Mac:

```sh
brew install xcodegen && xcodegen generate && open BudsDeck.xcodeproj
```

Protocol tests on any machine with Swift: `swift test --package-path Packages/OPOKit`.

## License and credits

BudsDeck is free software under the **GNU AGPL v3.0 or later** (`LICENSE`). Parts of its protocol code are adapted from GPL/AGPL projects, so the whole app carries a compatible license. `NOTICE.md` lists exactly what came from where:

- [Gadgetbridge](https://codeberg.org/Freeyourgadget/Gadgetbridge) (AGPL-3.0-or-later): OPPO/realme headphone support (framing, battery, firmware string, ANC, touch config), plus two test captures.
- [BudsLink](https://github.com/maniacx/BudsLink) (GPL-3.0): EQ, custom EQ, feature switches, events, fit test, OnePlus Buds 4 codes.
- [Cracking OPOv1](https://aasheesh.vercel.app/blog/oneplus-buds) ([repo](https://github.com/AasheeshLikePanner/cracked-oneplus-buds), MIT): the BLE GATT characteristics and handshake.

This app is not affiliated with OnePlus, OPPO or realme.
