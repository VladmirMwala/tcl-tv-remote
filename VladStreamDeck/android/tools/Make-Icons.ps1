# Draws the launcher icon and the Android TV home-screen banner (same design as the PC manager's icon.svg).
param([string]$Res = (Join-Path $PSScriptRoot '..\res'))
Add-Type -AssemblyName System.Drawing
$ErrorActionPreference = 'Stop'

function New-RoundRect([float]$x, [float]$y, [float]$w, [float]$h, [float]$r) {
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = $r * 2
    $p.AddArc($x, $y, $d, $d, 180, 90); $p.AddArc($x + $w - $d, $y, $d, $d, 270, 90)
    $p.AddArc($x + $w - $d, $y + $h - $d, $d, $d, 0, 90); $p.AddArc($x, $y + $h - $d, $d, $d, 90, 90)
    $p.CloseFigure(); return $p
}

# The mark on a 64-unit grid: gradient tile, a screen with a play triangle, and a shelf line.
function Draw-Mark($g, [float]$ox, [float]$oy, [float]$size, [bool]$tile) {
    $k = $size / 64
    if ($tile) {
        $rect = New-Object System.Drawing.RectangleF($ox, $oy, $size, $size)
        $br = New-Object System.Drawing.Drawing2D.LinearGradientBrush($rect, [System.Drawing.Color]::FromArgb(0x8B, 0x5C, 0xF6), [System.Drawing.Color]::FromArgb(0xEC, 0x48, 0x99), 45)
        $g.FillPath($br, (New-RoundRect $ox $oy $size $size (16 * $k)))
    }
    $pen = New-Object System.Drawing.Pen([System.Drawing.Color]::White, (4 * $k))
    $pen.LineJoin = 'Round'
    $g.DrawPath($pen, (New-RoundRect ($ox + 12 * $k) ($oy + 16 * $k) (40 * $k) (26 * $k) (5 * $k)))
    $tri = [System.Drawing.PointF[]]@(
        (New-Object System.Drawing.PointF(($ox + 28 * $k), ($oy + 23.5 * $k))),
        (New-Object System.Drawing.PointF(($ox + 28 * $k), ($oy + 34.5 * $k))),
        (New-Object System.Drawing.PointF(($ox + 37 * $k), ($oy + 29 * $k))))
    $g.FillPolygon([System.Drawing.Brushes]::White, $tri)
    $pen.StartCap = 'Round'; $pen.EndCap = 'Round'
    $g.DrawLine($pen, ($ox + 14 * $k), ($oy + 50 * $k), ($ox + 50 * $k), ($oy + 50 * $k))
}

function New-Canvas([int]$w, [int]$h) {
    $bmp = New-Object System.Drawing.Bitmap($w, $h, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.TextRenderingHint = 'AntiAliasGridFit'; $g.InterpolationMode = 'HighQualityBicubic'
    return $bmp, $g
}

foreach ($spec in @(@{ dir = 'mipmap-xxxhdpi'; px = 192 }, @{ dir = 'mipmap-xhdpi'; px = 96 })) {
    $bmp, $g = New-Canvas $spec.px $spec.px
    Draw-Mark $g 0 0 $spec.px $true
    $out = Join-Path $Res "$($spec.dir)\ic_launcher.png"
    New-Item -ItemType Directory -Force (Split-Path $out) | Out-Null
    $bmp.Save($out, [System.Drawing.Imaging.ImageFormat]::Png); $g.Dispose(); $bmp.Dispose()
}

# Banner: 320x180 dp at xhdpi = 640x360 px.
$bmp, $g = New-Canvas 640 360
$bg = New-Object System.Drawing.Drawing2D.LinearGradientBrush((New-Object System.Drawing.Rectangle(0, 0, 640, 360)), [System.Drawing.Color]::FromArgb(0x1E, 0x12, 0x3A), [System.Drawing.Color]::FromArgb(0x3A, 0x10, 0x2C), 20)
$g.FillRectangle($bg, 0, 0, 640, 360)
Draw-Mark $g 44 108 144 $true
$title = New-Object System.Drawing.Font('Segoe UI Semibold', 50, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
$sub = New-Object System.Drawing.Font('Segoe UI', 24, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
$g.DrawString('VladStream Deck', $title, [System.Drawing.Brushes]::White, 210, 128)
$g.DrawString("Your PC's videos & photos", $sub, (New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(0xD8, 0xCF, 0xF5))), 214, 196)
$out = Join-Path $Res 'drawable-xhdpi\banner.png'
New-Item -ItemType Directory -Force (Split-Path $out) | Out-Null
$bmp.Save($out, [System.Drawing.Imaging.ImageFormat]::Png); $g.Dispose(); $bmp.Dispose()
Write-Host "Icons written to $Res"
