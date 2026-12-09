# Keyboard skins

Skins paint the existing iOS and Android keyboards. They cannot change key frames,
size, spacing, row order, keyboard height, fonts or font sizes, hit targets,
languages, gestures, typing, suggestions, or dictation behavior. A round key still
has the same rectangular touch target. Corner radius is clamped by the existing
key bounds. Borders are decorative and do not add padding.

## From a Figma design to a bundled option

1. Supply a Figma frame link for the skin, a display name, and light/dark variants.
   Show a character key, function key, and primary action key. Keep the existing
   keyboard geometry. Include screenshots of any special visual state.
2. Copy `template.json` to a working catalog. Map the Figma fills to `background`,
   `key`, `function`, `action`, `text`, `actionText`, and `border`. Map key corner
   radius and outline width to `surface`. Use opaque `#RRGGBB` colors. Record the
   source frame links and any design decisions in a sibling design note, not in
   the runtime catalog. Do not guess a missing dark variant.
3. Keep a stable lowercase `id` for future updates. Replace the template entry's
   name and values with the approved design. Add the entry to
   `ios/Shared/KeyboardSkins.json`, retaining `native`.
4. Run `python3 ios/scripts/keyboard-skins.py`. Both mobile builds run this check;
   unknown fields (including layout/size fields) fail the build. Android copies
   the same catalog to assets; there is no second palette to maintain.
5. Build both apps, choose **Settings → Keyboard Skin**, and inspect the preview
   and real keyboard in light and dark host fields. Verify portrait, landscape,
   compact/full modes, ordinary/action/pressed keys, candidates, voice feedback,
   contrast, and unchanged key frames. Compare screenshots with the Figma frame.
6. Ship the verified catalog with an app update. Skin selection is stored with
   keyboard preferences. Removed or unknown IDs fall back to System; preserving
   the saved ID allows it to work again if that skin returns.

The template is an authoring/test fixture. The app ships System and Aqua; see
[Aqua.md](Aqua.md) for the Figma sources and mapping. There is no remote skin download or executable
skin code. The format is deliberately closed and versioned (`schemaVersion: 3`, with versions 1 and 2 still accepted).
A maximum of 32 entries, including System, is supported.

## Paint contract

| Token | Purpose | Bounds |
|---|---|---|
| background | Keyboard surface | Opaque #RRGGBB |
| key / function / action | Ordinary, utility, primary-action key fill | Opaque #RRGGBB |
| text / actionText | Key legends and primary-action legend | Opaque #RRGGBB |
| border | Key outline | Opaque #RRGGBB |
| surface.radius | Cap corner rounding in points/dp | 0–24, clamped to cap |
| surface.borderWidth | Decorative outline in points/dp | 0–2 |
| surface.pillRadius (v2, optional) | Return and mode-switch rounding | 0–24, clamped to cap |
| palette.gradients (v2, optional) | Vertical key/function/action gradients | 2–8 opaque stops per role |

Both light and dark palettes are mandatory for custom skins. Version 2 adds an
optional `gradients` object to each palette, containing `key`, `function`, and
`action` arrays of `{ "position": 0, "color": "#FFFFFF" }` stops. Positions must
strictly increase, start at 0 and end at 1. Gradients run vertically inside the
existing cap, with no new padding. Missing gradients keep version 1 flat paint;
missing `pillRadius` uses `radius`. Recording uses flat base colors so native
metering remains visible. Version 3 adds bounded `finish` paint (below). Images, font changes and per-key overrides
remain unsupported. Extend the closed contract and both renderers together if
another design needs them.

System retains existing platform appearance, including Android dynamic colors.
Host appearance controls the palette; skin selection never overrides the host's
light/dark choice. High-contrast mode uses native colors. Native press feedback,
voice metering and red/blue dictation outcome colors remain semantic overlays.
Emoji, snippet sheets and other auxiliary panels retain native presentation; this
version styles the keyboard surface, keycaps and key legends. macOS has no on-screen
keyboard skin picker in this change.

Selection applies on the next keyboard preference refresh/session. iOS updates
key paint in place, preserving active composition and touch ownership. Selection
is an ID, not a copy of the palette. Existing settings survive migration.

## Version 3 finish paint

An optional appearance-level `finish` describes an ordinary radius override,
border opacity, background stripes, ordinary/action shadows, an inner highlight,
and an elliptical radial action fill with a top highlight. Numeric bounds are
checked by the shared build validator and both platform decoders; no files, URLs,
layout changes or code can be supplied. See the Aqua catalog entry for the exact
closed structure. A finish requires the existing gradient fallback palettes.

`emphasizeReturn` selects action paint for Return without changing its action.
`retainWhileRecording` keeps authored surface paint beneath native voice feedback.
Both flags affect paint only. Missing finish preserves version 1/2 rendering;
high-contrast mode ignores all custom paint. Each appearance can have its own
finish, so the existing dark design can remain unchanged when light is revised.
