# Using it with a different TV

Everything TV-specific lives in **`tv-config.json`**, next to the scripts. It is created the first
time you connect and is never committed to git. A complete example:

```json
{
  "device": "192.168.1.50:5555",
  "mac": "aa:bb:cc:dd:ee:ff",
  "remoteInput": "/dev/input/event0",
  "videoEncoder": "OMX.MTK.VIDEO.ENCODER.AVC",
  "remoteKeys": { "home": 102, "back": 158 },
  "mirrorAudio": false
}
```

| Key | What it is | Default |
|---|---|---|
| `device` | TV address and adb port | set by `tv connect <ip>` |
| `mac` | TV's **Ethernet** MAC address, for *Turn on* (Wake-on-LAN) | learned automatically |
| `keyMode` | how keys are sent: `sendevent` (scan codes, Android 8-10) or `keyevent` (Android key codes, Android 11+) | `sendevent` |
| `holdMode` | how press-and-hold works: `sendevent`, or `hid` (virtual remote, Android 11+) | `sendevent` |
| `remoteInput` | Linux input device of the TV's remote (`sendevent` mode) | `/dev/input/event0` |
| `videoEncoder` | scrcpy video encoder for mirroring | scrcpy's choice |
| `remoteKeys` | scan-code overrides for remote keys | TCL/MediaTek layout |
| `mirrorAudio` | forward TV audio while mirroring (Android 11+) | `false` |

Close the app (and any `tv` command) before editing the file by hand, then reopen it.

## 1. TV address (IP)

Find the IP in the TV's *Settings > Network & Internet > (your network)*. Then:

```powershell
.\tv connect 192.168.1.50
```

Or type it in the app's box at the top right and press **Connect**. If the TV's IP keeps changing,
give it a fixed address (a DHCP reservation) in your router.

**Android 11+ "Wireless debugging":** newer TVs use a pairing code and a random port. Pair once with
`adb pair <ip>:<pairing-port>` (the code is shown on the TV), then connect with the port shown
under *Wireless debugging*: `.\tv connect 192.168.1.50:41234`.

## 2. MAC address (for "Turn on")

The app learns the MAC automatically the first time it connects while the TV is on (from this PC's
ARP table), and saves it to `tv-config.json`. To set or change it by hand:

1. Find the TV's **Ethernet** MAC, either:
   - on the TV: *Settings > Network & Internet > Ethernet* (or *About > Status*), or
   - on the PC, while the TV is on: `arp -a 192.168.1.50` (shows e.g. `aa-bb-cc-dd-ee-ff`), or
   - from adb: `adb -s 192.168.1.50:5555 shell ip link show eth0` (`link/ether ...`).
2. Put it in `tv-config.json` as `"mac": "aa:bb:cc:dd:ee:ff"` (colons or dashes both work).
3. Test: put the TV in standby (`.\tv off`), wait 20 s, then `.\tv on`.

Wake-on-LAN notes:
- It needs the TV connected by **Ethernet**. Most TVs don't wake on Wi-Fi.
- The TV must be in standby, not switched off at the wall.
- Some TVs need a setting turned on, often called *Wake on LAN*, *Network standby*,
  *Quick start* or *Turn on with Wi-Fi/LAN*.
- If you use a different network adapter or subnet, the PC sends the packet from every local
  address in the TV's subnet; routers usually don't forward broadcasts between subnets.

## 3a. Android 11 and newer (Google TV): use `keyevent` + `hid`

Newer Android blocks adb from writing to input devices (SELinux), so scan-code injection fails with
`sendevent: /dev/input/event0: Permission denied`. On these TVs Android's own `input keyevent` is
fast (~0.1 s on a 2026 TCL Google TV), and Android's built-in `hid` tool can create a virtual
Bluetooth-style remote that sends real button-down/button-up events, so holding still works.

```json
"keyMode": "keyevent",
"holdMode": "hid"
```

Check which applies to your TV:

```powershell
adb -s 192.168.1.50:5555 shell "sendevent /dev/input/event0 0 0 0"   # Permission denied -> use keyevent
adb -s 192.168.1.50:5555 shell "time input keyevent 0"               # well under 0.3 s -> keyevent is fast
adb -s 192.168.1.50:5555 shell "ls -l /system/bin/hid /dev/uhid"     # both present -> holdMode hid works
```

Then test: `.\tv volup ; .\tv voldown` (one step each) and `.\tv hold volup 1` (several steps).
TCL-only buttons with no Android key code (eco, usb, youtubekey) report "isn't available on this
TV" in this mode.

**Worked example (TCL G14 Google TV, Android 14, Realtek RTD6748):** `sendevent` denied, `input`
0.09-0.14 s, `hid` present. Config: `keyMode keyevent`, `holdMode hid`,
`videoEncoder c2.realtek.video.avc.encoder`. Holding Vol+ for 1 s raised the volume 16 steps; Wake-on-LAN
woke it from deep standby in ~14 s. Its volume command (`cmd media_session volume --set`) is
accepted but ignored, so the app sets volume with key presses when the direct command doesn't stick.

## 3. Remote input device and key codes (`sendevent` mode, Android 8-10)

The remote sends keys fast by writing the remote's own scan codes to its input device, so these
must match your TV.

**Find the remote's input device:**

```powershell
adb -s 192.168.1.50:5555 shell getevent -il
```

Look for the device whose name suggests the IR remote (e.g. `mtkinp_events` on MediaTek, often
something with `ir`, `remote`, `rc` or `keypad` elsewhere) and note its path, e.g.
`/dev/input/event2`. Set `"remoteInput": "/dev/input/event2"`.

You can confirm it by running `adb shell getevent -l /dev/input/event2` and pressing buttons on the
real remote: each press prints `EV_KEY KEY_xxx DOWN/UP`.

**Find the key codes:** the TV's key layout file maps scan codes to Android keys:

```powershell
adb -s 192.168.1.50:5555 shell dumpsys input | findstr /i "KeyLayoutFile"
adb -s 192.168.1.50:5555 shell cat /vendor/usr/keylayout/<name>.kl
```

Lines look like `key 158  BACK`. Override any code that differs from the defaults:

```json
"remoteKeys": { "home": 102, "back": 158, "ok": 352, "rewind": 168, "ff": 208 }
```

Key names you can override: `power home back menu exit up down left right ok volup voldown mute
chup chdown input tv hdmi1 hdmi2 hdmi3 hdmi4 play pause stop rewind ff prev next record red green
yellow blue info guide epg quickmenu tclsettings captions list lastchannel zoom lang eco usb
youtubekey 0-9`.

**If `sendevent` isn't allowed** (`Permission denied` on the input device), the TV doesn't let adb
write to it, and the fast remote keys won't work on that TV. Check with
`adb shell ls -l /dev/input/` (the device must be writable by the `input` group or everyone). The
Android-only keys (search, sleep, wake, page up/down...) and every other feature still work.

## 4. Mirroring encoder

List the TV's encoders:

```powershell
$env:ADB = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
.\scrcpy\scrcpy.exe -s 192.168.1.50:5555 --list-encoders
```

Prefer a hardware H.264 encoder (names usually contain the chip vendor, e.g. `OMX.MTK`, `c2.amlogic`,
`OMX.qcom`) and set `"videoEncoder": "<name>"`. Remove the key to let scrcpy choose. On Android 11+
you can set `"mirrorAudio": true`.

## 5. Android version differences

| Feature | Android 8-10 | Android 11+ |
|---|---|---|
| Connecting | *USB / network debugging*, port 5555 | port 5555 if the TV offers network debugging (TCL G14 does), otherwise *Wireless debugging* with pairing |
| Keys | `sendevent` scan codes | `keyMode keyevent` (sendevent is blocked) |
| Press and hold | `sendevent` | `holdMode hid` (virtual remote) |
| Live network monitor | Android 8 only (`xt_qtaguid`) | not available |
| Network history | `dumpsys netstats` | not available from adb on Android 14 |
| Optimize apps | `quicken` apps compiled | used apps at `verify`/`quicken` compiled (Android 14 leaves rarely used system parts at `verify` on purpose) |
| Mirroring audio | no | yes (`mirrorAudio`; may route sound away from the TV) |
| Restore points | full | full; some settings may be read-only |

## 6. Brand-specific bits

- **Key names** like `quickmenu`, `tclsettings`, `eco`, `youtubekey` are TCL buttons. On other brands
  they may do nothing; that's harmless.
- **App names** in the Apps tab come from a small built-in list in `TvRemoteLib.ps1`
  (`$script:TvAppNames`); other apps get a name from their package. Add entries there if you like.
- **Settings pages** use standard Android intents. Some TVs replace the Settings app, and a page may
  not open; the activity log shows the error.

## 7. Check that it all works

```powershell
.\tv connect 192.168.1.50     # connects and learns the MAC
.\tv info                     # model, Android version, power state
.\tv volup ; .\tv voldown     # fast keys work (volume moves one step each)
.\tv hold volup 1             # holding works (volume moves several steps)
.\tv restorepoint first-run   # take a restore point before experimenting
```
