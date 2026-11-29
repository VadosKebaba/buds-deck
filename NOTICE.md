# Notices and credits

BudsDeck is Copyright (C) 2026 Vadym (VadosKebaba) and is licensed under the
**GNU Affero General Public License v3.0 or later** (see `LICENSE`).

The protocol work rests on three public projects. No source files or whole
functions were copied. But a few small routines are close Swift translations
of logic in Gadgetbridge and BudsLink, and two test captures are copied from
Gadgetbridge's tests. So this project is treated as a derivative work and uses
a license compatible with both: AGPL-3.0-or-later. GPLv3 §13 permits combining
GPLv3 parts with AGPLv3.

## Gadgetbridge

<https://codeberg.org/Freeyourgadget/Gadgetbridge>. AGPL-3.0-or-later.
OPPO/realme headphone support by José Rebelo and NTeditor.

- Frame format and reassembly (LEB128 length; the outer length is trusted over
  the inner one): `OppoHeadphonesSupport`. See `Frame.swift`.
- Battery entry rules (skip `0xFF`, skip an empty case reading, charge bit):
  `parseBattery`. See `OPOParse.batteryEntries`.
- Firmware string as (part, type, version) triples: `FirmwareVersionModule`.
  See `OPOParse.firmware`.
- Wear-status pairs, touch-config layout, misc/ANC payload layouts, and the
  standard ANC codes (off 01, transparency 02, levels 04/08/10/20).
- Test vectors in `OPOKitTests.swift` (`testParsesTwoConcatenatedFrames`,
  `testLEB128LengthAndBadInnerLength`) are copied from
  `OppoHeadphonesSupportTest`.

## BudsLink

<https://github.com/maniacx/BudsLink>. GPL-3.0. By maniacx.

- Command codes for EQ, custom EQ, feature switches, events, fit test,
  dual connection, and the default event subscription list (`Commands.swift`).
- Custom-EQ list layout and write payload (`OPOParse.customEQEntries`,
  `OPOBuild.customEQ`), and the rule for picking a new custom EQ ID
  (`OPOBuild.nextCustomEQID`).
- Where the noise-mode value sits in replies and events
  (`OPOParse.ancResponse` / `ancEvent`), and the fit-test result shapes
  (`OPOParse.fitResult`).
- Model data for OnePlus Buds 4 and realme Buds Air 7 Pro (ANC codes, EQ
  presets, gesture action codes) in `Profiles.swift`.

## Cracking OPOv1

Blog post <https://aasheesh.vercel.app/blog/oneplus-buds> and repo
<https://github.com/AasheeshLikePanner/cracked-oneplus-buds>. MIT.

- The BLE GATT service and characteristic UUIDs, the write-without-response
  requirement, and the handshake and register frame (token `B5 50 A0 69`).
  Only protocol constants and byte sequences were used.

## Measured on real hardware

The OnePlus Buds Pro 3 values come from Vadym's own buds (product ID
`064014`, firmware 143.143.039): the ANC code table, the wear bitfield, and
the case-battery behaviour.

This app is not affiliated with OnePlus, OPPO or realme.
