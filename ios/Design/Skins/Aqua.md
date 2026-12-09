# Aqua — first custom skin

Both appearances implement Marcus's finished December 6 design: pearl-gray
beveled keys, fine horizontal pinstripes, and a glossy black Return key. The stable
`aqua` option remains in Settings → Keyboard Skin, so saved selections keep working.
Marcus chose the new silver design for both light and dark mode. Native auxiliary
controls use dark ink on the silver surface even when the host requests dark mode.

## Figma sources

- [Finished light section](https://www.figma.com/design/OQL9debRkSqot7KZSiWwsU/Marcus-Playground?node-id=1528-11667)
- [Default preview](https://www.figma.com/design/OQL9debRkSqot7KZSiWwsU/Marcus-Playground?node-id=1542-15070)

The revised section contains default, clipboard, emoji and dictating frames.
Background instances still use the shared surface components. The number/symbol
keyboard in the app uses the same surface roles, preserving its native layout.
No Figma edits are needed to implement this revision.

## Paint mapping

Both apps bundle `ios/Shared/KeyboardSkins.json`; there is no second Android palette.
Schema 3 adds bounded `finish` paint to an appearance. All original key frames,
layout, typography, hit targets, typing and gestures remain native.

- `1528:12265`: neutral #EAEAEA base. Its child `1542:14205` repeats a 1 pt black
  line at 4% opacity every 4 pt. These are decorative stripe dimensions, not key spacing.
- `1528:12259` / `1528:12260`: white base with black 14% → 6% shading, reaching the
  second stop at 0.5435211062. Flattened opaque colors: #DBDBDB → #F0F0F0.
- Ordinary radius 11 pt/dp; pill radius clamps to half the unchanged key bounds.
- Inside border: black at 38%, 1 pt/dp. Ordinary shadow: black 19%, blur 1, y=1.
- Inner highlight: white 65%, blur 1, y=2, clipped inside the cap.
- `1528:12262`: black Return, elliptical radial #7D7D7D → black; Figma transform
  maps to center (0.5, 1), radius (1.014088617, 1), stops 0.0529064797 and 0.5625346303.
- `1542:24694`: white 70% → transparent top shine, inset 2, height 22/43 of the cap.
- Clipboard capsules use the same ordinary finish with their existing 16 pt radius.
- Return shadow: black 19%, blur 4, y=2. Legends retain #172C45 / white.

The silver finish emphasizes every Return visually, including plain newline;
it does not change the host's Return action. Its bevel stays during dictation as
shown in the supplied recording preview. Native white metering and red/blue
cancel/send outcome paint remain above or replace the skin. Functional Delete
and Return controls retain native discoverability. High contrast uses System paint.

UIKit and Android draw the same bounded vector paint into cached key surfaces;
the cache has a 24 MB limit. Shadows extend visually only, without adding layout
padding or hit areas. No screenshots or remote image URLs are used at runtime.

## Update workflow

Supply the revised Figma section link. Read its shared surface masters and legend
colors, update the same stable catalog ID, validate with
`python3 ios/scripts/keyboard-skins.py`, then build and inspect the native keyboard.
The closed schema rejects layout/size/font/gesture fields. New effects require
matching validation and rendering support on both platforms. Figma changes enter
installed apps through a new build; there is no live download or executable skin.
