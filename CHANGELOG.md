# Changelog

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
