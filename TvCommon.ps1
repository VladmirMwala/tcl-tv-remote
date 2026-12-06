# Shared helpers for New-TvRestorePoint.ps1 and Restore-TvRestorePoint.ps1.
# Dot-source this file; it does nothing on its own.

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

# Settings never written back during a restore (wildcards allowed): changing them would
# cut the adb connection mid-restore, they are values the system bumps by itself, or they
# are volume levels that change in everyday use.
$script:SettingsNeverRestore = @(
  'global:adb_enabled', 'global:adb_wifi_enabled', 'global:development_settings_enabled',
  'global:boot_count', 'global:*_boot_count', 'global:ntp_timeout', 'secure:overview_last_stack_active_time',
  '*:*_etag', 'system:volume_*'
)

# Settings people commonly tweak that are usually absent (= system default). They are always
# recorded, as 'null' when unset, so a restore removes a tweak instead of only reporting it.
$script:SettingsAlwaysTrack = @(
  'global:window_animation_scale', 'global:transition_animation_scale', 'global:animator_duration_scale',
  'global:always_finish_activities', 'global:stay_on_while_plugged_in', 'global:debug_view_attributes',
  'system:font_scale', 'secure:display_density_forced', 'secure:long_press_timeout'
)

function Test-SettingNeverRestore([string]$Key) {
  foreach ($pattern in $script:SettingsNeverRestore) { if ($Key -like $pattern) { return $true } }
  $false
}

# TV address saved by `tv connect` / the app (tv-config.json next to these scripts).
function Get-TvConfiguredDevice {
  $path = Join-Path $PSScriptRoot 'tv-config.json'
  if (Test-Path $path) { try { $d = ([IO.File]::ReadAllText($path) | ConvertFrom-Json).device; if ($d) { return $d } } catch { } }
  throw "No TV address configured. Pass -Device <ip:5555> or run 'tv connect <tv-ip>' first."
}

function Get-AdbPath {
  $adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
  if (-not (Test-Path $adb)) { $adb = (Get-Command adb -ErrorAction SilentlyContinue).Source }
  if (-not $adb) { throw 'adb not found. Install Android platform-tools or add adb to PATH.' }
  $adb
}

function Connect-Tv([string]$Device) {
  $adb = Get-AdbPath
  if ($Device -match ':\d+$') { & $adb connect $Device | Out-Null }
  $state = (& $adb -s $Device get-state 2>&1) -join ' '
  if ($state -notmatch '^device') { throw "TV $Device is not ready (state: $state). Accept the debugging prompt on the TV and retry." }
}

# Runs a shell command on the TV and returns its output lines (stderr included).
function Invoke-TvShell([string]$Device, [string]$Command) {
  $adb = Get-AdbPath
  & $adb -s $Device shell $Command 2>&1 | ForEach-Object { "$_".TrimEnd("`r") }
}

# Shell-safe single-quoted literal for the TV's sh.
function ConvertTo-ShQuoted([string]$Text) { "'" + ($Text -replace "'", "'\''") + "'" }

function Read-TvSettings([string]$Device, [string]$Namespace) {
  $map = [ordered]@{}
  foreach ($line in Invoke-TvShell $Device "settings list $Namespace") {
    $i = $line.IndexOf('=')
    if ($i -gt 0) { $map[$line.Substring(0, $i)] = $line.Substring($i + 1) }
  }
  $map
}

# Parses `dumpsys package packages` into per-package state for user 0.
function Read-TvPackages([string]$Device) {
  $pkgs = [ordered]@{}
  $cur = $null; $inRuntime = $false; $inUser0 = $false
  foreach ($line in Invoke-TvShell $Device 'dumpsys package packages') {
    if ($line -match '^Hidden system packages:') { break }
    if ($line -match '^\s{2}Package \[(.+?)\]') {
      $cur = [ordered]@{ versionCode = $null; versionName = $null; codePath = $null; system = $false
                         installed = $true; hidden = $false; enabled = 0; runtimePermissions = [ordered]@{} }
      $pkgs[$Matches[1]] = $cur; $inRuntime = $false; $inUser0 = $false
      continue
    }
    if (-not $cur) { continue }
    if ($line -match '^\s+versionCode=(\d+)') { $cur.versionCode = [long]$Matches[1] }
    elseif ($line -match '^\s+versionName=(.*)$') { $cur.versionName = $Matches[1] }
    elseif ($line -match '^\s+codePath=(.*)$') { $cur.codePath = $Matches[1] }
    elseif ($line -match '^\s+pkgFlags=\[(.*)\]') { $cur.system = $Matches[1] -match '\bSYSTEM\b' }
    elseif ($line -match '^\s+User (\d+):.*installed=(\w+).*hidden=(\w+).*enabled=(\d+)') {
      $inUser0 = $Matches[1] -eq '0'; $inRuntime = $false
      if ($inUser0) { $cur.installed = $Matches[2] -eq 'true'; $cur.hidden = $Matches[3] -eq 'true'; $cur.enabled = [int]$Matches[4] }
    }
    elseif ($line -match '^\s+runtime permissions:') { $inRuntime = $inUser0 }
    elseif ($inRuntime -and $line -match '^\s+([\w\.]+): granted=(\w+)(?:, flags=\[(.*)\])?') {
      $cur.runtimePermissions[$Matches[1]] = [ordered]@{ granted = $Matches[2] -eq 'true'; flags = "$($Matches[3])".Trim() }
    }
    elseif ($line -match '^\s+\S.*:\s*$') { $inRuntime = $false }
  }
  $pkgs
}

function Get-TvState([string]$Device) {
  $state = [ordered]@{
    capturedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    device     = $Device
    model      = (Invoke-TvShell $Device 'getprop ro.product.model') -join ''
    serial     = (Invoke-TvShell $Device 'getprop ro.serialno') -join ''   # identifies the TV; restores refuse another TV's points
    android    = (Invoke-TvShell $Device 'getprop ro.build.version.release') -join ''
    build      = (Invoke-TvShell $Device 'getprop ro.build.fingerprint') -join ''
    home       = (Invoke-TvShell $Device 'cmd package resolve-activity --brief -c android.intent.category.HOME -a android.intent.action.MAIN') | Select-Object -Last 1
    # Override values only ("" = no override); set with `wm density` / `wm size`.
    density    = ((Invoke-TvShell $Device 'wm density') | Where-Object { $_ -match '^Override' }) -replace '^.*:\s*', '' -join ''
    size       = ((Invoke-TvShell $Device 'wm size') | Where-Object { $_ -match '^Override' }) -replace '^.*:\s*', '' -join ''
    packages   = Read-TvPackages $Device
    settings   = [ordered]@{
      system = Read-TvSettings $Device 'system'
      secure = Read-TvSettings $Device 'secure'
      global = Read-TvSettings $Device 'global'
    }
  }
  foreach ($k in $script:SettingsAlwaysTrack) {
    $ns, $key = $k -split ':', 2
    if (-not $state.settings[$ns].Contains($key)) { $state.settings[$ns][$key] = 'null' }
  }
  $state
}

# $null if a restore point belongs to this TV, otherwise the reason it doesn't. Serial numbers decide
# when both are known; older points (no serial) fall back to model and Android major version.
function Test-TvSameDevice($Snapshot, $Current) {
  if ($Snapshot.serial -and $Current.serial) {
    if ($Snapshot.serial -ne $Current.serial) { return "it was taken on another TV (serial $($Snapshot.serial), this TV is $($Current.serial))" }
    return $null
  }
  if ($Snapshot.model -ne $Current.model) { return "it was taken on a $($Snapshot.model), this TV is a $($Current.model)" }
  if ((("$($Snapshot.android)" -split '\.')[0]) -ne (("$($Current.android)" -split '\.')[0])) { return "it was taken on Android $($Snapshot.android), this TV runs Android $($Current.android)" }
  $null
}

function Save-Json($Object, [string]$Path) {
  [IO.File]::WriteAllText($Path, ($Object | ConvertTo-Json -Depth 8), $script:Utf8NoBom)
}

# Turns ConvertFrom-Json objects back into name->value pairs.
function Get-Props($Obj) { if ($Obj) { $Obj.PSObject.Properties } else { @() } }
