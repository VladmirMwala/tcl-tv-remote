# Engineering notes

Findings from building and testing this on a TCL Android TV (MediaTek MT5891, Android 8.0,
1.9 GB RAM). Most of them changed the design.

## `input keyevent` is too slow for a remote

`input` is a Java program; on this chip each call takes ~1.3 s of VM start-up. The TV's input
devices are writable by the adb shell user, and `/vendor/usr/keylayout/mtkinp_events.kl` lists the
remote's scan codes, so keys are written straight to the remote's device with `sendevent`. That's
~0.2 s, indistinguishable from the real remote (including TCL-only buttons such as direct HDMI
inputs), and it made press-and-hold possible.

## A load average of 30 that isn't load

`/proc/loadavg` reported ~30 on a 4-core chip, but `/proc/stat` showed the CPUs ~50% idle during
YouTube playback. About 24 MediaTek driver threads (tuner monitors, HDMI-CEC, audio, video sync)
sit permanently in uninterruptible sleep (`D` state), and Linux counts those in the load average.
The real constraint was memory (Android reported "low" to "critical"), not CPU.

## The most-used apps were the least optimized

`dumpsys package dexopt` showed 110 of 116 packages compiled with `speed-profile`, but the six
that mattered most (home screen, YouTube, Netflix, Play services, Apple TV, TTS) were at `quicken`,
i.e. mostly interpreted. App updates reset the compiled code, and Android only recompiles it during
idle maintenance, which needs the device idle and charging-like conditions that an always-on (or
always-asleep) TV rarely meets. `cmd package compile -m speed-profile <pkg>` does the same job on
demand: 5-30 s per app, Play services ~3 min, about 0.3 GB of storage for all six, and the TV stays
usable while it runs. That's the core of "Optimize apps".

## What doesn't help (and what Android reports misleadingly)

- `am kill-all` freed ~110 MB by closing cached apps, but Android's meminfo "status" stayed
  *critical*: its memory level is derived partly from how few cached processes remain, so killing
  them can't improve that label. The app reports real available memory instead.
- `am send-trim-memory` was refused for almost every background process ("Unable to set a background
  trim level on a foreground process"): on this TV they run as foreground-priority services. It freed
  nothing and was dropped.
- `dumpsys meminfo` takes ~5.4 s on this chip because it measures every process. Free memory is read
  from `/proc/meminfo` (`MemAvailable`, ~0.1 s); the slow call is only used for the per-app list.

## Disabled persistent apps still start

On Android 8, `pm disable-user` on a *persistent* system app doesn't stop its process from being
started at boot: the system starts persistent apps without checking their enabled state. Its
components stay disabled, so it can't do anything, but it holds memory. The restore tool records
enabled state, not process state, so this doesn't confuse restores.

## PowerShell 5.1 and native argument quoting

Windows PowerShell 5.1 doesn't escape embedded double quotes when calling native programs, so
complex `adb shell "..."` commands lost their quoting. Two fixes:
- multi-step probes are written to a temporary script, pushed and run with `sh`;
- setting values are base64-encoded on the PC and decoded on the TV.

## Wake-on-LAN wakes only the network

A magic packet woke the TV's network for a few seconds (it answered ping), then it went back to
sleep with the screen off. Waiting for adb and sending the `WAKEUP` key turns it into a real power
on. Status checks use a plain TCP probe, which was tested not to wake the TV.

## Screensaver is not standby

`dumpsys power` reports `Dreaming` while the screensaver runs. "Standby" initially treated anything
other than `Awake` as already off; it now treats `Dreaming` as on.

## Restore points need tracked "unset" values

Settings absent from `settings list` are unset (system default). A tweak like
`window_animation_scale = 0.5` therefore looked like a *new* setting to older restore points and
was only reported. Commonly tweaked keys are now always recorded, as `null` when unset, and a
missing tracked key in an older snapshot is read as "was unset", so the restore deletes it.

## Counters make restores noisy

`boot_count`, `Phenotype_boot_count`, `overview_last_stack_active_time`, checksums such as
`zen_mode_config_etag`, and volume levels change by themselves. They are excluded with wildcard rules so that "matches the restore point" really
means nothing meaningful changed.

## Measuring per-app traffic

Android keeps per-app network history for months (`dumpsys netstats --full --uid`), split into
foreground and background. That made it possible to see, for example, an app uploading more than
it downloaded, and only while on screen: the signature of peer-to-peer video relaying rather than
a background proxy.

## A new TV: Android 14 changed the rules

Moving to a 2026 TCL G14 Google TV (Android 14, Realtek RTD6748) broke the key path:
`/dev/input/event*` is group-writable by `input` and the shell is in that group, but SELinux still
denies the write. Two things made up for it:
- `input keyevent` is no longer slow: 0.09-0.14 s on this chip versus ~1.3 s on the Android 8 set,
  so Android key codes are fast enough for every button (`keyMode keyevent`).
- For press-and-hold, Android's built-in `hid` tool (a test utility shipped on the device) registers
  a virtual HID device through `/dev/uhid`, which the shell may use. A one-usage consumer-control
  report descriptor gives real button-down/button-up for d-pad, media, volume and channel keys. The
  app keeps one `hid -` process open and writes JSON reports to its stdin; holding Vol+ for 1 s
  went from 8 to 24, a tap moved one step.

Other Android 14 differences: `media` is gone (`cmd media_session` replaces it), the focused window
moved to `dumpsys window displays`, `dumpsys activity processes` prints `t: 0` instead of `trm:15`,
dexopt status is per file (`arm: [status=speed-profile]`), and per-app network history and
`xt_qtaguid` are no longer readable. The TV also accepts `volume --set` but ignores it, so volume is
corrected with key presses after the fact.

Screenshots during video came back fully black. The Realtek `screencap` has a `-s` source option
(0 = menus/OSD, the default; 1 = video; 2 = both), because video is scanned out on its own hardware
plane and never composited. `-s 1` and `-s 2` fail with exit 1 and an empty file; the log shows
`tcl-screencontrol-cap: Intercept capture : PERMISSION_DENIED`, on the home screen as well as during
playback. That is TCL's content protection, so the app doesn't try to get around it: it tries the
full capture first (for TVs that allow it), falls back to menus-only, and when the result is black it
says why instead of saving a silent black image.

Because the new TV is the same brand, its old restore points could have been applied to it by
mistake. Restore points now record the serial number, and restores refuse a point from another TV
(older points without a serial are compared by model and Android version).

## Window placement on mixed screens

The window was 880 px tall and centred; on a 1366x768 laptop screen (720 px work area) that put the
title bar 80 px above the top edge, leaving no way to move or close it. Placement is now clamped to
the work area of the screen it opens on, remembered per screen, and repaired if a monitor is
removed.
