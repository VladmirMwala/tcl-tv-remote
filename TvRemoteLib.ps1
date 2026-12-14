# Shared TV control functions for tv.ps1 (command line) and TvRemote.ps1 (desktop app).
# Dot-source this file; it does nothing on its own.

. (Join-Path $PSScriptRoot 'TvCommon.ps1')

$script:TvRoot       = $PSScriptRoot
$script:TvConfigPath = Join-Path $PSScriptRoot 'tv-config.json'
$script:TvCaptures   = Join-Path $PSScriptRoot 'captures'
$script:TvDevice     = $null    # "ip:port", from tv-config.json (set with `tv connect <ip>` or the app's Connect box)
$script:TvShell      = $null    # persistent `adb shell` used by the desktop app for instant key presses
$script:TvAppCache   = $null
$script:TvMac        = $null    # Ethernet MAC, learned from the PC's ARP table on connect; used only by Start-TvWake
# Remote-control input device on the TV. TCL/MediaTek sets expose the IR remote as event0.
$script:TvRemoteInput = '/dev/input/event0'
$script:TvVideoEncoder = $null  # scrcpy --video-encoder (e.g. OMX.MTK.VIDEO.ENCODER.AVC); $null lets scrcpy choose
$script:TvKeyOverrides = $null  # "remoteKeys" in tv-config.json: { "name": scancode } for TVs with a different layout
# How keys are sent ("keyMode"): 'sendevent' writes scan codes to the remote's input device (fast on
# Android 8-10); 'keyevent' uses Android key codes via `input keyevent` (Android 11+ blocks sendevent,
# but `input` is fast there). Holding ("holdMode"): 'sendevent', or 'hid' = a virtual remote created
# with Android's `hid` tool (real button-down/up), or 'repeat' = repeated presses while held.
$script:TvKeyMode = 'sendevent'
$script:TvHoldMode = 'sendevent'
$script:TvHid = $null           # persistent `hid -` process (holdMode 'hid')
$script:TvConfigExtra = [ordered]@{}   # unknown keys in tv-config.json, kept when the file is rewritten
# Quick-launch buttons (packages), "favorites" in tv-config.json. Missing apps are skipped.
$script:TvDefaultFavorites = @('com.google.android.youtube.tv', 'com.netflix.ninja', 'com.tcl.tv', 'com.android.vending')
$script:TvFavorites = $script:TvDefaultFavorites
# All TV-specific values live in tv-config.json; see docs/other-tvs.md.
if (Test-Path $script:TvConfigPath) {
  try {
    $cfg = [IO.File]::ReadAllText($script:TvConfigPath) | ConvertFrom-Json
    foreach ($p in $cfg.PSObject.Properties) {
      switch ($p.Name) {
        'device'       { $script:TvDevice = $p.Value }
        'mac'          { $script:TvMac = $p.Value }
        'remoteInput'  { $script:TvRemoteInput = $p.Value }
        'videoEncoder' { $script:TvVideoEncoder = $p.Value }
        'remoteKeys'   { $script:TvKeyOverrides = $p.Value }
        'favorites'    { $script:TvFavorites = @($p.Value) }
        'keyMode'      { $script:TvKeyMode = $p.Value }
        'holdMode'     { $script:TvHoldMode = $p.Value }
        default        { $script:TvConfigExtra[$p.Name] = $p.Value }
      }
    }
  } catch { }
}

# Remote-control scan codes from the TV's own key layout (/vendor/usr/keylayout/mtkinp_events.kl).
# Injected into the remote's input device, so the TV treats them exactly like the physical remote.
$script:TvRemoteKeys = [ordered]@{
  power = 116; home = 204; back = 158; menu = 139; exit = 174
  up = 103; down = 108; left = 105; right = 106; ok = 28
  volup = 115; voldown = 114; mute = 113; chup = 402; chdown = 403
  input = 220; tv = 502; hdmi1 = 598; hdmi2 = 599; hdmi3 = 594; hdmi4 = 597
  play = 515; pause = 516; stop = 578; rewind = 579; ff = 577; prev = 574; next = 576; record = 208
  red = 398; green = 399; yellow = 400; blue = 401
  info = 232; guide = 213; epg = 365; quickmenu = 456; tclsettings = 561; captions = 229
  list = 395; lastchannel = 548; zoom = 372; lang = 199; eco = 542; usb = 236; youtubekey = 245
  '0' = 11; '1' = 2; '2' = 3; '3' = 4; '4' = 5; '5' = 6; '6' = 7; '7' = 8; '8' = 9; '9' = 10
}
if ($script:TvKeyOverrides) {
  foreach ($p in $script:TvKeyOverrides.PSObject.Properties) { $script:TvRemoteKeys[$p.Name.ToLower()] = [int]$p.Value }
}
# Keys the remote doesn't have; sent as Android key events (slower, ~1.3 s).
$script:TvAndroidKeys = [ordered]@{
  playpause = 85; search = 84; sleep = 223; wake = 224; settings = 176; enter = 66; delete = 67
  pageup = 92; pagedown = 93; assist = 219
}
$script:TvKeyAliases = @{
  select = 'ok'; center = 'ok'; 'vol+' = 'volup'; 'vol-' = 'voldown'; 'ch+' = 'chup'; 'ch-' = 'chdown'
  source = 'input'; fastforward = 'ff'; previous = 'prev'; wakeup = 'wake'; backspace = 'delete'
}

$script:TvAppNames = @{
  'com.google.android.youtube.tv' = 'YouTube'; 'com.netflix.ninja' = 'Netflix'; 'com.android.vending' = 'Play Store'
  'com.android.tv.settings' = 'Settings'; 'org.videolan.vlc' = 'VLC'; 'com.apple.atve.androidtv.appletv' = 'Apple TV'
  'com.tcl.browser' = 'TCL Browser'; 'com.tcl.tv' = 'Live TV'
  'com.tcl.ui_mediaCenter' = 'Media Center'; 'com.tcl.MultiScreenInteraction_TV' = 'T-Cast'
  'com.google.android.katniss' = 'Google Search'; 'com.tcl.videoplayer' = 'Video Player'
  'com.tcl.imageplayer' = 'Photo Player'; 'com.tcl.audioplayer' = 'Music Player'; 'com.google.android.tvlauncher' = 'Home'
  'com.tcl.partnercustomizer' = 'TCL T-Key'; 'com.tcl.tvweishi' = 'TV Guard'
  'com.google.android.apps.mediashell' = 'Chromecast'; 'com.google.android.gms' = 'Google Play services'
  'com.google.android.tv.remote.service' = 'Remote service'; 'com.tcl.settings' = 'TCL Settings'
  'com.google.android.tvrecommendations' = 'Recommendations'; 'com.tcl.versionUpdateApp' = 'TCL Updater'
  'com.android.systemui' = 'System UI'; 'com.google.android.tts' = 'Text-to-speech'
  'com.google.android.backdrop' = 'Screensaver'; 'com.google.android.webview' = 'WebView'
  'com.google.android.apps.tv.launcherx' = 'Home'; 'com.google.android.apps.tv.dreamx' = 'Screensaver'
  'com.iqiyi.i18n.tv' = 'iQIYI'; 'com.amazon.amazonvideo.livingroom' = 'Prime Video'
  'com.google.android.youtube.tvmusic' = 'YouTube Music'
  'com.google.android.music' = 'Play Music'; 'com.google.android.play.games' = 'Play Games'; 'tv.wuaki.apptv' = 'Rakuten TV'
}

# Personal display names: "appNames": { "package": "Name" } in tv-config.json (kept out of the code).
if ($script:TvConfigExtra.Contains('appNames')) {
  foreach ($p in $script:TvConfigExtra['appNames'].PSObject.Properties) { $script:TvAppNames[$p.Name] = "$($p.Value)" }
}

$script:TvSettingsPages = [ordered]@{
  main = 'android.settings.SETTINGS'; wifi = 'android.settings.WIFI_SETTINGS'
  apps = 'android.settings.APPLICATION_SETTINGS'; display = 'android.settings.DISPLAY_SETTINGS'
  sound = 'android.settings.SOUND_SETTINGS'; date = 'android.settings.DATE_SETTINGS'
  developer = 'android.settings.APPLICATION_DEVELOPMENT_SETTINGS'; about = 'android.settings.DEVICE_INFO_SETTINGS'
  accessibility = 'android.settings.ACCESSIBILITY_SETTINGS'; bluetooth = 'android.settings.BLUETOOTH_SETTINGS'
}

function Set-TvDevice([string]$Device, [switch]$NoSave) {
  if ($Device -notmatch ':\d+$') { $Device = "${Device}:5555" }
  $script:TvDevice = $Device; $script:TvAppCache = $null
  if (-not $NoSave) { Save-TvConfig }
}

function Save-TvConfig {
  $cfg = [ordered]@{ device = $script:TvDevice; mac = $script:TvMac; keyMode = $script:TvKeyMode; holdMode = $script:TvHoldMode; remoteInput = $script:TvRemoteInput }
  if ($script:TvVideoEncoder) { $cfg.videoEncoder = $script:TvVideoEncoder }
  if ($script:TvKeyOverrides) { $cfg.remoteKeys = $script:TvKeyOverrides }
  if (Compare-Object @($script:TvFavorites) @($script:TvDefaultFavorites) -SyncWindow 0) { $cfg.favorites = @($script:TvFavorites) }
  foreach ($k in $script:TvConfigExtra.Keys) { $cfg[$k] = $script:TvConfigExtra[$k] }
  Save-Json $cfg $script:TvConfigPath
}

function Assert-TvDevice {
  if (-not $script:TvDevice) { throw "No TV address set yet. Run 'tv connect <tv-ip>' or enter it in the app's Connect box." }
}

function Invoke-Tv([string]$Command) { Assert-TvDevice; Invoke-TvShell $script:TvDevice $Command }

function Get-TvHost { Assert-TvDevice; ($script:TvDevice -split ':')[0] }

# Quick TCP probe of the adb port, so checks on a TV in standby return in under a second.
function Test-TvPort([int]$TimeoutMs = 800) {
  if (-not $script:TvDevice) { return $false }
  $c = New-Object Net.Sockets.TcpClient
  try { $c.ConnectAsync((Get-TvHost), [int](($script:TvDevice -split ':')[1])).Wait($TimeoutMs) -and $c.Connected } catch { $false } finally { $c.Dispose() }
}

# Checks only; never wakes the TV.
function Test-TvConnection {
  if (-not (Test-TvPort)) { return $false }
  $adb = Get-AdbPath
  & $adb connect $script:TvDevice 2>&1 | Out-Null
  $ok = ((& $adb -s $script:TvDevice get-state 2>&1) -join '') -match '^device'
  if ($ok -and -not $script:TvMac) { [void](Update-TvMac) }   # remember the MAC for "Turn on" while the TV is awake
  $ok
}

function Resolve-TvKeyName([string]$Name) {
  $n = $Name.ToLower()
  if ($script:TvKeyAliases.ContainsKey($n)) { $n = $script:TvKeyAliases[$n] }
  $n
}

function Get-TvKeyNames { @($script:TvRemoteKeys.Keys) + @($script:TvAndroidKeys.Keys) }

# Android key codes for the remote's buttons (keyMode 'keyevent'). Buttons with no standard Android
# key (TCL-only ones such as eco or usb) are missing here and reported as unavailable on that TV.
$script:TvRemoteAndroidCodes = @{
  power = 26; home = 3; back = 4; menu = 82; exit = 111
  up = 19; down = 20; left = 21; right = 22; ok = 23
  volup = 24; voldown = 25; mute = 164; chup = 166; chdown = 167
  input = 178; tv = 170; hdmi1 = 243; hdmi2 = 244; hdmi3 = 245; hdmi4 = 246
  play = 126; pause = 127; stop = 86; rewind = 89; ff = 90; prev = 88; next = 87; record = 130
  red = 183; green = 184; yellow = 185; blue = 186
  info = 165; guide = 172; epg = 172; quickmenu = 176; tclsettings = 176; captions = 175
  list = 256; lastchannel = 229; zoom = 255; lang = 222
  '0' = 7; '1' = 8; '2' = 9; '3' = 10; '4' = 11; '5' = 12; '6' = 13; '7' = 14; '8' = 15; '9' = 16
}

# HID consumer-control usages for the virtual remote (holdMode 'hid'); Linux maps them to the same
# keys a Bluetooth TV remote sends.
$script:TvHidUsages = @{
  up = 0x42; down = 0x43; left = 0x44; right = 0x45; ok = 0x41; menu = 0x40; home = 0x223; back = 0x224
  volup = 0xE9; voldown = 0xEA; mute = 0xE2; chup = 0x9C; chdown = 0x9D; power = 0x30
  play = 0xB0; pause = 0xB1; playpause = 0xCD; ff = 0xB3; rewind = 0xB4; next = 0xB5; prev = 0xB6; stop = 0xB7
}
# Report descriptor: one 16-bit consumer-control usage per report (Usage Page 0x0C, array 0..0x3FF).
$script:TvHidDescriptor = '[5,12,9,1,161,1,21,0,38,255,3,25,0,42,255,3,117,16,149,1,129,0,192]'

function Get-TvKeyCommand([string]$Name, [int]$Repeat = 1) {
  $n = Resolve-TvKeyName $Name
  if ($script:TvKeyMode -eq 'keyevent') {
    $code = if ($script:TvRemoteAndroidCodes.ContainsKey($n)) { $script:TvRemoteAndroidCodes[$n] } elseif ($script:TvAndroidKeys.Contains($n)) { $script:TvAndroidKeys[$n] } else { $null }
    if ($null -ne $code) { return 'input keyevent ' + ((@("$code") * $Repeat) -join ' ') }
    if ($script:TvRemoteKeys.Contains($n)) { throw "The '$Name' button isn't available on this TV." }
    throw "Unknown key '$Name'. Known keys: $((Get-TvKeyNames) -join ', ')"
  }
  if ($script:TvRemoteKeys.Contains($n)) {
    $c = $script:TvRemoteKeys[$n]; $d = $script:TvRemoteInput
    $one = "sendevent $d 1 $c 1; sendevent $d 0 0 0; sendevent $d 1 $c 0; sendevent $d 0 0 0"
    return (@($one) * $Repeat) -join '; '
  }
  if ($script:TvAndroidKeys.Contains($n)) { return (@("input keyevent $($script:TvAndroidKeys[$n])") * $Repeat) -join '; ' }
  throw "Unknown key '$Name'. Known keys: $((Get-TvKeyNames) -join ', ')"
}

function Open-TvShell {
  Close-TvShell
  $psi = New-Object System.Diagnostics.ProcessStartInfo (Get-AdbPath), "-s $($script:TvDevice) shell"
  $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
  $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
  $p = [System.Diagnostics.Process]::Start($psi)
  $p.StandardInput.NewLine = "`n"
  $p.BeginOutputReadLine(); $p.BeginErrorReadLine()   # drain and discard
  $script:TvShell = $p
}

function Close-TvShell {
  if ($script:TvShell) {
    try { if (-not $script:TvShell.HasExited) { $script:TvShell.StandardInput.WriteLine('exit'); if (-not $script:TvShell.WaitForExit(500)) { $script:TvShell.Kill() } } } catch { }
    $script:TvShell = $null
  }
}

function Send-TvKey([string]$Name, [int]$Repeat = 1) {
  $cmd = Get-TvKeyCommand $Name $Repeat
  if ($script:TvShell) {
    if ($script:TvShell.HasExited) { Open-TvShell }
    $script:TvShell.StandardInput.WriteLine($cmd); $script:TvShell.StandardInput.Flush()
  } else { Invoke-Tv $cmd | Out-Null }
}

# Press-and-hold for remote keys: key-down now, key-up later. While a key is down the TV
# repeats it by itself (about 500 ms delay, then several per second), like holding the remote.
# Only remote keys can be held; Android-only keys are single presses.
function Get-TvHoldCommand([string]$Name, [bool]$Down) {
  $n = Resolve-TvKeyName $Name
  if (-not $script:TvRemoteKeys.Contains($n)) { throw "'$Name' can't be held; only remote keys can." }
  $c = $script:TvRemoteKeys[$n]; $d = $script:TvRemoteInput
  "sendevent $d 1 $c $(if ($Down) { 1 } else { 0 }); sendevent $d 0 0 0"
}

# One `hid` JSON line: a consumer-control report pressing $Usage (0 = release).
function Get-TvHidReport([int]$Usage) { '{"id":1,"command":"report","report":[' + ($Usage -band 0xFF) + ',' + ($Usage -shr 8) + ']}' }

function Get-TvHidUsage([string]$Name) {
  $n = Resolve-TvKeyName $Name
  if (-not $script:TvHidUsages.ContainsKey($n)) { throw "'$Name' can't be held on this TV." }
  $script:TvHidUsages[$n]
}

$script:TvHidRegister = '{"id":1,"command":"register","name":"TV Remote (PC)","vid":6353,"pid":1,"bus":"usb","descriptor":' + $script:TvHidDescriptor + '}'

# Starts the virtual remote: a persistent `hid -` process fed JSON lines. Registration takes ~2 s.
function Open-TvHid {
  Close-TvHid
  $psi = New-Object System.Diagnostics.ProcessStartInfo (Get-AdbPath), "-s $($script:TvDevice) shell hid -"
  $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
  $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
  $p = [System.Diagnostics.Process]::Start($psi)
  $p.StandardInput.NewLine = "`n"
  $p.BeginOutputReadLine(); $p.BeginErrorReadLine()
  $p.StandardInput.WriteLine($script:TvHidRegister); $p.StandardInput.Flush()
  $script:TvHid = [pscustomobject]@{ Process = $p; ReadyAt = (Get-Date).AddMilliseconds(2000) }
}

function Close-TvHid {
  if ($script:TvHid) {
    try { $script:TvHid.Process.StandardInput.Close(); if (-not $script:TvHid.Process.WaitForExit(1500)) { $script:TvHid.Process.Kill() } } catch { }
    $script:TvHid = $null
  }
}

function Send-TvHidReport([int]$Usage) {
  if (-not $script:TvHid -or $script:TvHid.Process.HasExited) { Open-TvHid }
  $wait = ($script:TvHid.ReadyAt - (Get-Date)).TotalMilliseconds
  if ($wait -gt 0) { Start-Sleep -Milliseconds ([int]$wait) }   # first use only: let the device register
  $script:TvHid.Process.StandardInput.WriteLine((Get-TvHidReport $Usage)); $script:TvHid.Process.StandardInput.Flush()
}

function Send-TvKeyDown([string]$Name) {
  if ($script:TvHoldMode -eq 'hid') { Send-TvHidReport (Get-TvHidUsage $Name); return }
  $cmd = Get-TvHoldCommand $Name $true
  if (-not $script:TvShell -or $script:TvShell.HasExited) { Open-TvShell }
  $script:TvShell.StandardInput.WriteLine($cmd); $script:TvShell.StandardInput.Flush()
}

function Send-TvKeyUp([string]$Name) {
  if ($script:TvHoldMode -eq 'hid') { Send-TvHidReport 0; return }
  $cmd = Get-TvHoldCommand $Name $false
  if ($script:TvShell -and -not $script:TvShell.HasExited) { $script:TvShell.StandardInput.WriteLine($cmd); $script:TvShell.StandardInput.Flush() }
  else { Invoke-Tv $cmd | Out-Null }   # the shell died mid-hold: still make sure the key is released
}

# Holds a key for a number of seconds as one command on the TV, so the release can't be lost.
function Invoke-TvHold([string]$Name, [double]$Seconds = 3) {
  $Seconds = [Math]::Max(0.1, [Math]::Min(120, $Seconds))
  if ($script:TvHoldMode -eq 'hid') {
    $ms = [int]($Seconds * 1000)
    $lines = @($script:TvHidRegister, '{"id":1,"command":"delay","duration":2000}', (Get-TvHidReport (Get-TvHidUsage $Name)),
               ('{"id":1,"command":"delay","duration":' + $ms + '}'), (Get-TvHidReport 0), '{"id":1,"command":"delay","duration":300}')
    $tmp = [IO.Path]::GetTempFileName()
    try {
      [IO.File]::WriteAllText($tmp, (($lines -join "`n") + "`n"), $script:Utf8NoBom)
      & (Get-AdbPath) -s $script:TvDevice push $tmp /data/local/tmp/tvhold.json 2>&1 | Out-Null
    } finally { Remove-Item $tmp -ErrorAction SilentlyContinue }
    Invoke-Tv 'hid /data/local/tmp/tvhold.json; rm -f /data/local/tmp/tvhold.json' | Out-Null
    return
  }
  Invoke-Tv ("{0}; sleep {1}; {2}" -f (Get-TvHoldCommand $Name $true), $Seconds.ToString([Globalization.CultureInfo]::InvariantCulture), (Get-TvHoldCommand $Name $false)) | Out-Null
}

function Send-TvText([string]$Text, [switch]$Enter) {
  if ($Text -match '[^\x20-\x7E]') { throw 'Only plain ASCII text can be typed this way. For other characters, paste into the scrcpy mirror window with Alt+V.' }
  if ($Text) { Invoke-Tv ("input text " + (ConvertTo-ShQuoted ($Text -replace ' ', '%s'))) | Out-Null }
  if ($Enter) { Invoke-Tv 'input keyevent 66' | Out-Null }
}

function Open-TvUrl([string]$Url) {
  if ($Url -notmatch '^[a-z][\w+.-]*:') { $Url = "https://$Url" }
  $pkg = if ($Url -match '(youtube\.com|youtu\.be)/') { ' com.google.android.youtube.tv' } else { '' }
  Invoke-Tv ("am start -a android.intent.action.VIEW -d " + (ConvertTo-ShQuoted $Url) + $pkg)
}

function Get-TvAppName([string]$Package) {
  if ($script:TvAppNames.ContainsKey($Package)) { return $script:TvAppNames[$Package] }
  $last = ($Package -split '\.')[-1]
  if ($last -in 'tv', 'android', 'app', 'apptv', 'ninja') { $last = ($Package -split '\.')[-2] }
  (Get-Culture).TextInfo.ToTitleCase($last)
}

# Launchable apps: everything on the TV home screen (leanback launcher), plus user-installed
# phone-style apps. System LAUNCHER entries are skipped: on this TV they are internal tools
# (setup wizard, OTA, factory data copy) that shouldn't be started by accident.
function Get-TvApps([switch]$Refresh) {
  if ($script:TvAppCache -and -not $Refresh) { return $script:TvAppCache }
  $apps = [ordered]@{}
  $userApps = (Invoke-Tv 'pm list packages -3') -replace '^package:', ''
  foreach ($cat in 'LEANBACK_LAUNCHER', 'LAUNCHER') {
    foreach ($line in Invoke-Tv "cmd package query-activities --brief -a android.intent.action.MAIN -c android.intent.category.$cat") {
      if ($line -notmatch '^\s+([\w\.]+)/([\w\.\$]+)\s*$') { continue }
      $pkg = $Matches[1]; $activity = $Matches[2]
      if ($apps.Contains($pkg) -or ($cat -eq 'LAUNCHER' -and $userApps -notcontains $pkg)) { continue }
      $apps[$pkg] = [pscustomobject]@{ Name = Get-TvAppName $pkg; Package = $pkg; Component = "$pkg/$activity" }
    }
  }
  $script:TvAppCache = @($apps.Values | Sort-Object Name)
  $script:TvAppCache
}

function Find-TvApp([string]$NameOrPackage) {
  $apps = Get-TvApps
  $q = $NameOrPackage.Trim()
  $hit = $apps | Where-Object { $_.Package -eq $q -or $_.Name -eq $q } | Select-Object -First 1
  if (-not $hit) { $hit = $apps | Where-Object { $_.Name -like "*$q*" -or $_.Package -like "*$q*" } | Select-Object -First 1 }
  if (-not $hit) { throw "No launchable app matches '$NameOrPackage'. Run 'tv apps' to list them." }
  $hit
}

function Start-TvApp([string]$NameOrPackage) {
  $app = Find-TvApp $NameOrPackage
  Invoke-Tv "am start -n $($app.Component)" | Out-Null
  $app
}

function Stop-TvApp([string]$NameOrPackage) {
  $pkg = if ($NameOrPackage -match '^[\w]+(\.[\w]+)+$') { $NameOrPackage } else { (Find-TvApp $NameOrPackage).Package }
  Invoke-Tv "am force-stop $pkg" | Out-Null
  $pkg
}

function Get-TvForegroundApp {
  # Android 10+ lists the focused window under `window displays`; Android 8-9 under `window windows`.
  foreach ($cmd in 'dumpsys window displays', 'dumpsys window windows') {
    $line = (Invoke-Tv $cmd) | Where-Object { $_ -match 'mCurrentFocus=Window\{.* u0 ' } | Select-Object -First 1
    if ($line -match 'u0 ([\w\.]+)/') { return [pscustomobject]@{ Name = Get-TvAppName $Matches[1]; Package = $Matches[1] } }
  }
}

# `media` was removed in Android 12; `cmd media_session` replaces it with the same output.
function Get-TvVolume {
  foreach ($cmd in 'cmd media_session volume --stream 3 --get', 'media volume --stream 3 --get') {
    $line = (Invoke-Tv $cmd) | Where-Object { $_ -match 'volume is' } | Select-Object -First 1
    if ($line -match 'volume is (\d+) in range \[(\d+)\.\.(\d+)\]') { return [pscustomobject]@{ Volume = [int]$Matches[1]; Min = [int]$Matches[2]; Max = [int]$Matches[3] } }
  }
}

# Sets the volume directly; some TVs (newer TCL sets) accept the command but ignore it, so the
# result is checked and any difference is made up with volume-key presses.
function Set-TvVolume([int]$Level) {
  $cmd = if ((Invoke-Tv 'cmd media_session volume --stream 3 --get') -match 'volume is') { 'cmd media_session' } else { 'media' }
  Invoke-Tv "$cmd volume --stream 3 --set $Level" | Out-Null
  $v = Get-TvVolume
  if ($v -and $v.Volume -ne $Level) {
    $diff = $Level - $v.Volume
    Invoke-Tv (Get-TvKeyCommand $(if ($diff -gt 0) { 'volup' } else { 'voldown' }) ([Math]::Abs($diff))) | Out-Null
    Start-Sleep -Milliseconds 500
    $v = Get-TvVolume
  }
  $v
}

function Get-TvPowerState {
  $w = (Invoke-Tv 'dumpsys power') | Where-Object { $_ -match 'mWakefulness=' } | Select-Object -First 1
  ("$w" -replace '.*mWakefulness=', '').Trim()
}

function New-TvCaptureName([string]$Ext) {
  New-Item -ItemType Directory -Force $script:TvCaptures | Out-Null
  Join-Path $script:TvCaptures ("tv_{0}.{1}" -f (Get-Date -Format 'yyyy-MM-dd_HHmmss'), $Ext)
}

# True when an image is (almost) entirely black: sampled on a 64x36 grid.
function Test-TvImageBlack([string]$Path) {
  Add-Type -AssemblyName System.Drawing
  $b = [Drawing.Bitmap]::FromFile($Path)
  try {
    $lit = 0; $n = 0
    for ($x = 0; $x -lt $b.Width; $x += [Math]::Max(1, [int]($b.Width / 64))) {
      for ($y = 0; $y -lt $b.Height; $y += [Math]::Max(1, [int]($b.Height / 36))) { $c = $b.GetPixel($x, $y); $n++; if ($c.R + $c.G + $c.B -gt 36) { $lit++ } }
    }
    $lit -lt [Math]::Max(1, $n / 100)
  } finally { $b.Dispose() }
}

# Some TV chips (Realtek, used by newer TCL sets) have a screencap "-s" source option: 0 = menus only
# (the default), 2 = menus + video. Video plays on a separate hardware layer, so the default leaves it
# black. The full capture is tried first; the TV may refuse it (TCL's capture service blocks adb with
# PERMISSION_DENIED), and then the menus-only capture is used.
$script:TvScreencapHasSource = $null
function Save-TvScreenshot {
  $out = New-TvCaptureName 'png'
  if ($null -eq $script:TvScreencapHasSource) { $script:TvScreencapHasSource = [bool]((Invoke-Tv 'screencap -h 2>&1') -match 'osd&video') }
  $full = $false
  if ($script:TvScreencapHasSource) {
    $full = ((Invoke-Tv 'screencap -s 2 -p /sdcard/tv_capture.png && stat -c %s /sdcard/tv_capture.png') -join '') -match '^[1-9]\d*$'
  }
  if (-not $full) { Invoke-Tv 'screencap -p /sdcard/tv_capture.png' | Out-Null }
  & (Get-AdbPath) -s $script:TvDevice pull /sdcard/tv_capture.png $out 2>&1 | Out-Null
  Invoke-Tv 'rm -f /sdcard/tv_capture.png' | Out-Null
  if (-not (Test-Path $out) -or (Get-Item $out).Length -eq 0) { throw 'Screenshot failed.' }
  $out
  if (Test-TvImageBlack $out) {
    if ($script:TvScreencapHasSource -and -not $full) {
      "The picture is black because video was playing: this TV only lets the PC capture its menus and apps, not the video layer (TCL blocks it). Screenshots of menus, the home screen and app screens work; to capture video, use your phone's camera."
    } else {
      "The picture is black: the app on screen is protected from screenshots (most streaming apps block them)."
    }
  }
}

function Save-TvRecording([int]$Seconds = 15) {
  $Seconds = [Math]::Max(1, [Math]::Min(180, $Seconds))
  $out = New-TvCaptureName 'mp4'
  Invoke-Tv "screenrecord --time-limit $Seconds --bit-rate 6000000 /sdcard/tv_record.mp4" | Out-Null
  & (Get-AdbPath) -s $script:TvDevice pull /sdcard/tv_record.mp4 $out 2>&1 | Out-Null
  Invoke-Tv 'rm -f /sdcard/tv_record.mp4' | Out-Null
  if (-not (Test-Path $out)) { throw 'Recording failed.' }
  $out
}

function Start-TvMirror([switch]$ScreenOff, [switch]$Record) {
  $scrcpy = Join-Path $script:TvRoot 'scrcpy\scrcpy.exe'
  if (-not (Test-Path $scrcpy)) { throw "scrcpy not found. Download the Windows release from https://github.com/Genymobile/scrcpy/releases and unzip it into the 'scrcpy' folder next to this app." }
  Assert-TvDevice
  $scArgs = @('-s', $script:TvDevice, '--window-title', '"TV"', '--force-adb-forward', '--video-codec=h264',
              '--max-size', '1280', '--video-bit-rate', '6M', '--max-fps', '30')
  if ($script:TvVideoEncoder) { $scArgs += "--video-encoder=$($script:TvVideoEncoder)" }   # see `scrcpy --list-encoders`
  if (-not $script:TvConfigExtra['mirrorAudio']) { $scArgs += '--no-audio' }              # audio needs Android 11+
  if ($ScreenOff) { $scArgs += '--turn-screen-off' }
  $file = $null
  if ($Record) { $file = New-TvCaptureName 'mkv'; $scArgs += @('--record', "`"$file`"") }
  $env:ADB = Get-AdbPath
  Start-Process -FilePath $scrcpy -ArgumentList $scArgs -WindowStyle Hidden | Out-Null
  $file
}

function Get-TvMediaType([string]$Path) {
  switch -regex ([IO.Path]::GetExtension($Path).ToLower()) {
    '^\.(mp4|mkv|avi|mov|webm|m4v|ts|wmv|flv)$' { 'video/*'; break }
    '^\.(mp3|flac|wav|m4a|aac|ogg|opus|wma)$'  { 'audio/*'; break }
    '^\.(jpg|jpeg|png|gif|bmp|webp)$'          { 'image/*'; break }
    default { '*/*' }
  }
}

# Copies a PC file to the TV's Download folder and opens it (videos and music in VLC).
function Send-TvFile([string]$Path, [switch]$Open) {
  if (-not (Test-Path $Path)) { throw "File not found: $Path" }
  $name = Split-Path $Path -Leaf
  $remote = "/sdcard/Download/$name"
  $out = (& (Get-AdbPath) -s $script:TvDevice push $Path $remote 2>&1 | ForEach-Object { "$_" }) -join ' '
  if ($out -notmatch 'pushed') { throw "Copy failed: $out" }
  if ($Open) {
    $type = Get-TvMediaType $Path
    $pkg = if ($type -match '^(video|audio)' -and (Get-TvApps | Where-Object Package -eq 'org.videolan.vlc')) { ' org.videolan.vlc' } else { '' }
    $uri = 'file://' + ((($remote -split '/') | ForEach-Object { [uri]::EscapeDataString($_) }) -join '/')
    Invoke-Tv ("am start -a android.intent.action.VIEW -d " + (ConvertTo-ShQuoted $uri) + " -t '$type'$pkg") | Out-Null
  }
  $remote
}

function Open-TvSettings([string]$Page = 'main') {
  $p = $Page.ToLower()
  if (-not $script:TvSettingsPages.Contains($p)) { throw "Unknown settings page '$Page'. Pages: $($script:TvSettingsPages.Keys -join ', ')" }
  Invoke-Tv "am start -a $($script:TvSettingsPages[$p])"
}

function Get-TvInfo {
  $mem = @{}; foreach ($l in Invoke-Tv 'cat /proc/meminfo') { if ($l -match '^(\w+):\s+(\d+)') { $mem[$Matches[1]] = [long]$Matches[2] } }
  $avail = if ($mem.MemAvailable) { $mem.MemAvailable } else { $mem.MemFree + $mem.Cached }
  $df = (Invoke-Tv 'df -h /data') | Select-Object -Last 1
  $fg = Get-TvForegroundApp; $vol = Get-TvVolume
  [ordered]@{
    Device     = $script:TvDevice
    Model      = (Invoke-Tv 'getprop ro.product.model') -join ''
    Android    = (Invoke-Tv 'getprop ro.build.version.release') -join ''
    Chip       = (Invoke-Tv 'getprop ro.board.platform') -join ''
    Power      = Get-TvPowerState
    Foreground = if ($fg) { "$($fg.Name) ($($fg.Package))" } else { '?' }
    Volume     = if ($vol) { "$($vol.Volume) / $($vol.Max)" } else { '?' }
    Memory     = '{0:N0} MB free of {1:N0} MB' -f ($avail / 1024), ($mem.MemTotal / 1024)
    Storage    = (($df -split '\s+')[3]) + ' free of ' + (($df -split '\s+')[1])
    Animations = Get-TvAnimationSpeed
    Uptime     = ((Invoke-Tv 'uptime') -join '').Trim()
  }
}

function Restart-Tv { Invoke-Tv 'reboot' | Out-Null }

# --- Speed and maintenance ---------------------------------------------------------
# All of these are safe and need no restore point: closing background apps (they restart on
# demand), clearing caches (apps keep their data), and compiling apps the way Android's own
# idle maintenance would. None of them touches the app on screen except "restart app".

# Available memory in MB from /proc/meminfo (instant; `dumpsys meminfo` takes ~5 s on this chip).
# Uses MemAvailable, the kernel's estimate of memory usable without swapping; older kernels lack
# it, so fall back to MemFree + Cached.
function ConvertFrom-TvProcMeminfo([string[]]$Lines) {
  $kb = @{}
  foreach ($l in $Lines) { if ($l -match '^(\w+):\s+(\d+)') { $kb[$Matches[1]] = [long]$Matches[2] } }
  $avail = if ($kb.ContainsKey('MemAvailable')) { $kb['MemAvailable'] } else { $kb['MemFree'] + $kb['Cached'] }
  [int]($avail / 1024)
}

# CPU busy percentage from two "cpu ..." lines of /proc/stat taken a moment apart.
function Measure-TvCpuBusy([string]$First, [string]$Second) {
  $a = @(($First -split '\s+')[1..7] | ForEach-Object { [long]$_ })
  $b = @(($Second -split '\s+')[1..7] | ForEach-Object { [long]$_ })
  $d = 0..6 | ForEach-Object { $b[$_] - $a[$_] }
  $total = ($d | Measure-Object -Sum).Sum
  if ($total -le 0) { return 0 }
  [int][Math]::Round(100 * ($total - $d[3] - $d[4]) / $total)   # idle and iowait are fields 4 and 5
}

# Compile filter per package from `dumpsys package dexopt` (which wraps long lines mid-word).
# Android 8-13: "...[status=kOatUpToDate, compilation_filter=quicken]". Android 14 (ART service): per
# file, "path: .../base.apk" then "arm: [status=speed-profile] [reason=...]"; the base APK counts.
function ConvertFrom-TvDexopt([string[]]$Lines) {
  $blocks = [regex]::Split(($Lines -join "`n"), '(?m)^\s*\[([\w\.]+)\]\s*$')
  $map = [ordered]@{}
  for ($i = 1; $i -lt $blocks.Count; $i += 2) {
    $text = $blocks[$i + 1]
    $m = [regex]::Match(($text -replace '\s*\n\s*', ''), 'compilation_filter=([a-z-]+)')
    if (-not $m.Success) { $m = [regex]::Match($text, '/base\.apk\s*\n\s*\w+: \[status=([a-z-]+)\]') }
    if (-not $m.Success) { $m = [regex]::Match($text, '\[status=([a-z-]+)\]') }
    if ($m.Success) { $map[$blocks[$i]] = $m.Groups[1].Value }
  }
  $map
}

# Filters that mean "not optimized yet" (after an install/update, before idle maintenance ran).
$script:TvUnoptimizedFilters = @('quicken', 'verify', 'interpret-only', 'extract', 'assume-verified', 'space-profile')

# Only apps people actually use count: launchable apps, the home screen and Play services.
# (Android 14 leaves rarely used system components at "verify" on purpose; compiling those
# would cost time and storage for nothing.)
function Get-TvUnoptimizedApps {
  $map = ConvertFrom-TvDexopt (Invoke-Tv 'dumpsys package dexopt')
  $used = @(Get-TvApps -Refresh | ForEach-Object Package) + @((Get-TvHomePackage), 'com.google.android.gms', 'com.google.android.tts')
  @($map.Keys | Where-Object { $used -contains $_ -and $script:TvUnoptimizedFilters -contains $map[$_] })
}

function Get-TvFreeRam { ConvertFrom-TvProcMeminfo (Invoke-Tv 'cat /proc/meminfo') }

function Get-TvCachedCount { @((Invoke-Tv 'dumpsys activity processes') | Where-Object { $_ -match '\(cch' }).Count }

function Get-TvHealth {
  $stat = @(Invoke-Tv 'head -1 /proc/stat; sleep 1; head -1 /proc/stat')
  $df = ((Invoke-Tv 'df -h /data') | Select-Object -Last 1) -split '\s+'
  $unopt = @(Get-TvUnoptimizedApps)
  [ordered]@{
    'Free memory'   = "$(Get-TvFreeRam) MB"
    'Background'    = "$(Get-TvCachedCount) cached apps"
    'CPU busy'      = "$(Measure-TvCpuBusy $stat[0] $stat[1])% (real use; the load average is inflated by driver threads)"
    'Storage'       = "$($df[3]) free of $($df[1])"
    'Not optimized' = if ($unopt) { "$($unopt.Count): " + (($unopt | ForEach-Object { Get-TvAppName $_ }) -join ', ') } else { 'none' }
    'Animations'    = Get-TvAnimationSpeed
    'Uptime'        = (((Invoke-Tv 'uptime') -join '') -replace '^\s*\S+\s+up\s+', '' -replace ',\s+\d+ users?.*$', '').Trim()
  }
}

# Closes background (cached) apps; the app on screen and system services are left alone.
function Invoke-TvBoost {
  $beforeRam = Get-TvFreeRam; $beforeCached = Get-TvCachedCount
  Invoke-Tv 'am kill-all' | Out-Null
  Start-Sleep -Seconds 2
  $afterRam = Get-TvFreeRam; $afterCached = Get-TvCachedCount
  if ($afterRam - $beforeRam -ge 5) { "Freed {0} MB: {1} -> {2} MB free, background apps {3} -> {4}." -f ($afterRam - $beforeRam), $beforeRam, $afterRam, $beforeCached, $afterCached }
  else { "Memory was already free ({0} MB); closed {1} background app(s)." -f $afterRam, [Math]::Max(0, $beforeCached - $afterCached) }
}

# Deletes app cache files (not app data or logins) to free storage.
function Invoke-TvCacheClean {
  $free = { [long](((Invoke-Tv 'df /data') | Select-Object -Last 1) -split '\s+')[3] }   # 1K blocks
  $before = & $free
  Invoke-Tv 'pm trim-caches 999G' | Out-Null
  $after = & $free
  "Cleared app caches: freed {0:N0} MB of storage." -f (($after - $before) / 1024)
}

# Compiles apps that Android hasn't optimized since their last update, using the profile-guided
# mode Android's own idle maintenance uses. Apps open and run faster afterwards.
function Optimize-TvApps([string[]]$Packages) {
  if (-not $Packages) { $Packages = Get-TvUnoptimizedApps }
  if (-not $Packages) { return 'All apps are already optimized.' }
  foreach ($p in $Packages) {
    $t = Measure-Command { $out = (Invoke-Tv "cmd package compile -m speed-profile $p") -join ' ' }
    "{0}: {1} ({2:N0} s)" -f (Get-TvAppName $p), $(if ($out -match 'Success') { 'optimized' } else { "failed: $out" }), $t.TotalSeconds
  }
  $left = @(Get-TvUnoptimizedApps)
  if ($left) { "Still not optimized (no usage profile yet; use them and run again): $(($left | ForEach-Object { Get-TvAppName $_ }) -join ', ')" }
  else { 'All apps are optimized.' }
}

# --- What is holding memory ------------------------------------------------------

# "Total PSS by process" from `dumpsys meminfo`: process name, pid and memory in KB.
function ConvertFrom-TvMeminfoProcesses([string[]]$Lines) {
  $in = $false
  foreach ($l in $Lines) {
    if ($l -match '^Total PSS by process:') { $in = $true; continue }
    if (-not $in) { continue }
    if ($l -notmatch '\S') { break }
    if ($l -match '^\s*([\d,]+)K:\s+(\S+)\s+\(pid (\d+)') {
      [pscustomobject]@{ Process = $Matches[2]; Pid = [int]$Matches[3]; Kb = [long]($Matches[1] -replace ',', '') }
    }
  }
}

# Process states from `dumpsys activity processes`: pid -> @{ Type; Reason; Persistent }.
function ConvertFrom-TvProcessStates([string[]]$Lines) {
  $map = @{}
  foreach ($l in $Lines) {
    # e.g. "    PERS #29: pers  F/ /PER  trm:15 2066:com.android.systemui/u0a26 (fixed)"
    # Android 14: "    PERS #23: sys  F/ /PER  LCMNFU  t: 0 1006:system/1000 (fixed)"
    if ($l -match '^\s*(Proc|PERS)\s*#\s*\d+:\s+(\S+)\s+.+?\s+(?:trm|t):\s*\d+\s+(\d+):[^/\s]+/\S+\s+\((.+?)\)') {
      $map[[int]$Matches[3]] = @{ Type = $Matches[2]; Reason = $Matches[4]; Persistent = $Matches[1] -eq 'PERS' }
    }
  }
  $map
}

# Plain-language state for a process, and whether the user may close it.
function Get-TvProcessState($State) {
  if (-not $State) { return @{ Label = 'System (native)'; Closable = $false } }
  if ($State.Persistent -or $State.Reason -eq 'fixed') { return @{ Label = 'System (always running)'; Closable = $false } }
  switch -regex ($State.Reason) {
    'top-activity'      { return @{ Label = 'On screen'; Closable = $true } }
    '^home$'            { return @{ Label = 'Home screen'; Closable = $true } }
    '^cch'              { return @{ Label = 'Cached (idle)'; Closable = $true } }
    'fg-service'        { return @{ Label = 'Foreground service'; Closable = $true } }
    'service|provider'  { return @{ Label = 'Background service'; Closable = $true } }
  }
  @{ Label = 'Background'; Closable = $true }
}

# Apps and processes sorted by memory held, with their state.
function Get-TvMemoryUsage {
  $states = ConvertFrom-TvProcessStates (Invoke-Tv 'dumpsys activity processes')
  foreach ($p in ConvertFrom-TvMeminfoProcesses (Invoke-Tv 'dumpsys meminfo')) {
    $pkg = ($p.Process -split ':')[0]
    $s = Get-TvProcessState $states[$p.Pid]
    $name = if ($pkg -match '\.') { Get-TvAppName $pkg } else { $p.Process }
    if ($p.Process -match ':(.+)$') { $name += " ($($Matches[1]))" }
    [pscustomobject]@{ Name = $name; Process = $p.Process; Package = $pkg; Pid = $p.Pid; MB = [Math]::Round($p.Kb / 1024, 1); State = $s.Label; Closable = $s.Closable }
  }
}

# Closes one app (force-stop). System processes are refused.
function Stop-TvProcessApp([string]$Process) {
  $row = Get-TvMemoryUsage | Where-Object Process -eq $Process | Select-Object -First 1
  if (-not $row) { return "$Process is no longer running." }
  if (-not $row.Closable -or $row.Package -notmatch '\.') { return "$($row.Name) is part of the TV's system and was left running." }
  Invoke-Tv "am force-stop $($row.Package)" | Out-Null
  "Closed $($row.Name) (freed about $($row.MB) MB)."
}

# One click: free memory, optimize apps, clear caches, and fast animations if still at the default.
function Invoke-TvOptimizeAll {
  '1/4 Free memory: ' + (Invoke-TvBoost)
  '2/4 Optimize apps:'
  Optimize-TvApps | ForEach-Object { "    $_" }
  '3/4 ' + (Invoke-TvCacheClean)
  $anim = Get-TvAnimationSpeed
  if ($anim -like 'normal*') { '4/4 Animations: ' + (Set-TvAnimationSpeed 'fast') + ' (undo: Speed tab > Normal)' }
  else { "4/4 Animations: already $anim" }
  "Done. Free memory now: $(Get-TvFreeRam) MB."
}

function Get-TvHomePackage {
  $line = (Invoke-Tv 'cmd package resolve-activity --brief -c android.intent.category.HOME -a android.intent.action.MAIN') | Select-Object -Last 1
  ($line -split '/')[0].Trim()
}

# Restarts the home screen app (fixes a slow or stuck home screen); press Home brings it back.
function Restart-TvHome {
  $homePkg = Get-TvHomePackage
  Invoke-Tv "am force-stop $homePkg" | Out-Null
  Invoke-Tv (Get-TvKeyCommand 'home') | Out-Null
  "Restarted the home screen ($(Get-TvAppName $homePkg))."
}

# Force-stops the app on screen and opens it again (fixes a frozen or laggy app).
function Restart-TvForegroundApp {
  $fg = Get-TvForegroundApp
  if (-not $fg) { throw "Couldn't tell which app is on screen." }
  if ($fg.Package -eq (Get-TvHomePackage)) { return Restart-TvHome }
  Invoke-Tv "am force-stop $($fg.Package)" | Out-Null
  $app = Get-TvApps | Where-Object Package -eq $fg.Package | Select-Object -First 1
  if ($app) { Invoke-Tv "am start -n $($app.Component)" | Out-Null; "Restarted $($fg.Name)." }
  else { "Closed $($fg.Name); it has no launcher entry, so open it again from the TV." }
}

function Add-TvFavorite([string]$Package) {
  $list = @($script:TvFavorites | Where-Object { $_ -ne $Package })
  $script:TvFavorites = @($Package) + $list | Select-Object -First 4
  Save-TvConfig
  $script:TvFavorites
}

# --- Power -------------------------------------------------------------------
# The TV only turns on when Start-TvWake is called (the app's "Turn on" button or `tv on`).
# Nothing else sends a Wake-on-LAN packet; status checks and reconnects never wake it.

# Wake-on-LAN magic packet: 6 x 0xFF followed by the MAC address repeated 16 times (102 bytes).
function New-TvMagicPacket([string]$Mac) {
  if ($Mac -notmatch '^([0-9a-f]{2}[:-]){5}[0-9a-f]{2}$') { throw "Not a valid MAC address: '$Mac'." }
  $bytes = $Mac -split '[:-]' | ForEach-Object { [Convert]::ToByte($_, 16) }
  , [byte[]](@(0xFF) * 6 + ($bytes * 16))
}

function Send-TvMagicPacket {
  if (-not $script:TvMac) { throw "The TV's MAC address isn't known yet. Connect once while the TV is on, so it can be learned." }
  $packet = New-TvMagicPacket $script:TvMac
  $prefix = ((Get-TvHost) -split '\.')[0..2] -join '.'
  $locals = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -like "$prefix.*" } | ForEach-Object IPAddress)
  if (-not $locals) { $locals = @('0.0.0.0') }
  foreach ($ip in $locals) {
    $u = New-Object Net.Sockets.UdpClient (New-Object Net.IPEndPoint ([Net.IPAddress]::Parse($ip)), 0)
    $u.EnableBroadcast = $true
    foreach ($dst in '255.255.255.255', "$prefix.255") { foreach ($port in 9, 7) { [void]$u.Send($packet, $packet.Length, $dst, $port) } }
    $u.Close()
  }
}

# Turns the TV on: Wake-on-LAN wakes its network (~4 s), then the Android WAKEUP key turns the screen on.
function Start-TvWake([int]$TimeoutSec = 40) {
  $t0 = Get-Date
  if (-not (Test-TvPort)) {
    Send-TvMagicPacket
    $n = 0
    while (-not (Test-TvPort 700)) {
      if (((Get-Date) - $t0).TotalSeconds -gt $TimeoutSec) { throw "The TV didn't respond to Wake-on-LAN within $TimeoutSec s. Turn it on with the remote; it may be fully powered off (mains) or on a network without broadcast." }
      if ((++$n % 8) -eq 0) { Send-TvMagicPacket }
    }
  }
  # The network answers a few seconds before adb is ready; wait for adb before sending the wake key.
  $adb = Get-AdbPath
  & $adb disconnect $script:TvDevice 2>&1 | Out-Null
  while ($true) {
    & $adb connect $script:TvDevice 2>&1 | Out-Null
    if (((& $adb -s $script:TvDevice get-state 2>&1) -join '') -match '^device' -and (Get-TvPowerState)) { break }
    if (((Get-Date) - $t0).TotalSeconds -gt $TimeoutSec) { throw "The TV's network woke up but adb didn't become ready within $TimeoutSec s." }
    Start-Sleep -Milliseconds 700
  }
  if ((Get-TvPowerState) -ne 'Awake') { Invoke-Tv 'input keyevent 224' | Out-Null }
  Start-Sleep -Milliseconds 1500
  $state = Get-TvPowerState
  "TV is {0} after {1:N1} s." -f $(if ($state -eq 'Awake') { 'on' } else { "'$state'" }), ((Get-Date) - $t0).TotalSeconds
}

# Standby, exactly like the remote's power button (only sent if the TV is on).
function Stop-TvPower {
  if (-not (Test-TvPort)) { return 'The TV is already off (not reachable).' }
  if ((Get-TvPowerState) -eq 'Asleep') { return 'The TV is already in standby.' }   # Awake or Dreaming (screensaver) = on
  Invoke-Tv (Get-TvKeyCommand 'power') | Out-Null
  'TV is going to standby.'
}

# Learns the TV's MAC from this PC's ARP table (no traffic to the TV beyond what already happened).
function Update-TvMac {
  $n = Get-NetNeighbor -IPAddress (Get-TvHost) -ErrorAction SilentlyContinue | Where-Object { $_.LinkLayerAddress -match '^([0-9A-F]{2}-){5}[0-9A-F]{2}$' -and $_.LinkLayerAddress -ne '00-00-00-00-00-00' } | Select-Object -First 1
  if ($n) { $m = $n.LinkLayerAddress.ToLower() -replace '-', ':'; if ($m -ne $script:TvMac) { $script:TvMac = $m; Save-TvConfig } }
  $script:TvMac
}

# --- Network monitor ---------------------------------------------------------
$script:TvUidNames = @{ 0 = 'Android system (root)'; 1000 = 'Android system'; 1001 = 'Phone/radio'; 1013 = 'Media server'
  1019 = 'DRM server'; 1020 = 'mDNS (device discovery)'; 1021 = 'GPS'; 1051 = 'DNS'; 2000 = 'adb (this PC)'; 9999 = 'Unknown' }
$script:TvUidCache = $null

function Get-TvUidMap([switch]$Refresh) {
  if ($script:TvUidCache -and -not $Refresh) { return $script:TvUidCache }
  $map = @{}
  foreach ($l in Invoke-Tv 'pm list packages -U') {
    if ($l -match '^package:(\S+) uid:(\d+)') {
      $u = [int]$Matches[2]
      if (-not $map.ContainsKey($u)) { $map[$u] = New-Object System.Collections.ArrayList }
      [void]$map[$u].Add($Matches[1])
    }
  }
  $names = @{}
  foreach ($u in $map.Keys) {
    $names[$u] = if ($script:TvUidNames.ContainsKey($u)) { $script:TvUidNames[$u] }
                 elseif ($map[$u].Count -eq 1) { Get-TvAppName $map[$u][0] }
                 else {
                   $known = $map[$u] | Where-Object { $script:TvAppNames.ContainsKey($_) } | Select-Object -First 1
                   (Get-TvAppName $(if ($known) { $known } else { $map[$u][0] })) + " (+$($map[$u].Count - 1) shared)"
                 }
  }
  foreach ($u in $script:TvUidNames.Keys) { if (-not $names.ContainsKey($u)) { $names[$u] = $script:TvUidNames[$u] } }
  $script:TvUidCache = [pscustomobject]@{ Names = $names; Packages = $map }
  $script:TvUidCache
}

function Get-TvUidName([int]$Uid) {
  $m = Get-TvUidMap
  if ($m.Names.ContainsKey($Uid)) { $m.Names[$Uid] } else { "uid $Uid" }
}

# Bytes per app since boot (all interfaces except loopback), from the kernel's per-UID counters.
function Get-TvTrafficSnapshot {
  $tot = @{}
  foreach ($l in Invoke-Tv 'cat /proc/net/xt_qtaguid/stats') {
    $f = $l -split '\s+'
    if ($f.Count -lt 8 -or $f[0] -eq 'idx' -or $f[1] -eq 'lo' -or $f[2] -ne '0x0') { continue }
    $u = [int]$f[3]
    if (-not $tot.ContainsKey($u)) { $tot[$u] = @([long]0, [long]0) }
    $tot[$u][0] += [long]$f[5]; $tot[$u][1] += [long]$f[7]
  }
  [pscustomobject]@{ Time = Get-Date; Bytes = $tot }
}

function ConvertFrom-TvHexAddress([string]$Hex) {
  $ipHex, $portHex = $Hex -split ':'
  $port = [Convert]::ToInt32($portHex, 16)
  if ($ipHex.Length -eq 32) {
    if ($ipHex.Substring(0, 24) -ne '0000000000000000FFFF0000') { return $null }   # skip real IPv6
    $ipHex = $ipHex.Substring(24)
  }
  $b = for ($i = 6; $i -ge 0; $i -= 2) { [Convert]::ToByte($ipHex.Substring($i, 2), 16) }
  [pscustomobject]@{ Ip = ($b -join '.'); Port = $port }
}

# Open TCP connections per app (established only), from /proc/net/tcp and tcp6.
function Get-TvConnections([int]$Uid = -1) {
  foreach ($file in '/proc/net/tcp', '/proc/net/tcp6') {
    foreach ($l in Invoke-Tv "cat $file") {
      $f = $l.Trim() -split '\s+'
      if ($f.Count -lt 8 -or $f[0] -eq 'sl' -or $f[3] -ne '01') { continue }
      $u = [int]$f[7]; if ($Uid -ge 0 -and $u -ne $Uid) { continue }
      $r = ConvertFrom-TvHexAddress $f[2]
      if ($r -and $r.Ip -ne '127.0.0.1') { [pscustomobject]@{ Uid = $u; App = Get-TvUidName $u; Ip = $r.Ip; Port = $r.Port } }
    }
  }
}

# Per-app totals from Android's network history (kept for months), split into on-screen / background.
function Get-TvNetHistory {
  $tot = @{}; $since = $null; $sec = ''; $cur = $null; $fg = $false
  foreach ($l in Invoke-Tv 'dumpsys netstats --full --uid') {
    if ($l -match '^\s*(UID stats|UID tag stats|Dev stats|Xt stats):') { $sec = $Matches[1]; $cur = $null; continue }
    if ($sec -ne 'UID stats') { continue }
    if ($l -match 'uid=(-?\d+) set=(\S+) tag=0x0') { $cur = [int]$Matches[1]; $fg = $Matches[2] -eq 'FOREGROUND'; continue }
    if ($l -match 'uid=') { $cur = $null; continue }
    if ($null -ne $cur -and $l -match 'st=(\d+) rb=(\d+) rp=\d+ tb=(\d+)') {
      if (-not $tot.ContainsKey($cur)) { $tot[$cur] = @([long]0, [long]0, [long]0, [long]0) }
      $tot[$cur][0] += [long]$Matches[2]; $tot[$cur][1] += [long]$Matches[3]
      if ($fg) { $tot[$cur][2] += [long]$Matches[2]; $tot[$cur][3] += [long]$Matches[3] }
      $st = [long]$Matches[1]; if ($st -gt 1500000000 -and (-not $since -or $st -lt $since)) { $since = $st }   # ignore pre-2017 clock-reset buckets
    }
  }
  $epoch = [datetime]'1970-01-01'
  foreach ($u in $tot.Keys) {
    [pscustomobject]@{ Uid = $u; App = Get-TvUidName $u; Down = $tot[$u][0]; Up = $tot[$u][1]; DownOnScreen = $tot[$u][2]; UpOnScreen = $tot[$u][3]
                       Since = if ($since) { $epoch.AddSeconds($since).ToLocalTime() } else { $null } }
  }
}

function Format-TvBytes([double]$Bytes) {
  if ($Bytes -ge 1GB) { '{0:N1} GB' -f ($Bytes / 1GB) } elseif ($Bytes -ge 1MB) { '{0:N1} MB' -f ($Bytes / 1MB) }
  elseif ($Bytes -ge 1KB) { '{0:N0} KB' -f ($Bytes / 1KB) } else { '{0:N0} B' -f $Bytes }
}
function Format-TvRate([double]$BytesPerSec) { if ($BytesPerSec -lt 1) { '-' } else { (Format-TvBytes $BytesPerSec) + '/s' } }

$script:TvAnimationKeys = 'window_animation_scale', 'transition_animation_scale', 'animator_duration_scale'

# Animation speed: 'normal' (1x, system default), 'fast' (0.5x), 'off' (0), or a scale like 0.75.
function Set-TvAnimationSpeed([string]$Speed) {
  $v = switch ($Speed.ToLower()) { 'normal' { '1' } 'fast' { '0.5' } 'off' { '0' } default { $Speed } }
  if ($v -notmatch '^\d+(\.\d+)?$') { throw "Use normal, fast, off or a number like 0.5." }
  foreach ($k in $script:TvAnimationKeys) {
    if ($v -eq '1') { Invoke-Tv "settings delete global $k" | Out-Null } else { Invoke-Tv "settings put global $k $v" | Out-Null }
  }
  Get-TvAnimationSpeed
}

function Get-TvAnimationSpeed {
  $v = (Invoke-Tv "settings get global $($script:TvAnimationKeys[0])") -join ''
  switch ($v) { 'null' { 'normal (1x)' } '1' { 'normal (1x)' } '1.0' { 'normal (1x)' } '0.5' { 'fast (0.5x)' } '0' { 'off' } '0.0' { 'off' } default { "${v}x" } }
}

function Get-TvRestorePoints {
  $dir = Join-Path $script:TvRoot 'restore-points'
  if (Test-Path $dir) { @(Get-ChildItem $dir -Directory | Where-Object { Test-Path (Join-Path $_.FullName 'state.json') } | Sort-Object Name -Descending | ForEach-Object Name) }
}

function New-TvRestorePointHere([string]$Name, [switch]$SkipApks) {
  $a = @{ Device = $script:TvDevice }; if ($Name) { $a.Name = $Name }; if ($SkipApks) { $a.SkipApks = $true }
  & (Join-Path $script:TvRoot 'New-TvRestorePoint.ps1') @a *>&1 | ForEach-Object { "$_" }
}

function Invoke-TvRestore([string]$Point, [switch]$Apply, [switch]$Full) {
  $a = @{ Device = $script:TvDevice }; if ($Point) { $a.Point = $Point }
  if ($Apply) { $a.Apply = $true }; if ($Full) { $a.RemoveNewApps = $true; $a.DeleteNewSettings = $true }
  & (Join-Path $script:TvRoot 'Restore-TvRestorePoint.ps1') @a *>&1 | ForEach-Object { "$_" }
}
