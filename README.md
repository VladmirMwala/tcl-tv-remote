# TCL TV Remote

[![CI](https://github.com/VladmirMwala/tcl-tv-remote/actions/workflows/ci.yml/badge.svg)](https://github.com/VladmirMwala/tcl-tv-remote/actions/workflows/ci.yml)
![PowerShell 5.1](https://img.shields.io/badge/PowerShell-5.1-5391FE?logo=powershell&logoColor=white)
![Platform: Windows](https://img.shields.io/badge/platform-Windows%2010%20%7C%2011-0078D6?logo=windows&logoColor=white)
[![License: MIT](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)

A Windows desktop remote and command-line toolkit for an Android TV, built on `adb`.
It controls the TV, mirrors it, monitors what its apps do on the network, wakes it from standby,
and keeps **restore points** so every change you make to the TV can be undone.

Tested on two TCL TVs: an Android TV 8.0 set (MediaTek MT5891) and a 2026 Google TV on Android 14
(Realtek RTD6748), which needs a different key engine because Android 11+ blocks direct input
injection. Other Android TVs work after a few settings changes; see
[Using it with a different TV](docs/other-tvs.md).

![The TV Remote app](docs/images/app-keys.png)

## Features

| | |
|---|---|
| **Remote** | D-pad, OK, back/home/menu, volume, channels, media and colour keys, plus every TCL remote button (HDMI 1-4, quick menu, guide, subtitles...). Keys arrive in ~0.2 s because they are injected as the remote's own scan codes, not via Android's slow `input` command. |
| **Press and hold** | Rewind, fast-forward, arrows, volume and channel repeat for as long as you hold them, like the real remote. Works with the mouse and the PC keyboard. |
| **Turn on from the PC** | Wake-on-LAN wakes the TV's network, then an Android wake key turns the screen on (~4-8 s from deep standby). The TV only wakes when you press the button. |
| **Speed** | *Optimize everything* in one click: free memory, compile apps Android hasn't optimized since their last update (they open and run faster), clear caches, faster animations. A live list of the apps holding memory with their state, closing an app, restarting a frozen app or the home screen, and a health report with real CPU use. |
| **Quick launch** | Four favourite-app buttons under the remote and Ctrl+1-4; pin any app from the Apps tab. |
| **Network monitor** | Live per-app download/upload speeds, months of per-app history from Android's own records, and each app's open connections with host names. Apps that upload more than they download are flagged. |
| **Restore points** | Snapshot packages, settings, permissions, launcher and display overrides; diff the TV against any snapshot; roll back with a dry run first. |
| **Mirror and capture** | Mirror the TV in a window with [scrcpy](https://github.com/Genymobile/scrcpy), take screenshots, record the screen. |
| **Type and cast** | Type into TV search boxes, open links (YouTube links play in the YouTube app), play a PC video or photo on the TV. |
| **Apps and settings** | Launch or force-stop apps, open TV settings pages, change animation speed, restart the TV. |
| **Command line** | Everything above as `tv <command>`, e.g. `tv home`, `tv hold rewind 10`, `tv net history`. |

### VladStream Deck (media server + TV app)

The [`VladStreamDeck`](VladStreamDeck/README.md) folder turns the PC into a video and photo server for
the TV. You pick folders or files on the PC; the TV app shows them as a streaming-style library and
plays them straight from the PC, with exact resume (even after the TV is switched off), remembered
audio and subtitle choices, and a Media3 player that uses the TV's 4K HDR, Dolby Vision and Dolby
Atmos (bitstream) support. A Node.js server with no dependencies on the PC; an Android TV app built
without Gradle. See [its README](VladStreamDeck/README.md) for setup.

## Screenshots

| Speed: optimize, memory by app, refresh | Restore points |
|---|---|
| ![Speed tab](docs/images/app-speed.png) | ![Restore points tab](docs/images/app-restore-points.png) |
| **Device: power, volume, settings** | **Keys: every remote button** |
| ![Device tab](docs/images/app-device.png) | ![Keys tab](docs/images/app-keys.png) |
| **Screen: mirror and capture** | **Type and cast** |
| ![Screen tab](docs/images/app-screen.png) | ![Type and cast tab](docs/images/app-type-cast.png) |

## Quick start

**You need:** Windows 10 or 11 (Windows PowerShell 5.1 is built in), an Android TV on the same
network, and Google's [Android platform-tools](https://developer.android.com/tools/releases/platform-tools)
(for `adb`). [scrcpy](https://github.com/Genymobile/scrcpy/releases) is optional, for mirroring.

1. **On the TV:** Settings > Device Preferences > About > press *Build* 7 times. Then in
   Developer options turn on **USB debugging** / network debugging.
2. **Get the code:** clone this repository (or download the ZIP) to a folder of your choice.
3. **adb:** install platform-tools so `adb` is on your PATH, or at
   `%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe`.
4. **Connect:** open a terminal in the folder and run `.\tv connect 192.168.1.50` (your TV's IP,
   shown in TV Settings > Network). Accept the "Allow debugging?" prompt on the TV.
5. **Open the app:** double-click `TV Remote.vbs`, or run `.\tv gui`.
6. **Optional, mirroring:** unzip the scrcpy Windows release into a `scrcpy` folder here.

Take a first restore point before changing anything: `.\tv restorepoint first`.

## Usage

```powershell
.\tv help                         # every command
.\tv home ; .\tv down 3 ; .\tv ok # remote keys (optionally repeated)
.\tv hold rewind 10               # hold Rewind for 10 seconds
.\tv youtube https://youtu.be/... # play a YouTube link on the TV
.\tv search "cooking shows"       # type into the focused search box + Enter
.\tv on  /  .\tv off              # wake from standby / standby
.\tv speedup                      # optimize everything (memory, apps, caches, animations)
.\tv memory                       # apps holding memory, with their state
.\tv net                          # live per-app network speeds
.\tv net history                  # per-app totals for the last months
.\tv restorepoint before-test     # snapshot the TV
.\tv check                        # what changed since the newest snapshot
.\tv restore                      # revert (dry run shown first, asks to confirm)
```

Full reference: [docs/cli.md](docs/cli.md).

## How it works

```mermaid
flowchart LR
  subgraph PC["Windows PC"]
    GUI["TvRemote.ps1<br/>WPF app"] --> LIB
    CLI["tv.ps1<br/>command line"] --> LIB
    LIB["TvRemoteLib.ps1<br/>TV functions"] --> COMMON["TvCommon.ps1<br/>adb + state capture"]
    RP["New-/Restore-TvRestorePoint.ps1"] --> COMMON
    LIB -. "UDP broadcast" .-> WOL(("Wake-on-LAN"))
    LIB --> SCRCPY["scrcpy"]
  end
  COMMON -- "adb over TCP :5555" --> TV
  SCRCPY -- "adb" --> TV
  WOL -.-> TV
  subgraph TV["Android TV"]
    EV["/dev/input/event0<br/>remote input device"]
    PM["pm / settings / dumpsys"]
    NET["xt_qtaguid + netstats"]
  end
```

- **Fast, faithful key presses.** Android 8's `input keyevent` starts a Java VM per call (~1.3 s).
  Instead the remote's scan codes, read from the TV's own key layout file, are written to the remote's
  input device with `sendevent` (~0.2 s). Android 11+ blocks that, but there `input keyevent` is fast
  (~0.1 s) and press-and-hold uses a virtual remote registered with Android's `hid` tool. The desktop
  app keeps one `adb shell` (and one `hid` process) open, so a press is a single line written to stdin.
  Holding sends key-down on press and key-up on release, and the TV generates the repeats, exactly as
  with the physical remote.
- **Restore points** capture `dumpsys package` (install/enable/hidden state, runtime permissions),
  all `settings` namespaces, the home activity and `wm` overrides to `state.json`. Restoring diffs the
  live TV against that file and plans only the commands needed, shown as a dry run first.
  Values are written back via base64 so quotes and spaces survive the shell. See
  [docs/restore-points.md](docs/restore-points.md).
- **Two-step wake.** A magic packet wakes only the TV's network for a few seconds; the app waits for
  adb to come up and then sends the Android `WAKEUP` key so the screen actually turns on.
- **Responsive UI.** Slow work (screenshots, restore points, history) runs in a background runspace
  pool; a dispatcher timer delivers the results to the UI thread.

More detail: [docs/architecture.md](docs/architecture.md) and
[docs/engineering-notes.md](docs/engineering-notes.md) (debugging findings, e.g. why the TV always
reports a load average of ~30).

## Safety principles

- **Everything is reversible.** Changes are made with reversible commands (`pm disable-user`,
  `settings put`, never uninstalling system apps), and restore points can undo them.
- **Dry run before apply.** `Restore-TvRestorePoint.ps1` changes nothing without `-Apply`.
- **Never wakes the TV by itself.** Status checks use a TCP probe; only an explicit *Turn on* sends a
  Wake-on-LAN packet.
- **No stuck keys.** A held key is released on mouse-up, on window switch, and after 2 minutes at most.
- **Confirmation for disruptive actions:** restart, full rollback, uninstalling apps.

## Project structure

```
TvRemote.ps1                 WPF desktop app
TvRemoteLib.ps1              TV functions used by the app and the CLI
TvCommon.ps1                 adb helpers and TV state capture
tv.ps1 / tv.cmd              command line
New-TvRestorePoint.ps1       take a restore point
Restore-TvRestorePoint.ps1   diff and roll back
TV Remote.vbs                start the app without a console window
Mirror TV.bat                start mirroring
assets/                      icons
docs/                        documentation and screenshots
tests/                       Pester tests (no TV needed)
VladStreamDeck/              media server (Node.js) and its Android TV app
```

Local files created at runtime and ignored by git: `tv-config.json` (TV address, MAC, overrides),
`tv-window.json` (window position), `restore-points/`, `captures/`, `scrcpy/`.

## Development

```powershell
Install-Module Pester -MinimumVersion 5.5 -Scope CurrentUser -Force -SkipPublisherCheck
Install-Module PSScriptAnalyzer -Scope CurrentUser -Force
Invoke-Pester ./tests
Invoke-ScriptAnalyzer -Path . -Recurse -Settings ./PSScriptAnalyzerSettings.psd1
```

The tests cover the pure logic (key mapping, shell quoting, `/proc/net/tcp` parsing, magic packets,
`dumpsys` parsing, restore-point rules) against fixtures, so they run without a TV. CI runs them and
PSScriptAnalyzer on every push.

## Limitations

- Scan-code defaults are TCL/MediaTek ones; other Android 8-10 TVs may need the overrides in
  [docs/other-tvs.md](docs/other-tvs.md). Android 11+ TVs use `keyMode keyevent` / `holdMode hid`.
- The live network monitor reads `/proc/net/xt_qtaguid`, which Android 9+ no longer provides, and
  Android 14 no longer exposes per-app history to adb; both views say so instead of showing nothing.
- Wake-on-LAN needs Ethernet and a TV in standby (not switched off at the mains).
- Restore points can't roll back app data or app/system updates; they report those instead.

## License and credits

MIT, see [LICENSE](LICENSE). Mirroring uses [scrcpy](https://github.com/Genymobile/scrcpy)
(Apache 2.0), which is downloaded separately. This is an independent project, not affiliated with
or endorsed by TCL; "TCL" is a trademark of its owner.
