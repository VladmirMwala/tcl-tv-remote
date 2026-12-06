# Compares the TV with a restore point and reverts the differences.
# Dry run by default (shows what would change). Add -Apply to make the changes.
#
# Usage:  .\Restore-TvRestorePoint.ps1                          # dry run against the newest restore point
#         .\Restore-TvRestorePoint.ps1 -Apply                   # revert to the newest restore point
#         .\Restore-TvRestorePoint.ps1 -Point 2026-10-27_153000 -Apply
#         .\Restore-TvRestorePoint.ps1 -Apply -RemoveNewApps -DeleteNewSettings   # full rollback
param(
  [string]$Point,
  [string]$Device,             # default: the TV address saved by `tv connect`
  [switch]$Apply,
  [switch]$RemoveNewApps,      # uninstall user apps installed after the restore point
  [switch]$DeleteNewSettings,  # delete settings keys created after the restore point
  [switch]$SkipSettings,
  [switch]$SkipPermissions,
  [switch]$AllowDifferentTv    # apply a restore point taken on another TV (normally refused)
)
. (Join-Path $PSScriptRoot 'TvCommon.ps1')
if (-not $Device) { $Device = Get-TvConfiguredDevice }

$points = Join-Path $PSScriptRoot 'restore-points'
if (-not $Point) { $Point = (Get-ChildItem $points -Directory | Sort-Object Name | Select-Object -Last 1).FullName }
elseif (-not (Test-Path $Point)) { $Point = Join-Path $points $Point }
if (-not $Point -or -not (Test-Path (Join-Path $Point 'state.json'))) { throw "Restore point not found: $Point" }

$snap = [IO.File]::ReadAllText((Join-Path $Point 'state.json')) | ConvertFrom-Json
Write-Host "Restore point: $(Split-Path $Point -Leaf)  (captured $($snap.capturedAt))"
Connect-Tv $Device
Write-Host 'Reading current TV state...'
$now = Get-TvState $Device
$mismatch = Test-TvSameDevice $snap $now
if ($mismatch -and -not $AllowDifferentTv) {
  throw "This restore point doesn't belong to the connected TV: $mismatch. Restoring it would make this TV copy another TV's apps and settings. Take a restore point on this TV instead (or pass -AllowDifferentTv if you really mean it)."
}

$actions = New-Object System.Collections.ArrayList   # @{ Order; What; Shell | Adb }
$notes = New-Object System.Collections.ArrayList
function Add-Action($Order, $What, $Shell, $Adb) { [void]$actions.Add([pscustomobject]@{ Order = $Order; What = $What; Shell = $Shell; Adb = $Adb }) }

# --- Packages -------------------------------------------------------------
$snapPkgs = @{}; foreach ($p in Get-Props $snap.packages) { $snapPkgs[$p.Name] = $p.Value }
foreach ($name in $snapPkgs.Keys | Sort-Object) {
  $s = $snapPkgs[$name]; $c = $now.packages[$name]
  if (-not $c) {
    $apkDir = Join-Path $Point "apks\$name"
    $apks = @(Get-ChildItem $apkDir -Filter *.apk -ErrorAction SilentlyContinue | ForEach-Object FullName)
    if ($apks.Count -eq 1) { Add-Action 1 "Reinstall removed app $name (app data is not restored)" $null (@('install', '-r') + $apks) }
    elseif ($apks.Count -gt 1) { Add-Action 1 "Reinstall removed app $name (app data is not restored)" $null (@('install-multiple', '-r') + $apks) }
    else { [void]$notes.Add("$name is gone and no APK was saved for it; reinstall it from the Play Store.") }
    continue
  }
  if ($s.installed -and -not $c.installed) { Add-Action 1 "Re-install $name for user 0" "pm install-existing --user 0 $name" }
  if (-not $s.installed -and $c.installed) { Add-Action 1 "Remove $name for user 0 (kept on system)" "pm uninstall -k --user 0 $name" }
  if ($s.installed) {
    $wasOn = $s.enabled -lt 2; $isOn = $c.enabled -lt 2
    if ($wasOn -and -not $isOn) { Add-Action 2 "Enable $name" "pm enable --user 0 $name" }
    if (-not $wasOn -and $isOn) { Add-Action 2 "Disable $name" "pm disable-user --user 0 $name" }
    if ($s.hidden -ne $c.hidden) {
      $verb = if ($s.hidden) { 'hide' } else { 'unhide' }
      Add-Action 2 "$verb $name" "pm $verb --user 0 $name"
    }
  }
  if ($s.versionCode -and $c.versionCode -and $s.versionCode -ne $c.versionCode) {
    [void]$notes.Add("$name version changed $($s.versionName) -> $($c.versionName) (app versions are not rolled back).")
  }
  if (-not $SkipPermissions -and $s.installed -and $c.installed) {
    foreach ($perm in Get-Props $s.runtimePermissions) {
      $cp = $c.runtimePermissions[$perm.Name]
      if (-not $cp -or $cp.granted -eq $perm.Value.granted) { continue }
      if ("$($cp.flags)" -match 'SYSTEM_FIXED|POLICY_FIXED') { [void]$notes.Add("$name $($perm.Name) is fixed by the system; left as is."); continue }
      $verb = if ($perm.Value.granted) { 'grant' } else { 'revoke' }
      Add-Action 3 "$verb $($perm.Name) for $name" "pm $verb $name $($perm.Name)"
    }
  }
}
foreach ($name in $now.packages.Keys | Where-Object { -not $snapPkgs.ContainsKey($_) } | Sort-Object) {
  $c = $now.packages[$name]
  if (-not $c.system -and $RemoveNewApps) { Add-Action 1 "Uninstall new app $name (deletes its data)" "pm uninstall $name" }
  else { [void]$notes.Add("New package since restore point: $name$(if (-not $c.system) { ' (use -RemoveNewApps to uninstall)' })") }
}

# --- Settings -------------------------------------------------------------
if (-not $SkipSettings) {
  foreach ($ns in 'system', 'secure', 'global') {
    $snapSet = @{}; foreach ($kv in Get-Props $snap.settings.$ns) { $snapSet[$kv.Name] = "$($kv.Value)" }
    # A tracked key missing from an older restore point was unset at that time.
    foreach ($k in $script:SettingsAlwaysTrack) { $kns, $kkey = $k -split ':', 2; if ($kns -eq $ns -and -not $snapSet.ContainsKey($kkey)) { $snapSet[$kkey] = 'null' } }
    $curSet = $now.settings[$ns]
    foreach ($key in $snapSet.Keys | Sort-Object) {
      if (Test-SettingNeverRestore "${ns}:$key") { continue }
      $want = $snapSet[$key]; $have = if ($curSet.Contains($key)) { "$($curSet[$key])" } else { $null }
      if ($have -ceq $want) { continue }
      if ($want -eq 'null') {
        if ($null -ne $have -and $have -ne 'null') { Add-Action 4 "Delete $ns/$key (was unset)" "settings delete $ns $key" }
        continue
      }
      $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($want))
      Add-Action 4 "Set $ns/$key = '$want' (now '$have')" "settings put $ns $key `"`$(echo $b64 | base64 -d)`""
    }
    foreach ($key in $curSet.Keys | Where-Object { -not $snapSet.ContainsKey($_) } | Sort-Object) {
      if ((Test-SettingNeverRestore "${ns}:$key") -or "$($curSet[$key])" -eq 'null') { continue }
      if ($DeleteNewSettings) { Add-Action 4 "Delete new setting $ns/$key (= '$($curSet[$key])')" "settings delete $ns $key" }
      else { [void]$notes.Add("New setting since restore point: $ns/$key = '$($curSet[$key])' (use -DeleteNewSettings to remove)") }
    }
  }
}

if ($snap.home -and $now.home -and $snap.home -ne $now.home) {
  Add-Action 5 "Set home launcher back to $($snap.home)" "cmd package set-home-activity --user 0 $($snap.home)"
}

foreach ($wm in 'density', 'size') {
  $want = "$($snap.$wm)"; $have = "$($now[$wm])"
  if ($null -eq $snap.$wm -or $want -eq $have) { continue }   # older restore points have no display info
  if ($want) { Add-Action 5 "Set screen $wm back to $want (now $have)" "wm $wm $want" }
  else { Add-Action 5 "Reset screen $wm override (now $have)" "wm $wm reset" }
}

# --- Report / apply -------------------------------------------------------
$ordered = @($actions | Sort-Object Order)
Write-Host ''
if ($ordered.Count -eq 0) { Write-Host 'The TV already matches the restore point. Nothing to change.' -ForegroundColor Green }
else { Write-Host "$($ordered.Count) change(s) needed:" -ForegroundColor Yellow; $ordered | ForEach-Object { Write-Host "  - $($_.What)" } }
if ($notes.Count) { Write-Host "`nNotes (not changed automatically):"; $notes | ForEach-Object { Write-Host "  * $_" } }

if ($ordered.Count -eq 0) { return }
if (-not $Apply) { Write-Host "`nDry run only. Re-run with -Apply to make these changes." -ForegroundColor Cyan; return }

$adb = Get-AdbPath
$log = Join-Path $Point ("restore-log_{0}.txt" -f (Get-Date -Format 'yyyy-MM-dd_HHmmss'))
$failed = 0
foreach ($a in $ordered) {
  $out = if ($a.Adb) { (& $adb -s $Device @($a.Adb) 2>&1 | ForEach-Object { "$_" }) -join ' ' } else { (Invoke-TvShell $Device $a.Shell) -join ' ' }
  $bad = $out -match 'Exception|Error|Failure|not allowed|Unknown'
  if ($bad) { $failed++ }
  $line = "[{0}] {1} -> {2}" -f $(if ($bad) { 'FAIL' } else { ' OK ' }), $a.What, $out.Trim()
  Write-Host $line -ForegroundColor $(if ($bad) { 'Red' } else { 'Gray' })
  Add-Content -Path $log -Value $line -Encoding UTF8
}
Write-Host "`nApplied $($ordered.Count - $failed)/$($ordered.Count) changes. Log: $log"
Write-Host 'Run again without -Apply to confirm the TV now matches. Restart the TV if an app looks stale.'
