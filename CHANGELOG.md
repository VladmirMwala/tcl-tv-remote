# Changelog

## Unreleased

- **VladStream Deck** added (`VladStreamDeck/`): a PC media server and Android TV app with exact resume,
  remembered audio/subtitle choices, and a Media3 player for 4K HDR, Dolby Vision and Dolby Atmos.

## 1.2.1 - 2026-12-14

- Screenshots on TVs whose `screencap` has a source option (Realtek): try menus + video first, fall
  back to menus only, and explain a black picture (video layer blocked by the TV, or a protected app)
  instead of saving it silently.
- Restore points skip apps that were uninstalled from the user but kept on the system.

## 1.2.0 - 2026-12-06

- **Android 11+ support** (tested on a TCL G14 Google TV, Android 14): `keyMode keyevent` sends Android
  key codes (fast there), and `holdMode hid` holds keys through a virtual remote created with
  Android's `hid` tool. TCL-only buttons without an Android key report "not available".
- Android 14 fixes: volume via `cmd media_session` with a key-press fallback when the TV ignores
  direct volume changes, focused-app detection, process states, dexopt status, and clear messages
  where per-app network data isn't available.
- **Restore points belong to one TV**: they record the serial number, and restores refuse a point from
  another TV (`-AllowDifferentTv` overrides).
- "Optimize apps" only counts apps people use (launchable apps, home screen, Play services).
- Private display names for apps via `appNames` in `tv-config.json`.

## 1.1.0 - 2026-11-28

- **Speed tab**: *Optimize everything* (free memory, optimize apps, clear caches, fast animations),
  plus each step on its own; a health report with real CPU use; a live list of apps holding memory
  with their state and a *Close selected app* button (system processes protected); restart the app
  on screen or the home screen.
- **Optimize apps** compiles apps Android hasn't optimized since their last update
  (`speed-profile`), the way its idle maintenance would.
- **Quick launch**: four favourite-app buttons under the remote, Ctrl+1-4, pin from the Apps tab.
- CLI: `tv health`, `tv speedup`, `tv boost`, `tv optimize`, `tv clean`, `tv memory`, `tv close`,
  `tv refresh`, `tv fav`.
- Free memory is read from `/proc/meminfo` (instant) instead of `dumpsys meminfo` (~5 s).
- Animation controls moved from the Device tab to the Speed tab.

## 1.0.0 - 2026-11-16

First public release.

- Desktop remote app (WPF): remote panel, apps, type & cast, screen, network, keys, restore points
  and device tabs.
- Remote keys injected as the remote's scan codes (~0.2 s), with press-and-hold for seek, arrows,
  volume and channel.
- Turn on from standby (Wake-on-LAN + wake key), standby and restart.
- Network monitor: live per-app rates, months of per-app history, open connections.
- Restore points: capture, dry-run diff, rollback of packages, settings, permissions, launcher and
  display overrides.
- Mirroring and capture via scrcpy, screenshots and screen recording.
- `tv` command line with the same features.
- Window placement that fits mixed-size multi-monitor setups.
- Every TV-specific value configurable in `tv-config.json`.
