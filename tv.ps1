# Command-line remote for the TCL TV.  Run `tv help` for the list of commands.
param(
  [Parameter(Position = 0)][string]$Command = 'help',
  [Parameter(Position = 1, ValueFromRemainingArguments = $true)][string[]]$Rest
)
. (Join-Path $PSScriptRoot 'TvRemoteLib.ps1')
$arg1 = if ($Rest) { $Rest[0] } else { $null }
$all = ($Rest -join ' ').Trim()

function Show-Help {
@"
TCL TV remote - usage:  tv <command> [arguments]       (TV: $($script:TvDevice))

REMOTE KEYS          tv <key> [times]      e.g.  tv down 3   tv ok   tv volup 5
                     tv key <key> [times]  always presses the key (use for info, record, settings)
                     tv hold <key> [sec]   hold a key, e.g.  tv hold rewind 8   (keeps seeking back 8 s)
  Navigation:  up down left right ok back home menu exit
  Volume/ch:   volup voldown mute chup chdown
  Media:       play pause playpause stop rewind ff prev next record
  Inputs:      input tv hdmi1 hdmi2 hdmi3 hdmi4
  TCL extras:  quickmenu info guide epg captions list lastchannel zoom lang eco usb
  Colors/nums: red green yellow blue 0-9
  Android:     search settings sleep wake pageup pagedown enter delete

TEXT AND LINKS
  tv type <text>               type into the focused text field
  tv search <text>             type text and press Enter
  tv open <url>                open a link on the TV (YouTube links open in YouTube)
  tv youtube [url]             open YouTube, or play a YouTube link
  tv play <file>               copy a PC video/music/photo to the TV and play it
  tv push <file>               copy a PC file to the TV's Download folder

APPS
  tv apps                      list launchable apps
  tv app <name>                open an app, e.g.  tv app netflix
  tv stop <name>               force-stop an app
  tv now                       show the app on screen

VOLUME AND POWER
  tv vol                       show volume       tv vol 20   set volume to 20
  tv on                        turn the TV on from standby (Wake-on-LAN; only when you run it)
  tv off                       put the TV in standby
  tv power                     power button      tv sleep / tv wake
  tv reboot                    restart the TV (asks first)
  tv animations [normal|fast|off]   menu animation speed (fast = half length)

SCREEN
  tv mirror [off] [record]     mirror on the PC (off = TV panel off; record = save video)
  tv screenshot                save a screenshot to captures\
  tv record [seconds]          record the TV screen (max 180 s) to captures\

NETWORK
  tv net [seconds]             live per-app download/upload rates (Ctrl+C to stop)
  tv net history               per-app totals from Android's history (months)
  tv net connections [app]     open connections, optionally for one app

SPEED
  tv health                    free memory, real CPU use, storage, apps not optimized
  tv speedup                   optimize everything: free memory, optimize apps, clear caches, fast animations
  tv memory                    apps and processes holding memory, with their state
  tv close <app>               close (force-stop) one app; system processes are refused
  tv boost                     close background apps to free memory (app on screen untouched)
  tv optimize                  compile apps Android hasn't optimized since their last update
  tv clean                     clear app caches (frees storage; apps keep data and logins)
  tv refresh [app|home]        restart the frozen app on screen, or the home screen
  tv fav [add <app>]           quick-launch favourites (first 4 are buttons in the app)

TV SETTINGS
  tv settings [page]           pages: $($script:TvSettingsPages.Keys -join ', ')
  tv info                      model, power, memory, storage, app on screen

RESTORE POINTS
  tv restorepoint [name]       take a restore point
  tv check                     show what changed since the newest restore point
  tv restore [point] [full]    revert (asks first; full = also remove new apps/settings)
  tv points                    list restore points

OTHER
  tv connect [ip]              connect (and remember a new TV address)
  tv shell                     open an adb shell on the TV
  tv gui                       open the TV Remote app
"@
}

function Confirm-Tv([string]$Question) { (Read-Host "$Question Type YES to continue") -ceq 'YES' }

$cmd = Resolve-TvKeyName $Command
try {
  if ($cmd -ne 'help' -and $cmd -notin 'connect', 'gui', 'points', 'on') {
    if (-not (Test-TvConnection)) { throw "Can't reach the TV at $($script:TvDevice). Is it on, with network debugging enabled? Try: tv connect <ip>" }
  }
  # Names shared by a key and a command: info/record/settings are always the command;
  # play/stop/search are the key unless followed by an argument. `tv key <name>` always presses the key.
  $isCommand = $cmd -in 'info', 'record', 'settings' -or ($cmd -in 'play', 'stop', 'search' -and $all)
  if ($cmd -eq 'key') { $cmd = Resolve-TvKeyName $arg1; $Rest = @($Rest | Select-Object -Skip 1); $arg1 = if ($Rest) { $Rest[0] } else { $null }; $isCommand = $false }
  if (-not $isCommand -and (Get-TvKeyNames) -contains $cmd) {
    $times = if ($arg1 -match '^\d+$') { [int]$arg1 } else { 1 }
    Send-TvKey $cmd $times
    return
  }
  switch ($cmd) {
    { $_ -in 'help', '-h', '--help', '/?' } { Show-Help }
    'type'    { Send-TvText $all }
    'search'  { Send-TvText $all -Enter }
    'open'    { Open-TvUrl $arg1 | Out-Null; "Opened $arg1" }
    'url'     { Open-TvUrl $arg1 | Out-Null; "Opened $arg1" }
    'youtube' { if ($arg1) { Open-TvUrl $arg1 | Out-Null; "Playing $arg1" } else { (Start-TvApp 'com.google.android.youtube.tv').Name } }
    'play'    { "Copied to $(Send-TvFile $all -Open) and opened it." }
    'push'    { "Copied to $(Send-TvFile $all)" }
    'apps'    { Get-TvApps -Refresh | Format-Table Name, Package -AutoSize | Out-String -Width 200 }
    'app'     { if ($all) { "Opened $((Start-TvApp $all).Name)" } else { Get-TvApps -Refresh | Format-Table Name, Package -AutoSize | Out-String -Width 200 } }
    'stop'    { "Stopped $(Stop-TvApp $all)" }
    'now'     { $f = Get-TvForegroundApp; if ($f) { "$($f.Name) ($($f.Package))" } }
    { $_ -in 'vol', 'volume' } {
      if ($arg1 -match '^\d+$') { $v = Set-TvVolume ([int]$arg1) } else { $v = Get-TvVolume }
      if ($v) { "Volume: $($v.Volume) / $($v.Max)" }
    }
    'reboot'  { if (Confirm-Tv 'Restart the TV?') { Restart-Tv; 'Restarting. It will be back in about a minute.' } }
    'hold'    {
      $secs = if ($Rest.Count -ge 2 -and $Rest[1] -match '^\d+(\.\d+)?$') { [double]$Rest[1] } else { 3 }
      "Holding $arg1 for $secs s..."; Invoke-TvHold $arg1 $secs; 'Released.'
    }
    'health'  { $h = Get-TvHealth; foreach ($k in $h.Keys) { '{0,-14} {1}' -f $k, $h[$k] } }
    'boost'   { Invoke-TvBoost }
    'optimize' { 'Optimizing apps (about a minute per app; the TV stays usable)...'; Optimize-TvApps }
    'speedup' { 'Optimizing everything (optimizing apps takes about a minute per app; the TV stays usable)...'; Invoke-TvOptimizeAll }
    'memory'  {
      $m = @(Get-TvMemoryUsage)
      "Total: {0:N0} MB in {1} processes. Free: {2} MB." -f ($m | Measure-Object MB -Sum).Sum, $m.Count, (Get-TvFreeRam)
      $m | Select-Object -First 30 | Format-Table Name, @{ n = 'MB'; e = { '{0:N1}' -f $_.MB }; a = 'right' }, State, Process -AutoSize | Out-String -Width 200
    }
    'close'   {
      $q = $all
      $row = Get-TvMemoryUsage | Where-Object { $_.Process -eq $q -or $_.Package -eq $q -or $_.Name -like "*$q*" } | Select-Object -First 1
      if ($row) { Stop-TvProcessApp $row.Process } else { "No running app matches '$q'. See 'tv memory'." }
    }
    'clean'   { Invoke-TvCacheClean }
    'refresh' { if ($arg1 -eq 'home') { Restart-TvHome } else { Restart-TvForegroundApp } }
    'fav'     {
      if ($arg1 -eq 'add' -and $Rest.Count -ge 2) { [void](Add-TvFavorite (Find-TvApp (($Rest | Select-Object -Skip 1) -join ' ')).Package) }
      $i = 0; foreach ($p in $script:TvFavorites) { $i++; "Ctrl+$i  $(Get-TvAppName $p)  ($p)" }
    }
    'on'      { 'Waking the TV...'; Start-TvWake }
    'off'     { Stop-TvPower }
    'net' {
      $uidMap = Get-TvUidMap -Refresh
      if ($arg1 -eq 'history') {
        $h = @(Get-TvNetHistory | Where-Object { $_.Down + $_.Up -gt 1MB } | Sort-Object Down -Descending)
        if ($h) { "Since $($h[0].Since.ToString('yyyy-MM-dd'))  (on screen = while the app was in the foreground)" }
        $h | Format-Table App, @{ n = 'Download'; e = { Format-TvBytes $_.Down }; a = 'right' }, @{ n = 'Upload'; e = { Format-TvBytes $_.Up }; a = 'right' },
          @{ n = 'Up on screen'; e = { Format-TvBytes $_.UpOnScreen }; a = 'right' }, @{ n = 'Note'; e = { if ($_.Uid -ne 2000 -and $_.Up -gt $_.Down -and $_.Up -gt 100MB) { 'uploads more than it downloads' } } } -AutoSize | Out-String -Width 200
      } elseif ($arg1 -eq 'connections') {
        $want = ($Rest | Select-Object -Skip 1) -join ' '
        $c = @(Get-TvConnections | Where-Object { -not $want -or $_.App -like "*$want*" })
        $dns = @{}; foreach ($ip in $c.Ip | Sort-Object -Unique) { try { $dns[$ip] = [Net.Dns]::GetHostEntry($ip).HostName } catch { $dns[$ip] = '' } }
        $c | Sort-Object App | Format-Table App, @{ n = 'Remote'; e = { "$($_.Ip):$($_.Port)" } }, @{ n = 'Host name'; e = { $dns[$_.Ip] } } -AutoSize | Out-String -Width 200
      } else {
        $limit = if ($arg1 -match '^\d+$') { [int]$arg1 } else { [int]::MaxValue }
        $prev = Get-TvTrafficSnapshot; $start = Get-Date
        while (((Get-Date) - $start).TotalSeconds -lt $limit) {
          Start-Sleep -Seconds 3
          $cur = Get-TvTrafficSnapshot; $dt = ($cur.Time - $prev.Time).TotalSeconds
          $rows = foreach ($u in $cur.Bytes.Keys) {
            $p = if ($prev.Bytes.ContainsKey($u)) { $prev.Bytes[$u] } else { @(0, 0) }
            [pscustomobject]@{ App = Get-TvUidName $u; DownRate = ($cur.Bytes[$u][0] - $p[0]) / $dt; UpRate = ($cur.Bytes[$u][1] - $p[1]) / $dt; Down = $cur.Bytes[$u][0]; Up = $cur.Bytes[$u][1] }
          }
          Clear-Host
          "TV network use - live, refreshed every 3 s ($(Get-Date -Format HH:mm:ss)). Ctrl+C to stop."
          $rows | Sort-Object { $_.DownRate + $_.UpRate }, { $_.Down + $_.Up } -Descending | Select-Object -First 15 |
            Format-Table App, @{ n = 'Down now'; e = { Format-TvRate $_.DownRate }; a = 'right' }, @{ n = 'Up now'; e = { Format-TvRate $_.UpRate }; a = 'right' },
              @{ n = 'Down since boot'; e = { Format-TvBytes $_.Down }; a = 'right' }, @{ n = 'Up since boot'; e = { Format-TvBytes $_.Up }; a = 'right' } -AutoSize | Out-String -Width 200
          $prev = $cur
        }
      }
    }
    { $_ -in 'animations', 'anim' } { "Animations: $(if ($arg1) { Set-TvAnimationSpeed $arg1 } else { Get-TvAnimationSpeed })" }
    'mirror'  {
      $f = Start-TvMirror -ScreenOff:($Rest -contains 'off') -Record:($Rest -contains 'record')
      'Mirror window starting...'; if ($f) { "Recording to $f" }
    }
    'screenshot' { $r = @(Save-TvScreenshot); "Saved $($r[0])"; $r | Select-Object -Skip 1; Start-Process $r[0] }
    'record'  { $s = if ($arg1 -match '^\d+$') { [int]$arg1 } else { 15 }; "Recording $s s..."; "Saved $(Save-TvRecording $s)" }
    'settings' { Open-TvSettings $(if ($arg1) { $arg1 } else { 'main' }) | Out-Null }
    'info'    { [pscustomobject](Get-TvInfo) | Format-List | Out-String }
    'restorepoint' { New-TvRestorePointHere $all }
    'check'   { Invoke-TvRestore }
    'points'  { Get-TvRestorePoints }
    'restore' {
      $point = $Rest | Where-Object { $_ -ne 'full' } | Select-Object -First 1
      $full = $Rest -contains 'full'
      Invoke-TvRestore $point
      if (Confirm-Tv "`nApply these changes$(if ($full) { ' (full rollback)' })?") { Invoke-TvRestore $point -Apply -Full:$full }
    }
    'connect' {
      if ($arg1) { Set-TvDevice $arg1 }
      if (Test-TvConnection) { "Connected to $($script:TvDevice)" } else { "Can't reach $($script:TvDevice). Accept the debugging prompt on the TV if one appears." }
    }
    'shell'   { & (Get-AdbPath) -s $script:TvDevice shell }
    'gui'     { Start-Process wscript.exe -ArgumentList "`"$(Join-Path $PSScriptRoot 'TV Remote.vbs')`"" }
    default   { Write-Host "Unknown command '$Command'. Run 'tv help'." -ForegroundColor Red; exit 1 }
  }
} catch {
  Write-Host "Error: $($_.Exception.Message)" -ForegroundColor Red
  exit 1
}
