# Mirroring with scrcpy

Mirroring shows the TV in a window on the PC that you control with the mouse and keyboard.
It uses [scrcpy](https://github.com/Genymobile/scrcpy) (Apache 2.0).

## Setup

1. Download the Windows release (`scrcpy-win64-vX.Y.Z.zip`) from the
   [scrcpy releases](https://github.com/Genymobile/scrcpy/releases) and check its SHA-256 against
   the release's `SHA256SUMS.txt`.
2. Unzip it into a `scrcpy` folder next to the app, so `scrcpy\scrcpy.exe` exists.
3. Optional: set the TV's hardware encoder in `tv-config.json` (see
   [Using it with a different TV](other-tvs.md#4-mirroring-encoder)).

Start it with *Mirror on PC* in the app, `.\tv mirror`, or `Mirror TV.bat`.
Defaults: 1280 px, 30 fps, 6 Mbit/s, no audio (audio needs Android 11+).

## Controls (Alt = left Alt)

| Input | Action |
|---|---|
| Click / right-click / middle-click | select / back / home |
| Keyboard, arrows, Enter | type, move, OK |
| Alt+H, Alt+B, Alt+S, Alt+M | home, back, recent apps, menu |
| Alt+Up / Alt+Down | volume |
| Alt+P | power |
| Alt+O / Alt+Shift+O | TV panel off / on while mirroring |
| Alt+F or F11 | fullscreen |
| Alt+G / Alt+W | 1:1 pixels / remove black borders |
| Alt+Z / Alt+Shift+Z | freeze / unfreeze the picture |
| Alt+C / Alt+V | copy from TV / paste PC clipboard into the TV |
| Alt+Shift+V | type the PC clipboard as keystrokes |
| Alt+Q | quit |
| Drag an `.apk` onto the window | install it on the TV |
| Drag another file | copy it to `/sdcard/Download/` |

Options: `.\tv mirror off` (TV panel off), `.\tv mirror record` (also saves a video to `captures\`).

scrcpy copies a small server to `/data/local/tmp` while running and deletes it afterwards; it
changes nothing else on the TV. Protected video (Netflix etc.) appears black.
