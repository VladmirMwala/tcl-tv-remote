# VladStream Deck tray app: keeps the media server running in the background and gives quick access
# to the manager window. Started hidden by "VladStream Deck.vbs" (desktop shortcut / Windows startup).
param([switch]$NoWindow)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing

$root = Split-Path $PSScriptRoot -Parent
$serverJs = Join-Path $root 'server\server.js'
$dataDir = if ($env:VLADSTREAM_DATA) { $env:VLADSTREAM_DATA } else { Join-Path $root 'data' }
$logFile = Join-Path $dataDir 'server.log'
$iconFile = Join-Path $PSScriptRoot 'vladstream.ico'
$startupLnk = Join-Path ([Environment]::GetFolderPath('Startup')) 'VladStream Deck.lnk'
$vbs = Join-Path $PSScriptRoot 'VladStream Deck.vbs'

# One tray icon per user session.
$created = $false
$mutex = New-Object System.Threading.Mutex($true, 'Local\VladStreamDeckTray', [ref]$created)

function Get-Port {
    try { $c = Get-Content (Join-Path $dataDir 'config.json') -Raw | ConvertFrom-Json; if ($c.port) { return [int]$c.port } } catch { }
    return 8890
}
function Test-Server {
    try { $r = Invoke-RestMethod -Uri "http://127.0.0.1:$(Get-Port)/api/info" -TimeoutSec 2; return [bool]$r.name } catch { return $false }
}
function Open-Manager {
    $url = "http://localhost:$(Get-Port)/manage/"
    $edge = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
    if ($edge) { Start-Process $edge -ArgumentList "--app=$url", '--window-size=1280,860' } else { Start-Process $url }
}

if (-not $created) {   # already running: just bring up the manager
    if (-not $NoWindow) { Open-Manager }
    return
}

$script:server = $null
function Start-Server {
    if (Test-Server) { return }
    $node = (Get-Command node -ErrorAction SilentlyContinue).Source
    if (-not $node) {
        [System.Windows.Forms.MessageBox]::Show('Node.js is needed to run VladStream Deck. Install it from https://nodejs.org (LTS), then start VladStream Deck again.', 'VladStream Deck') | Out-Null
        exit 1
    }
    New-Item -ItemType Directory -Force $dataDir | Out-Null
    $psi = New-Object System.Diagnostics.ProcessStartInfo($node, "`"$serverJs`"")
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.WorkingDirectory = Split-Path $serverJs
    $psi.EnvironmentVariables['VLADSTREAM_LOG'] = $logFile   # the server writes its own log (no output piping here)
    $script:server = [System.Diagnostics.Process]::Start($psi)
    for ($i = 0; $i -lt 30 -and -not (Test-Server); $i++) { Start-Sleep -Milliseconds 300 }
}
function Stop-Server {
    if ($script:server -and -not $script:server.HasExited) { try { $script:server.Kill(); $script:server.WaitForExit(3000) | Out-Null } catch { } }
    $script:server = $null
}

if (Test-Path $logFile) { if ((Get-Item $logFile).Length -gt 2MB) { Remove-Item $logFile -ErrorAction SilentlyContinue } }
Start-Server

$tray = New-Object System.Windows.Forms.NotifyIcon
$tray.Icon = if (Test-Path $iconFile) { New-Object System.Drawing.Icon($iconFile) } else { [System.Drawing.SystemIcons]::Application }
$tray.Text = 'VladStream Deck - sharing to your TV'
$menu = New-Object System.Windows.Forms.ContextMenuStrip

function Add-Item($text, $action, [switch]$Bold) {
    $i = New-Object System.Windows.Forms.ToolStripMenuItem($text)
    if ($Bold) { $i.Font = New-Object System.Drawing.Font($i.Font, [System.Drawing.FontStyle]::Bold) }
    $i.add_Click($action); [void]$menu.Items.Add($i); return $i
}
Add-Item 'Open VladStream Deck' { Open-Manager } -Bold | Out-Null
Add-Item 'Open on the TV' {
    try {
        $r = Invoke-RestMethod -Method Post -Uri "http://127.0.0.1:$(Get-Port)/api/admin/tv/open" -Headers @{ 'X-VladStream' = '1' } -TimeoutSec 20
        $tray.ShowBalloonTip(3000, 'VladStream Deck', $(if ($r.ok) { 'Opening on the TV' } else { "Couldn't open it on the TV. Is the TV on?" }), 'Info')
    } catch { $tray.ShowBalloonTip(3000, 'VladStream Deck', "Couldn't reach the TV.", 'Warning') }
} | Out-Null
[void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
$startItem = Add-Item 'Start with Windows' {
    if (Test-Path $startupLnk) { Remove-Item $startupLnk } else {
        $sh = New-Object -ComObject WScript.Shell
        $l = $sh.CreateShortcut($startupLnk)
        $l.TargetPath = "$env:WINDIR\System32\wscript.exe"; $l.Arguments = "`"$vbs`" /nowindow"
        $l.WorkingDirectory = $PSScriptRoot; $l.IconLocation = $iconFile; $l.Description = 'VladStream Deck media server'
        $l.Save()
    }
    $startItem.Checked = Test-Path $startupLnk
}
$startItem.Checked = Test-Path $startupLnk
Add-Item 'Restart the server' { Stop-Server; Start-Sleep -Milliseconds 500; Start-Server; $tray.ShowBalloonTip(2000, 'VladStream Deck', 'Server restarted', 'Info') } | Out-Null
Add-Item 'Show the server log' { if (Test-Path $logFile) { Start-Process notepad.exe $logFile } } | Out-Null
[void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
Add-Item 'Quit (stop sharing)' { $tray.Visible = $false; Stop-Server; [System.Windows.Forms.Application]::Exit() } | Out-Null

$tray.ContextMenuStrip = $menu
$tray.add_MouseDoubleClick({ Open-Manager })
$tray.Visible = $true

# Watchdog: restart the server if it stops unexpectedly.
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 15000
$timer.add_Tick({
    try {
        $dead = ($script:server -and $script:server.HasExited) -or -not (Test-Server)
        if ($dead) { Add-Content -LiteralPath $logFile -Value "$(Get-Date -Format HH:mm:ss) tray: server not answering, restarting"; $script:server = $null; Start-Server }
    } catch { Add-Content -LiteralPath $logFile -Value "$(Get-Date -Format HH:mm:ss) tray: watchdog error $_" }
})
$timer.Start()

if (-not $NoWindow) { Open-Manager } else { $tray.ShowBalloonTip(2500, 'VladStream Deck', 'Sharing your folders with the TV', 'Info') }
[System.Windows.Forms.Application]::Run()
$tray.Dispose(); Stop-Server; $mutex.ReleaseMutex()
