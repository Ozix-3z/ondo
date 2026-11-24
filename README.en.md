# Ondo

[Português](README.md) · **English**

Animated wallpaper for macOS 13+: GIF, animated PNG (APNG), WebP, animated HEIC, MP4, MOV and M4V. Lives in the menu bar, no Dock icon. Runs on Apple Silicon and Intel. Follows the Mac's language (Portuguese or English).

## Install

Download `Ondo-X.Y.Z.dmg` from the [Ozix releases](https://github.com/Ozix-3z/releases/releases) and drag it to Applications. On first launch macOS warns it can't verify the app (it isn't notarized): open it from System Settings › Privacy & Security › Open Anyway. After that the app updates itself (menu › Check for Updates…).

## Use

The first time, a welcome window helps you choose the wallpaper (a file or a folder) and turn on "Open at login". After that, Ondo lives in a menu bar icon.

- **Choose File…** (⌘O) applies to all displays. You can also drag a file onto the menu bar icon or the app icon, or run `open -a Ondo file.mp4`. Dragging a **folder** onto the menu bar icon makes it the collection.
- **Recents**, **Displays** (a different file per display), **Remove Wallpaper**, **Pause / Resume** (⌘P, or ⌥-click the icon).

**Settings** (⌘,):

- **General:** open at login, automatic updates.
- **Display:** scaling (Fill, Fit, Stretch, Center), sync displays, use a still frame on the lock screen.
- **Collection:** a folder that changes on its own, every interval (5 min to 1 day) or through the day, optionally shuffled. Changes use a crossfade, don't go into Recents and don't happen during pauses. Choosing a file by hand turns it off.
- **Pauses:** app in focus, video playing, music playing, on battery, low battery, Reduce motion on, Mac hot. Always pauses when the screen is locked, the Mac or display sleeps, the screen saver runs, Low Power Mode is on, or windows cover the display.
- **Performance:** video frame rate (15, 24, 30 or Original) and fit to screen size (videos larger than the screen, or with more fps than chosen, get a lighter copy once, in the background); optimize large GIFs (off: saves memory but costs CPU); the optimized copies cache; Ondo's own CPU, paused time and memory over the last hour.
- **About:** version and **Copy Diagnostics** for bug reports.

## Build

Needs the Command Line Tools or Xcode (Swift 5.9+).

```bash
./build.sh
```

## Test

```bash
scripts/smoke.sh
```

Also: `scripts/screenshots.sh` (photos of every Settings tab, both languages), `python3 scripts/strings.py --check` (every Portuguese text has an English translation), `scripts/bench.sh file…` (CPU, memory, GPU and energy per scenario).

Translations live in `Resources/en.lproj/Localizable.strings`; the key is the Portuguese text from the code.

## Remove

1. In the menu, choose **Remove Wallpaper** to bring back your original wallpaper. Then turn off **Open at login** (Settings › General) and **Quit**.
2. Delete the app, its settings and generated files:

```bash
rm -rf /Applications/Ondo.app ~/Library/Application\ Support/Ondo ~/Library/Caches/app.ondo.Ondo
defaults delete app.ondo.Ondo
```
