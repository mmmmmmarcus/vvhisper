# vvhisper website

The official site: one static page, no build step.

```
website/
  index.html      content and keyboard illustration
  styles.css      tokens, light/dark themes, layout
  assets/         paint texture and icons derived from the app's resources
```

Preview locally:

```bash
python3 -m http.server 8000 --directory website
```

Then open http://localhost:8000. Opening `index.html` directly also works.

The page introduces the mobile IME and links to the two platform guides.
The Mac app is archived. Do not point download buttons at legacy releases.

## Regenerating assets


The texture and icons are downsized copies of files in `macos/`:

```bash
sips -s format jpeg -s formatOptions 62 -Z 1400 macos/Resources/OnboardingSky.png --out website/assets/paint-sky.jpg
sips -Z 256 macos/vvhisperAppIcon.png --out website/assets/icon-256.png
sips -Z 180 macos/vvhisperAppIcon.png --out website/assets/apple-touch-icon.png
sips -Z 64  macos/vvhisperAppIcon.png --out website/assets/favicon.png
```
