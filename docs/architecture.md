# Architecture

## Layers

```
TvRemote.ps1 (WPF app)      tv.ps1 (CLI)       New-/Restore-TvRestorePoint.ps1
          \                    |                         |
           +------ TvRemoteLib.ps1 (TV functions) -------+
                               |
                      TvCommon.ps1 (adb, state capture, settings rules)
                               |
                         adb  ->  Android TV
```

- **`TvCommon.ps1`** is the only layer that knows how to talk to adb: locating `adb.exe`,
  running shell commands, parsing `dumpsys package` and `settings list` into a state object, and
  the rules about which settings a restore may touch. Restore points use only this file.
- **`TvRemoteLib.ps1`** builds every feature on top: keys, text, apps, volume, power, Wake-on-LAN,
  captures, mirroring, the network monitor and restore-point wrappers. It holds no UI code, so the
  CLI and the app share it unchanged, and the tests load it directly.
- **`tv.ps1`** maps commands to library functions. **`TvRemote.ps1`** is a WPF window defined in
  XAML, with event handlers that call the same functions.

## Configuration

`tv-config.json` holds every TV-specific value (address, MAC, remote input device, encoder,
key-code overrides); unknown keys are preserved when the file is rewritten. `tv-window.json` holds
the window placement. Both are local only. See [other-tvs.md](other-tvs.md).

## Keys

| Path | Used for | Latency |
|---|---|---|
| `sendevent` to the remote's input device (scan codes from the TV's `.kl` layout) | all remote buttons, press-and-hold | ~0.2 s (one adb round trip), ~50 ms from the app |
| `input keyevent <code>` | Android-only keys (search, sleep, wake...) | ~1.3 s (starts a Java VM) |

The app keeps one `adb shell` process open with redirected stdin (newline set to `\n`, since a
Windows `\r\n` breaks the last argument on the TV's shell). A key press is one line written to it.
Holding writes key-down, and key-up on release; the TV's input stack generates the repeats.
Safety: the key is released on mouse-up, lost mouse capture, window deactivation, app close, and
after 120 s by a watchdog timer.

## Threading in the app

WPF needs all UI work on its dispatcher thread, and PowerShell script blocks can't run on arbitrary
threads. So:

- Instant work (key presses) runs on the UI thread: it only writes to a pipe.
- Slow work goes through `Start-TvTask`: a `[powershell]` instance on a 3-runspace pool that
  dot-sources the library and returns plain strings. A 150 ms `DispatcherTimer` collects finished
  tasks and calls their `OnDone` script block on the UI thread.
- Results that need structure (app lists, network rows) are serialised as `KIND|field|field` lines
  and parsed in `OnDone`, which keeps runspaces free of UI objects.
- Timers: status check every 15 s (TCP probe first, so a sleeping TV costs <1 s and is never woken),
  network monitor every 3 s while running, window-placement repair every 2 s.

## Power

`Start-TvWake`: if the adb port is closed, broadcast a magic packet (6 x `FF` + MAC x 16) from every
local address in the TV's subnet to ports 7 and 9; poll the port, resending every few seconds;
reconnect adb and wait until it answers; send `WAKEUP` unless the TV already reports `Awake`.
`Stop-TvPower` sends the remote's power scan code only if the TV is `Awake` or `Dreaming`
(screensaver).

## Network monitor

- **Live:** `/proc/net/xt_qtaguid/stats` gives cumulative bytes per UID and interface. Two snapshots
  3 s apart give a rate; UIDs map to apps via `pm list packages -U` (shared UIDs show the best known
  name and a count).
- **History:** `dumpsys netstats --full --uid` gives hourly buckets per UID, split into foreground
  and background sets; buckets from before a plausible date (clock reset to 2015) are ignored for
  the "since" date.
- **Connections:** `/proc/net/tcp` and `tcp6` (established sockets, IPv4-mapped addresses decoded
  from little-endian hex), with reverse DNS done on the PC.

## Speed

| Feature | Mechanism |
|---|---|
| Free memory | `am kill-all` (cached processes only), measured with `/proc/meminfo` before/after |
| Optimize apps | packages whose `dumpsys package dexopt` filter is `quicken`/`verify`/... are compiled with `cmd package compile -m speed-profile` |
| Clear caches | `pm trim-caches 999G` (cache directories only) |
| Memory by app | `dumpsys meminfo` "Total PSS by process" joined by pid with `dumpsys activity processes` states; persistent and native processes are marked as system and can't be closed |
| Refresh | `am force-stop` + relaunch for the app on screen; force-stop + Home for the launcher |
| Optimize everything | the four steps above in order, plus fast animations only if still at the default |

The parsers (`ConvertFrom-TvDexopt`, `ConvertFrom-TvMeminfoProcesses`, `ConvertFrom-TvProcessStates`,
`ConvertFrom-TvProcMeminfo`, `Measure-TvCpuBusy`) are pure functions covered by fixture-based tests.

## Window placement

The window opens on the screen it was last used on, clamped to that screen's work area (converted
from pixels to WPF units with the system DPI scale), so the title bar can't be off-screen. A timer
repairs the placement if a monitor is removed or the work area changes, except while the mouse
button is down (dragging).
