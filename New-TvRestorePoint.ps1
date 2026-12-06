# Captures the TV's current state as a restore point.
# Usage:  .\New-TvRestorePoint.ps1 [-Name before-experiment] [-Device <tv-ip>:5555] [-SkipApks]
# Without -Device, the TV address saved by `tv connect` is used.
param(
  [string]$Name,
  [string]$Device,
  [switch]$SkipApks
)
. (Join-Path $PSScriptRoot 'TvCommon.ps1')
if (-not $Device) { $Device = Get-TvConfiguredDevice }

Connect-Tv $Device
$stamp = Get-Date -Format 'yyyy-MM-dd_HHmmss'
$folder = if ($Name) { "${stamp}_$($Name -replace '[^\w\-]', '-')" } else { $stamp }
$dir = Join-Path $PSScriptRoot "restore-points\$folder"
New-Item -ItemType Directory -Force $dir | Out-Null
Write-Host "Capturing TV state into $dir"

$state = Get-TvState $Device
Save-Json $state (Join-Path $dir 'state.json')

# Raw dumps for reference (not used by the restore script).
$raw = Join-Path $dir 'raw'
New-Item -ItemType Directory -Force $raw | Out-Null
$dumps = [ordered]@{
  'getprop.txt'              = 'getprop'
  'dumpsys_package.txt'      = 'dumpsys package packages'
  'packages_all.txt'         = 'pm list packages -u -f -i --show-versioncode'
  'packages_disabled.txt'    = 'pm list packages -d --user 0'
  'settings_system.txt'      = 'settings list system'
  'settings_secure.txt'      = 'settings list secure'
  'settings_global.txt'      = 'settings list global'
  'appops.txt'               = 'dumpsys appops'
  'preferred_activities.txt' = 'dumpsys package preferred'
}
foreach ($f in $dumps.Keys) {
  [IO.File]::WriteAllLines((Join-Path $raw $f), [string[]]@(Invoke-TvShell $Device $dumps[$f]), $script:Utf8NoBom)
}

# Copies of user-installed APKs so removed apps can be reinstalled.
if (-not $SkipApks) {
  $adb = Get-AdbPath
  $third = (Invoke-TvShell $Device 'pm list packages -3') -replace '^package:', '' | Where-Object { $_ }
  foreach ($p in $third) {
    # `pm path` returns nothing for an app uninstalled from this user but kept on the system.
    $remotes = @((Invoke-TvShell $Device "pm path $p") -replace '^package:', '' | Where-Object { $_ -like '/*' })
    if (-not $remotes) { Write-Host "  skipped $p (not installed for this user)"; continue }
    $pdir = Join-Path $dir "apks\$p"
    New-Item -ItemType Directory -Force $pdir | Out-Null
    foreach ($remote in $remotes) {
      & $adb -s $Device pull $remote (Join-Path $pdir (Split-Path $remote -Leaf)) 2>&1 | Out-Null
    }
    Write-Host "  saved APK(s) for $p"
  }
}

$pk = @($state.packages.Values)
Write-Host ("Done: {0} packages ({1} disabled), {2} settings, {3} runtime permission entries." -f `
  $pk.Count, @($pk | Where-Object { $_.enabled -ge 2 }).Count,
  ($state.settings.system.Count + $state.settings.secure.Count + $state.settings.global.Count),
  ($pk | ForEach-Object { $_.runtimePermissions.Count } | Measure-Object -Sum).Sum)
Write-Host "Restore point: $folder"
