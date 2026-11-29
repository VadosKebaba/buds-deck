# BudsDeck

iPhone app for OnePlus Buds Pro 3 and related OnePlus/OPPO/realme buds: noise control, EQ presets, custom 6-band EQ, gestures, feature toggles, battery. It ships as an unsigned IPA for [LiveContainer](https://github.com/LiveContainer/LiveContainer).

**Tested on:** OnePlus Buds Pro 3 (fw 143.143.039), iPhone 16e.

## Install

1. Download `BudsDeck.ipa` from the [latest release](https://github.com/VadosKebaba/buds-deck/releases/latest).
2. Open it with LiveContainer (Share → LiveContainer, or **+** inside LiveContainer).
3. Pair the buds in iOS Settings and take them out of the case. Then tap **Find my earbuds** in BudsDeck.

## How it works

iOS apps can't use the classic Bluetooth channel the Android app uses. So BudsDeck speaks the same protocol over Bluetooth LE GATT:

- service `0000079A-D102-11E1-9B23-00025B00A5A5`
- write `0100079A-…`
- notify `0200079A-…`

The protocol code lives in `Packages/OPOKit` (pure Swift, unit-tested).

## Noise-control codes

Codes differ by model, so the app picks a table by product ID. For the Buds Pro 3 (`064014`) every code is measured:

| Mode | Code |
|---|---|
| Off | `01` |
| Transparency | `04` |
| Adaptive | `80` |
| Max | `10` |
| Moderate | `20` |
| Mild | `40` |

It also has a table for the OnePlus Buds 4. Any other model gets the standard OPPO codes.

Wrong mode shown? In **Lab**, switch modes with the stem gesture, watch **Noise mode (raw)**, then tap **Copy log**. That's enough to add a table for your model — open an issue with the log.

## Build

CI (`.github/workflows/build.yml`) runs the tests, builds the unsigned IPA, and publishes it as the `latest` release.

- On a Mac: `brew install xcodegen && xcodegen generate`
- Tests: `swift test --package-path Packages/OPOKit`

## License

AGPL-3.0-or-later. Protocol work is adapted from [Gadgetbridge](https://codeberg.org/Freeyourgadget/Gadgetbridge) (AGPL-3.0), [BudsLink](https://github.com/maniacx/BudsLink) (GPL-3.0) and [Cracking OPOv1](https://aasheesh.vercel.app/blog/oneplus-buds) (MIT). See `NOTICE.md` for details. Not affiliated with OnePlus, OPPO or realme.
