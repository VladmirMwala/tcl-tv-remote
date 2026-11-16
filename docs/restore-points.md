# Restore points

A restore point is a snapshot of the TV's configuration. You can compare the TV with any snapshot
and roll back the differences. Take one before every experiment.

```powershell
.\New-TvRestorePoint.ps1 -Name before-launcher      # or: .\tv restorepoint before-launcher
.\Restore-TvRestorePoint.ps1                         # dry run against the newest point
.\Restore-TvRestorePoint.ps1 -Apply                  # revert to the newest point
.\Restore-TvRestorePoint.ps1 -Point 2026-10-27_154916_baseline -Apply
.\Restore-TvRestorePoint.ps1 -Apply -RemoveNewApps -DeleteNewSettings   # full rollback
```

The app's *Restore points* tab does the same with buttons, and asks before applying.

## What is captured

Each point is a folder in `restore-points\` named `yyyy-MM-dd_HHmmss[_name]`:

| File | Contents |
|---|---|
| `state.json` | the data the restore uses (below) |
| `raw\` | reference dumps: `getprop`, `dumpsys package`, app-ops, preferred activities, settings |
| `apks\<package>\` | copies of user-installed apps (skip with `-SkipApks`) |

`state.json` holds, for every package for user 0: installed / enabled state / hidden, version, and
runtime permissions (granted, flags); all `system`, `secure` and `global` settings; the home
activity; and `wm density` / `wm size` overrides.

## How a restore works

1. Read the restore point and the TV's current state (same capture code).
2. Plan the minimum set of commands, in order:
   1. packages: `pm install-existing`, `pm uninstall -k --user 0`, reinstall removed user apps from
      the saved APKs;
   2. enabled state: `pm enable` / `pm disable-user`, and `pm hide` / `unhide`;
   3. runtime permissions: `pm grant` / `pm revoke` (system-fixed permissions are left alone);
   4. settings: `settings put` / `settings delete`;
   5. launcher and display: `cmd package set-home-activity`, `wm density`, `wm size`.
3. Print the plan. Without `-Apply` nothing changes.
4. With `-Apply`, run each step, log it to `restore-log_*.txt` in the point's folder, and report
   failures.

Setting values are sent as base64 and decoded on the TV
(`settings put ns key "$(echo <b64> | base64 -d)"`), so quotes, spaces and `$` survive the shell.

## Rules that keep restores sensible

- **Never restored:** `adb_enabled`, `adb_wifi_enabled`, `development_settings_enabled` (restoring
  them could cut the connection mid-restore), boot counters, internal timestamps, and volume levels
  (they change in normal use). See `$script:SettingsNeverRestore` in `TvCommon.ps1`.
- **Always tracked:** commonly tweaked settings that are normally unset (animation scales, font
  scale, forced density, long-press timeout). They are recorded as `null` when unset, so a restore
  removes a tweak instead of only reporting it as "new", even for older restore points
  (`$script:SettingsAlwaysTrack`).
- **Reported, not changed:** app and system version changes, apps that are gone with no saved APK,
  new apps and settings (unless `-RemoveNewApps` / `-DeleteNewSettings`).

## What it can't undo

App data and logins (a reinstalled app starts fresh), app or system updates, Wi-Fi passwords and
accounts, files on the TV.
