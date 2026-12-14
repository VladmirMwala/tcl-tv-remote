# Troubleshooting

| Problem | Fix |
|---|---|
| **"Not reachable"** | The TV is off or in standby: press *Turn on*. Otherwise check the IP (`tv connect <ip>`), that network debugging is still on, and that the PC and TV are on the same network. |
| **"unauthorized"** | Accept the *Allow debugging?* prompt on the TV and tick *Always allow from this computer*. |
| **Turn on does nothing** | See [Wake-on-LAN notes](other-tvs.md#2-mac-address-for-turn-on): Ethernet needed, TV in standby (not off at the wall), MAC must be the Ethernet one. |
| **Keys do nothing** | The remote input device or key codes differ on your TV; see [section 3](other-tvs.md#3-remote-input-device-and-key-codes). |
| **Mirroring fails** | `scrcpy\scrcpy.exe` missing, or the configured `videoEncoder` doesn't exist on this TV (remove it). |
| **App window off-screen or too big** | The app always fits the screen it opens on and remembers its position in `tv-window.json`; delete that file to reset. Windows shortcuts that always work: `Win+Shift+Left/Right` (move to the other screen), `Win+Up/Down` (maximize/restore), `Alt+Space` (window menu). |
| **Screenshot is black** | The app now says why. On newer TCL sets (Realtek chip) video plays on a separate hardware layer and TCL's capture service only lets the PC capture menus (`screencap -s 2`, menus + video, is refused with PERMISSION_DENIED), so a screenshot during playback is black while menus, the home screen and app screens capture normally. Protected apps (Netflix etc.) block screenshots on any TV. Use a phone camera for video. |
| **"Can't be held"** | Only remote keys can be held; Android-only keys (search, sleep...) are single presses. |
| **Typing fails** | Only plain ASCII can be typed; for other characters mirror the TV and paste with Alt+V. |
| **The app doesn't start** | Details are written to `TvRemote-error.log` next to the app. |
| **Script won't run ("not digitally signed")** | Files downloaded from the internet are blocked by Windows. Run `Get-ChildItem -Recurse \| Unblock-File` in the folder once. |
