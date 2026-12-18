# Creates the app icon and a "VladStream Deck" shortcut on the Desktop and in the Start menu.
# Add -Startup to also start it (quietly, in the tray) when you sign in to Windows.
param([switch]$Startup)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$here = $PSScriptRoot
$ico = Join-Path $here 'vladstream.ico'
$vbs = Join-Path $here 'VladStream Deck.vbs'

# --- icon: the same mark as the TV app, as a multi-size .ico (PNG frames)
function New-MarkPng([int]$px) {
    $bmp = New-Object System.Drawing.Bitmap($px, $px, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp); $g.SmoothingMode = 'AntiAlias'
    $k = $px / 64
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $r = 16 * $k * 2
    $path.AddArc(0, 0, $r, $r, 180, 90); $path.AddArc($px - $r, 0, $r, $r, 270, 90); $path.AddArc($px - $r, $px - $r, $r, $r, 0, 90); $path.AddArc(0, $px - $r, $r, $r, 90, 90); $path.CloseFigure()
    $br = New-Object System.Drawing.Drawing2D.LinearGradientBrush((New-Object System.Drawing.RectangleF(0, 0, $px, $px)), [System.Drawing.Color]::FromArgb(0x8B, 0x5C, 0xF6), [System.Drawing.Color]::FromArgb(0xEC, 0x48, 0x99), 45)
    $g.FillPath($br, $path)
    $pen = New-Object System.Drawing.Pen([System.Drawing.Color]::White, [Math]::Max(1.5, 4 * $k))
    $g.DrawRectangle($pen, 12 * $k, 16 * $k, 40 * $k, 26 * $k)
    $g.FillPolygon([System.Drawing.Brushes]::White, [System.Drawing.PointF[]]@((New-Object System.Drawing.PointF((28 * $k), (23.5 * $k))), (New-Object System.Drawing.PointF((28 * $k), (34.5 * $k))), (New-Object System.Drawing.PointF((37 * $k), (29 * $k)))))
    $g.DrawLine($pen, 14 * $k, 50 * $k, 50 * $k, 50 * $k)
    $ms = New-Object System.IO.MemoryStream
    $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png); $g.Dispose(); $bmp.Dispose()
    return , $ms.ToArray()
}
$sizes = 16, 24, 32, 48, 64, 128, 256
$frames = $sizes | ForEach-Object { , (New-MarkPng $_) }
$out = New-Object System.IO.MemoryStream
$w = New-Object System.IO.BinaryWriter($out)
$w.Write([UInt16]0); $w.Write([UInt16]1); $w.Write([UInt16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $s = $sizes[$i]; $len = $frames[$i].Length
    $w.Write([byte]($s % 256)); $w.Write([byte]($s % 256)); $w.Write([byte]0); $w.Write([byte]0)
    $w.Write([UInt16]1); $w.Write([UInt16]32); $w.Write([UInt32]$len); $w.Write([UInt32]$offset)
    $offset += $len
}
foreach ($f in $frames) { $w.Write($f) }
[IO.File]::WriteAllBytes($ico, $out.ToArray())

# --- shortcuts
$sh = New-Object -ComObject WScript.Shell
function New-Shortcut($file, $arguments) {
    $l = $sh.CreateShortcut($file)
    $l.TargetPath = "$env:WINDIR\System32\wscript.exe"
    $l.Arguments = "`"$vbs`"$arguments"
    $l.WorkingDirectory = $here; $l.IconLocation = $ico; $l.Description = 'Share your PC''s videos and photos with the TV'
    $l.Save(); Write-Host "Created $file"
}
New-Shortcut (Join-Path ([Environment]::GetFolderPath('Desktop')) 'VladStream Deck.lnk') ''
New-Shortcut (Join-Path ([Environment]::GetFolderPath('Programs')) 'VladStream Deck.lnk') ''
if ($Startup) { New-Shortcut (Join-Path ([Environment]::GetFolderPath('Startup')) 'VladStream Deck.lnk') ' /nowindow' }
