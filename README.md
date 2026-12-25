# Mac Accessibility Widget

Use a Magic Trackpad rotated 180° on macOS, with the USB port facing you and the thin edge facing away.

It consists of two small apps:

- **TrackpadInverter**: lives in the menu bar and inverts the cursor, vertical scrolling and 3- and 4-finger gestures, only for the external Magic Trackpad. The built-in trackpad and mice are left alone.
- **Mac Accessibility Widget** (`TrackpadVisual.app`): draws the trackpad in semi-3D, shows your fingers and the direction you are moving in, and checks that the cursor follows your finger. It also arranges your monitors. Open it by clicking the menu bar icon.

## Install

Requires macOS 14 or later, a Mac with Apple Silicon and the Xcode command line tools (`xcode-select --install`).

```bash
./build.sh && ./visual/build.sh && open TrackpadInverter.app
```

Then add `TrackpadInverter.app` in System Settings > Privacy & Security > **Accessibility**. The menu bar icon stays dimmed until it has the permission. The window app does not need it.

> Every time you rebuild TrackpadInverter, remove it from Accessibility with “−” and add it again. macOS treats it as a new app. Rebuilding only the window app does not affect the permission.

## Usage

- **Click the menu bar icon:** opens the window. **Right-click:** menu with “Quit”.
- **Click the trackpad drawing:** switches between *Inverted* (USB towards you) and *Normal*.
- **Monitors:** drag them on the map, or press the button on the right to cycle through the layouts. Your own arrangement is kept as *Default* while the app is open.

## Configuration

There is only one, and it applies only to the Magic Trackpad:

| | Inverted | Normal |
|---|---|---|
| Move and drag | Both axes | Same as macOS |
| Scroll | Up and down only | Same as macOS |
| 3- and 4-finger gestures | Both axes | Same as macOS |

## Language

Both apps are available in English and Spanish and follow the language of macOS. To choose another one for a single app, add it in System Settings > General > Language & Region > **Applications**, then reopen it.

The translations are in `es.lproj` (menu bar) and `visual/es.lproj` (window).

## Limitations

- It uses macOS functions that Apple does not document to recognize the trackpad, read the fingers and invert the gestures. A system update could break them.
- A second cursor may appear during long, fast movements. `diagnostics/record.c` helps investigate it.
- It does not open automatically at login.

## Tests

With a Magic Trackpad connected:

```bash
./TrackpadInverter.app/Contents/MacOS/TrackpadInverter --test
```
