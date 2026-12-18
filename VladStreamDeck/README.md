# VladStream Deck

Turns this PC into a video and photo server for the TV. On the PC you pick which folders or
files to share. On the TV, the VladStream Deck app shows them as a streaming-style library and
plays them straight from the PC over the home network. Nothing is copied to the TV.

## Everyday use

- **PC:** double-click **VladStream Deck** on the Desktop. A tray icon (purple play button)
  starts the server and opens the manager window. Right-click the tray icon for *Open on the TV*,
  *Start with Windows*, *Restart the server*, *Show the server log* and *Quit*.
- **TV:** open **VladStream Deck** from the apps row. It finds the PC by itself. If the PC's
  address changes, it searches again. If it can't find it, enter the address shown in the
  manager under *Server addresses*.

## Managing what is shared (PC)

In the manager window:

| Action | How |
| --- | --- |
| Share a folder | **Add folder**, pick it, name it, choose *Videos*, *Photos* or *Both* |
| Share single files | **Add files** (several at once is fine) |
| Rename a library | Click its name and type |
| Change what it shows | *Videos / Photos / Both* |
| Hide it from the TV for now | **Hide** (and **Show** to bring it back) |
| Stop sharing it | **Remove** (your files are never touched) |
| Pick up new files right away | **Rescan libraries** (it also notices new files by itself) |

Changes show on the TV straight away. The manager also shows what the TV is playing right now,
recent activity, and whether the TV app is installed or needs an update (**Install/Update** pushes
it over adb).

## The TV app

- **Home:** *Continue watching* (with progress), *Recently added*, *Recent photos*, libraries.
- **Quality badges.** Every video shows what is really inside the file, read from its headers on
  the PC (not guessed from the name): **4K**, **Dolby Vision**, **HDR10 / HDR10+ / HLG**,
  **Atmos**, plus audio format, audio languages and subtitle languages. Files the TV can't decode
  get a warning.
- **Videos / Photos:** browse folders, sort A–Z or by newest, slideshow any folder of photos.
- **Search:** across every shared library.
- **Settings:** preferred audio language, subtitles (language, size, background), autoplay
  next, resume behaviour, slideshow speed, change PC.

### Picture and sound quality

The player is built on Media3 (ExoPlayer) and is tuned for this TV (TCL G14, Realtek RTD2875P,
4K panel with Dolby Vision, HDR10, HLG and HDR10+):

- **4K HDR on the video plane.** Video goes straight to the TV's hardware video layer at full
  3840×2160 with its HDR metadata, so the panel switches into Dolby Vision or HDR mode by
  itself. The menus stay at 1080p on top.
- **Hardware decoding.** HEVC, AV1 and VP9 up to 4096×2176 at 80 Mb/s; H.264 up to 4K; Dolby
  Vision profiles 5, 8 and 9 (profile 8 falls back to its HDR10 base layer if needed).
- **Dolby sound kept intact.** Dolby Digital Plus (including Atmos) and Dolby Digital go to the
  TV's audio system as a bitstream when it accepts them, otherwise the TV's Dolby decoder
  decodes them. The TV's own player can't do this for MKV files (E-AC-3 plays silently), which
  is why the app uses Media3. Tracks the TV can't play (DTS, TrueHD) are labelled and skipped.
- **Big buffer.** Up to 3 minutes ahead, capped at about 160 MB of memory (`largeHeap`). A short
  network drop reconnects by itself and carries on from the same spot.
- **Smooth mode (tunneled playback)** in *Picture*: the video hardware keeps picture and sound
  in sync itself. Speed changes are not possible while it is on.
- **Live stats** (*Info* → *Show live stats*): codec and profile, resolution, frame rate, HDR
  type, decoder, sound output (bitstream or decoded), bitrate, network speed, buffer, dropped
  frames, and the screen's mode and HDR support.

The TV is connected by 100 Mbit Ethernet (about 92 Mb/s measured), so remuxes above about
80 Mb/s may pause to buffer. Web releases (15 to 40 Mb/s) play with plenty of headroom.

### Player

- **Exact resume.** The position is saved every few seconds on the TV and on the PC, and when
  you pause, stop or switch the TV off. Reopen the video and choose *Resume from 1:02:13* or
  *Start from the beginning*, or set Settings → *Resume automatically*.
- **Audio tracks and subtitles.** Pick audio tracks and subtitles from the video file (text, styled ASS and picture PGS subtitles), or
  subtitle files next to it (`Movie.en.srt`, `Movie.English.forced.srt`, a `Subs` folder; SRT,
  VTT, ASS/SSA).
- **Remembers your choices.** Your choice for each video is reused when you reopen it. Your
  language choice also becomes the default, so other videos start with the same audio language
  and subtitles automatically. With subtitles off, a *forced* track in the audio's language still
  shows the foreign-language lines.
- **Subtitle size, background and timing.** Timing moves earlier or later in 0.25 s or 2 s
  steps and is saved for that video.
- **Playback controls.**
  - Pause and play; 10-second skips.
  - Holding left or right seeks faster the longer you hold.
  - Speed from 0.5× to 2×; picture size: fit, fill, stretch or zoom.
  - Previous and next in the folder, with an *Up next* countdown.
  - Sleep timer, including *end of this video*; info panel (resolution, codecs, tracks).
- **Remote keys.** OK = play/pause, ←/→ = seek, ↑/↓ = controls, Back = hide controls, then exit.
  Media keys, CC (subtitles) and audio-track keys work too.
- **Formats.** If the TV can't decode a file, *Open in another player* hands it to any other
  player app installed on the TV.

## Requirements and setup on another PC

- Windows 10/11 with [Node.js](https://nodejs.org) (LTS). There are no npm packages to install.
- First run: Windows asks whether Node.js may use the network. Allow it on **private** networks.
- `launcher\Install-Shortcuts.ps1` creates the Desktop and Start menu shortcuts (add `-Startup`
  to start it with Windows).
- The PC and TV must be on the same network. The server only answers private (home-network)
  addresses. Settings can only be changed from this PC.

## Building the TV app

```powershell
.\android\build.ps1 -VersionName 1.1.1 -VersionCode 3
```

This needs a JDK (17+) and the Android SDK build-tools, with no Gradle. The first build runs
`android\tools\fetch-libs.js`, which downloads Media3 and its dependencies from Google Maven /
Maven Central into `android\libs` and checks every file against its published SHA-1. Output:
`android\build\VladStreamDeck.apk`. The manager's **Install/Update** button (or
`adb install -r`) puts it on the TV. The first build also creates your own signing key, `android\vladstream.keystore`. Keep it: updates must be signed
with the same key.

## How it works

| Part | Where | What |
| --- | --- | --- |
| Server | `server\server.js` | Node.js. Streams with HTTP range requests, JSON API, LAN discovery (UDP 8891), watch progress and preferences in `data\state.json` |
| Probe | `server\probe.js` | Reads Matroska and MP4 headers (and the HEVC SPS) for resolution, HDR / Dolby Vision, codecs and track languages. Reads a few hundred KB per file and caches the result |
| Windows helper | `server\helper\VladStreamHelper.cs` | Thumbnails (Windows shell), photo resizing with EXIF rotation, video duration, folder/file pickers |
| Manager | `server\web\manage` | Web page shown in an Edge app window (only from this PC) |
| TV interface | `server\web\tv` | Web page shown inside the TV app, with a D-pad focus engine |
| TV app | `android\` | Android TV app. WebView for browsing, native Media3 (ExoPlayer) player |
| Tray | `launcher\` | Starts and watches the server, shortcuts, *Start with Windows* |

Ports: HTTP `8890` (change it in `data\config.json`), discovery `8891/udp`.
