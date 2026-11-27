# Command-line reference

Run from the project folder: `.\tv <command> [arguments]` in PowerShell, or `tv <command>` in
Command Prompt. `.\tv help` prints this list.

## Remote keys

```
tv <key> [times]        press a key, e.g.  tv down 3   tv ok   tv volup 5
tv key <key> [times]    always press the key (for names that are also commands: info, record, settings)
tv hold <key> [sec]     hold a key, e.g.  tv hold rewind 8   (keeps seeking back for 8 s)
```

| Group | Keys |
|---|---|
| Navigation | `up down left right ok back home menu exit` |
| Volume / channel | `volup voldown mute chup chdown` |
| Media | `play pause playpause stop rewind ff prev next record` |
| Inputs | `input tv hdmi1 hdmi2 hdmi3 hdmi4` |
| TCL extras | `quickmenu info guide epg captions list lastchannel zoom lang eco usb youtubekey` |
| Colours / numbers | `red green yellow blue 0`-`9` |
| Android keys (slower, can't be held) | `search settings sleep wake pageup pagedown enter delete playpause` |

Aliases: `select`/`center` = `ok`, `vol+`/`vol-`, `ch+`/`ch-`, `source` = `input`,
`fastforward` = `ff`, `previous` = `prev`, `backspace` = `delete`.

## Text and links

| Command | Does |
|---|---|
| `tv type <text>` | type into the focused text field (plain ASCII) |
| `tv search <text>` | type and press Enter |
| `tv open <url>` | open a link; YouTube links open in the YouTube app |
| `tv youtube [url]` | open YouTube, or play a YouTube link |
| `tv play <file>` | copy a PC video/music/photo to the TV and open it (VLC for media if installed) |
| `tv push <file>` | copy a PC file to the TV's Download folder |

## Apps

| Command | Does |
|---|---|
| `tv apps` | list launchable apps |
| `tv app <name>` | open an app by name or package, e.g. `tv app netflix` |
| `tv stop <name>` | force-stop an app |
| `tv now` | the app on screen |

## Power, volume, display

| Command | Does |
|---|---|
| `tv on` | turn on from standby (Wake-on-LAN + wake key); only when you run it |
| `tv off` | standby, like the remote's power button |
| `tv power` | the power button itself |
| `tv vol` / `tv vol 20` | show / set volume |
| `tv animations [normal\|fast\|off]` | menu animation speed (`fast` = half length) |
| `tv reboot` | restart the TV (asks first) |

## Speed

| Command | Does |
|---|---|
| `tv health` | free memory, real CPU use, storage, apps not optimized, animations, uptime |
| `tv speedup` | **optimize everything**: free memory, optimize apps, clear caches, fast animations (if still default) |
| `tv boost` | close background (cached) apps; the app on screen and system services are untouched |
| `tv optimize` | compile apps Android hasn't optimized since their last update (`speed-profile`, ~1 min/app) |
| `tv clean` | clear app caches (frees storage; apps keep data and logins) |
| `tv memory` | apps and processes holding memory, with their state |
| `tv close <app>` | close (force-stop) one app; system processes are refused |
| `tv refresh [app\|home]` | restart the app on screen (default), or the home screen |
| `tv fav [add <app>]` | list quick-launch favourites, or pin an app (first four are buttons / Ctrl+1-4) |

## Screen

| Command | Does |
|---|---|
| `tv mirror [off] [record]` | mirror in a window (`off` = TV panel off, `record` = save a video) |
| `tv screenshot` | save a screenshot to `captures\` and open it |
| `tv record [seconds]` | record the screen (max 180 s) to `captures\` |

## Network

| Command | Does |
|---|---|
| `tv net [seconds]` | live per-app speeds, refreshed every 3 s (Ctrl+C stops) |
| `tv net history` | per-app totals from Android's history, split into on-screen/background |
| `tv net connections [app]` | open TCP connections, with host names |

## Restore points

| Command | Does |
|---|---|
| `tv restorepoint [name]` | take a restore point |
| `tv points` | list restore points |
| `tv check` | dry run: what differs from the newest restore point |
| `tv restore [point] [full]` | revert (dry run first, then asks); `full` also removes new apps/settings |

## Other

| Command | Does |
|---|---|
| `tv connect [ip]` | connect, and remember a new TV address |
| `tv info` | model, Android version, power, memory, storage, app on screen |
| `tv settings [page]` | open a settings page: `main wifi apps display sound date developer about accessibility bluetooth` |
| `tv shell` | interactive adb shell on the TV |
| `tv gui` | open the desktop app |
