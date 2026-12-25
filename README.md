<div align="center">

<img src="gifs/en.gif" width="800" alt="Tour of the app in seven parts: the trackpad works either way round, the problem without the app, switching sides with one click, moving and dragging, scrolling, gestures, and arranging monitors">

# Mac Accessibility Widget

**Use your Magic Trackpad either way round.**

macOS 14+ · Apple Silicon · English and Spanish

**English** · [Español](README.es.md)

</div>

Turn a Magic Trackpad 180°, so that the USB port faces you, and macOS moves everything backwards. This app fixes that: one click tells it which way round the trackpad sits, and the cursor follows your finger again.

## Features

- **Switch sides with one click.** Click the drawing of the trackpad to change between *Inverted* (USB towards you) and *Normal*. Only the external Magic Trackpad changes: the built-in trackpad and mice are left alone.
- **Everything follows your fingers.** Moving, dragging, scrolling, and the 3- and 4-finger gestures: Mission Control, App Exposé and switching desktops.
- **See that it works.** The window shows your fingers and the direction you are moving in, and checks that the cursor really follows you.
- **Arrange your monitors.** Drag them on the map, or press the button to cycle through the layouts. Your own arrangement is kept as *Default* while the app is open.
- **Only what you need.** Click the title of a section to fold it: the window remembers how you left it. The trackpad section only appears while a Magic Trackpad is connected.

## Install

You need macOS 14 or later, a Mac with Apple Silicon and the Xcode command line tools (`xcode-select --install`).

```bash
git clone https://github.com/diego-rojas-gonzalez/mac-accessibility-widget.git
cd mac-accessibility-widget
./install.sh
```

It builds the app, puts it in `~/Applications`, opens it and adds the `trackpad` command in `~/.local/bin`. It does not ask for an administrator password. Run it again to update.

Click the menu bar icon to open the window. Right-click it to quit.

### The `trackpad` command

| Command | What it does |
|---|---|
| `trackpad on` | Inverts the trackpad (USB towards you) |
| `trackpad off` | Back to normal (USB away from you) |
| `trackpad status` | Shows the mode, the trackpad and the permission |
| `trackpad setup` | Checks the permission, and asks for it only if your trackpad needs it |
| `trackpad login on` / `off` | Opens the app at login, or not |
| `trackpad uninstall` | Turns the trackpad back and removes the app, its settings and its permission |

> [!NOTE]
> The Magic Trackpad with USB-C needs no permission. If a model cannot turn its own surface after several tries, the app needs **Accessibility**, and the menu bar icon stays dimmed until it has it. Only you can grant it: `trackpad setup` opens the right place in System Settings. Run it again after every update.

## How it works

The app asks the Magic Trackpad to turn its own surface by 180°. The trackpad then reports every touch already turned, so the cursor goes the right way from the start, without jumps. When you quit the app, the trackpad goes back to normal.

If a model does not support this, the app corrects each movement after macOS makes it. That works too, but a second cursor may flash during long, fast movements, and sideways scrolling is not inverted.

## What it inverts

| | Inverted | Normal |
|---|---|---|
| Move and drag | Both axes | Same as macOS |
| Scroll | Both axes | Same as macOS |
| 3- and 4-finger gestures | Both axes | Same as macOS |

## Language

The apps open in English. To change to Spanish, choose **Español** at the top right of the window. The window changes at once, the menu bar icon follows, and the choice is remembered.

## Privacy

The app does not listen to the keyboard, and the code makes no network connections. It only saves your Normal or Inverted choice, your language, which sections are folded and a few lines of diagnostics, on your Mac.

## Limitations

- It uses macOS functions that Apple does not document to recognize the trackpad, read the fingers and turn its surface. A system update could break them.
- It has only been tried with the USB-C Magic Trackpad over Bluetooth.
- It does not open at login unless you run `trackpad login on`.

## Contributing

Issues and pull requests are welcome. Reports from other macOS versions and Magic Trackpad models are especially useful.

| Path | What it is |
|---|---|
| `main.m` | **TrackpadInverter**, the menu bar app that inverts the movements |
| `command.m` | The `trackpad` command |
| `install.sh` | Builds and installs everything |
| `visual/main.swift` | **Mac Accessibility Widget**, the window |
| `es.lproj`, `visual/es.lproj` | Spanish translations; English is in the code |
| `diagnostics/record.c` | Cursor position recorder, to look for jumps |

Before sending a change, build both apps (`./build.sh && ./visual/build.sh`) and run their tests. The first one needs a Magic Trackpad connected:

```bash
./TrackpadInverter.app/Contents/MacOS/TrackpadInverter --test
```

```bash
mkdir -p /tmp/snapshots && "./visual/Mac Accessibility Widget.app/Contents/MacOS/TrackpadVisual" --snapshot /tmp/snapshots
```

To add a language, copy both `es.lproj` folders, translate them, add the new one to the `cp` line and to `CFBundleLocalizations` in each `build.sh`, and add it to `Language` in `visual/main.swift`.
