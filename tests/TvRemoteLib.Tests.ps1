# Pester 5 tests for the TV library. They exercise the pure logic only; no TV or adb is needed.
BeforeAll {
  $root = Split-Path $PSScriptRoot -Parent
  . (Join-Path $root 'TvRemoteLib.ps1')
  # Independent of any local tv-config.json:
  $script:TvRemoteInput = '/dev/input/event0'; $script:TvKeyMode = 'sendevent'; $script:TvHoldMode = 'sendevent'
}

Describe 'Key names' {
  It 'resolves aliases case-insensitively' {
    Resolve-TvKeyName 'Vol+' | Should -Be 'volup'
    Resolve-TvKeyName 'SELECT' | Should -Be 'ok'
    Resolve-TvKeyName 'backspace' | Should -Be 'delete'
  }

  It 'lists remote keys and Android keys' {
    $names = Get-TvKeyNames
    $names | Should -Contain 'home'
    $names | Should -Contain 'search'
  }
}

Describe 'Get-TvKeyCommand' {
  It 'injects a remote key as down, sync, up, sync' {
    $cmd = Get-TvKeyCommand 'home'
    $cmd | Should -Be 'sendevent /dev/input/event0 1 204 1; sendevent /dev/input/event0 0 0 0; sendevent /dev/input/event0 1 204 0; sendevent /dev/input/event0 0 0 0'
  }

  It 'repeats a key in one command' {
    ([regex]::Matches((Get-TvKeyCommand 'down' 3), 'sendevent')).Count | Should -Be 12
  }

  It 'sends Android-only keys as key events' {
    Get-TvKeyCommand 'search' | Should -Be 'input keyevent 84'
  }

  It 'rejects unknown keys' {
    { Get-TvKeyCommand 'nope' } | Should -Throw '*Unknown key*'
  }
}

Describe 'Press and hold' {
  It 'builds separate key-down and key-up commands' {
    Get-TvHoldCommand 'rewind' $true | Should -Be 'sendevent /dev/input/event0 1 579 1; sendevent /dev/input/event0 0 0 0'
    Get-TvHoldCommand 'rewind' $false | Should -Be 'sendevent /dev/input/event0 1 579 0; sendevent /dev/input/event0 0 0 0'
  }

  It 'refuses to hold Android-only keys' {
    { Get-TvHoldCommand 'search' $true } | Should -Throw "*can't be held*"
  }
}

Describe 'Android 11+ key mode (input keyevent + virtual remote)' {
  BeforeEach { $script:savedMode = $script:TvKeyMode; $script:TvKeyMode = 'keyevent' }
  AfterEach { $script:TvKeyMode = $script:savedMode }

  It 'sends remote buttons as Android key codes' {
    Get-TvKeyCommand 'home' | Should -Be 'input keyevent 3'
    Get-TvKeyCommand 'ok' | Should -Be 'input keyevent 23'
    Get-TvKeyCommand 'hdmi2' | Should -Be 'input keyevent 244'
  }

  It 'repeats in one command' {
    Get-TvKeyCommand 'down' 3 | Should -Be 'input keyevent 20 20 20'
  }

  It 'reports TCL-only buttons as unavailable' {
    { Get-TvKeyCommand 'eco' } | Should -Throw "*isn't available*"
  }

  It 'builds virtual-remote reports as little-endian consumer usages' {
    Get-TvHidReport 0xE9 | Should -Be '{"id":1,"command":"report","report":[233,0]}'
    Get-TvHidReport 0x223 | Should -Be '{"id":1,"command":"report","report":[35,2]}'
    Get-TvHidReport 0 | Should -Be '{"id":1,"command":"report","report":[0,0]}'
  }

  It 'can hold every key the app offers as a hold button' {
    foreach ($k in 'up', 'down', 'left', 'right', 'rewind', 'ff', 'volup', 'voldown', 'chup', 'chdown') { Get-TvHidUsage $k | Should -BeGreaterThan 0 }
  }
}

Describe 'ConvertTo-ShQuoted' {
  It 'wraps text in single quotes' {
    ConvertTo-ShQuoted 'hello world' | Should -Be "'hello world'"
  }

  It 'escapes embedded single quotes' {
    ConvertTo-ShQuoted "it's" | Should -Be "'it'\''s'"
  }
}

Describe 'ConvertFrom-TvHexAddress' {
  It 'decodes little-endian IPv4 from /proc/net/tcp' {
    $r = ConvertFrom-TvHexAddress '0470D9AC:01BB'
    $r.Ip | Should -Be '172.217.112.4'
    $r.Port | Should -Be 443
  }

  It 'decodes IPv4-mapped addresses from /proc/net/tcp6' {
    $r = ConvertFrom-TvHexAddress '0000000000000000FFFF00000201A8C0:C047'
    $r.Ip | Should -Be '192.168.1.2'
    $r.Port | Should -Be 49223
  }

  It 'skips real IPv6 addresses' {
    ConvertFrom-TvHexAddress '20010DB8000000000000000000000001:01BB' | Should -BeNullOrEmpty
  }
}

Describe 'New-TvMagicPacket' {
  It 'is 6 x 0xFF followed by the MAC 16 times' {
    $p = New-TvMagicPacket 'aa:bb:cc:dd:ee:ff'
    $p.Length | Should -Be 102
    $p[0..5] | ForEach-Object { $_ | Should -Be 0xFF }
    $p[6..11] | Should -Be @(0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF)
    $p[96..101] | Should -Be @(0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF)
  }

  It 'accepts dashes' {
    (New-TvMagicPacket 'AA-BB-CC-DD-EE-FF').Length | Should -Be 102
  }

  It 'rejects invalid MAC addresses' {
    { New-TvMagicPacket 'not-a-mac' } | Should -Throw '*valid MAC*'
  }
}

Describe 'Formatting' {
  It 'formats byte counts' {
    Format-TvBytes 512 | Should -Be '512 B'
    Format-TvBytes (2.5MB) | Should -Be ('{0:N1} MB' -f 2.5)
    Format-TvBytes (3GB) | Should -Be ('{0:N1} GB' -f 3)
  }

  It 'shows a dash for idle rates' {
    Format-TvRate 0 | Should -Be '-'
    Format-TvRate 2048 | Should -Be '2 KB/s'
  }
}

Describe 'Get-TvAppName' {
  It 'uses the built-in name list' {
    Get-TvAppName 'com.google.android.youtube.tv' | Should -Be 'YouTube'
  }

  It 'derives a name from the package otherwise' {
    Get-TvAppName 'com.example.cooltv' | Should -Be 'Cooltv'
    Get-TvAppName 'com.example.weather.tv' | Should -Be 'Weather'
  }
}

Describe 'Restore-point setting rules' {
  It 'never restores connection settings, counters or volume' {
    Test-SettingNeverRestore 'global:adb_enabled' | Should -BeTrue
    Test-SettingNeverRestore 'global:Phenotype_boot_count' | Should -BeTrue
    Test-SettingNeverRestore 'system:volume_music_speaker' | Should -BeTrue
    Test-SettingNeverRestore 'global:zen_mode_config_etag' | Should -BeTrue
  }

  It 'restores ordinary settings' {
    Test-SettingNeverRestore 'system:screen_off_timeout' | Should -BeFalse
    Test-SettingNeverRestore 'global:window_animation_scale' | Should -BeFalse
  }

  It 'always tracks the animation scales' {
    $script:SettingsAlwaysTrack | Should -Contain 'global:window_animation_scale'
  }
}

Describe 'Read-TvPackages' {
  BeforeAll {
    Mock Invoke-TvShell { Get-Content (Join-Path $PSScriptRoot 'fixtures\dumpsys-package.txt') }
    $pkgs = Read-TvPackages 'test:5555'
  }

  It 'finds every package before the hidden-packages section' {
    @($pkgs.Keys) | Should -Be @('com.example.player', 'com.example.vendorapp', 'com.example.removed')
  }

  It 'reads version and flags, ignoring hidden duplicates' {
    $p = $pkgs['com.example.player']
    $p.versionCode | Should -Be 13070105
    $p.versionName | Should -Be '3.7.1'
    $p.system | Should -BeFalse
    $pkgs['com.example.vendorapp'].system | Should -BeTrue
  }

  It 'reads per-user install, hidden and enabled state' {
    $pkgs['com.example.player'].enabled | Should -Be 0
    $pkgs['com.example.vendorapp'].enabled | Should -Be 3
    $pkgs['com.example.removed'].installed | Should -BeFalse
    $pkgs['com.example.removed'].hidden | Should -BeTrue
  }

  It 'reads runtime permissions but not install permissions' {
    $perms = $pkgs['com.example.player'].runtimePermissions
    @($perms.Keys) | Should -Be @('android.permission.READ_EXTERNAL_STORAGE', 'android.permission.ACCESS_FINE_LOCATION')
    $perms['android.permission.READ_EXTERNAL_STORAGE'].granted | Should -BeTrue
    $perms['android.permission.READ_EXTERNAL_STORAGE'].flags | Should -Be 'USER_SET'
    $perms['android.permission.ACCESS_FINE_LOCATION'].granted | Should -BeFalse
  }
}

Describe 'Speed: parsing' {
  It 'reads available memory from /proc/meminfo' {
    ConvertFrom-TvProcMeminfo @('MemTotal:        1930332 kB', 'MemFree:           47776 kB', 'MemAvailable:     763904 kB') | Should -Be 746
  }

  It 'falls back to MemFree + Cached on old kernels' {
    ConvertFrom-TvProcMeminfo @('MemFree:  102400 kB', 'Cached:  204800 kB') | Should -Be 300
  }

  It 'computes CPU busy time from two /proc/stat samples' {
    # 100 jiffies elapsed: 30 user, 10 system, 50 idle, 10 iowait -> 40% busy
    Measure-TvCpuBusy 'cpu  1000 0 500 8000 100 0 0 0 0 0' 'cpu  1030 0 510 8050 110 0 0 0 0 0' | Should -Be 40
  }

  It 'reads compile filters even when dumpsys wraps lines mid-word' {
    $map = ConvertFrom-TvDexopt (Get-Content (Join-Path $PSScriptRoot 'fixtures\dexopt.txt'))
    $map['com.example.home'] | Should -Be 'quicken'
    $map['com.example.player'] | Should -Be 'speed-profile'
    $map['com.example.tool'] | Should -Be 'speed'
  }

  It 'reads the Android 14 format, using the base APK status' {
    $map = ConvertFrom-TvDexopt (Get-Content (Join-Path $PSScriptRoot 'fixtures\dexopt.txt'))
    $map['com.example.android14'] | Should -Be 'verify'
  }

  It 'lists processes by memory from dumpsys meminfo' {
    $p = @(ConvertFrom-TvMeminfoProcesses (Get-Content (Join-Path $PSScriptRoot 'fixtures\meminfo.txt')))
    $p.Count | Should -Be 5
    $p[0].Process | Should -Be 'com.example.home'
    $p[0].Pid | Should -Be 10513
    $p[0].Kb | Should -Be 87350
    $p[3].Process | Should -Be 'com.example.search:search'
  }

  It 'reads process states, including status columns that contain spaces' {
    $s = ConvertFrom-TvProcessStates (Get-Content (Join-Path $PSScriptRoot 'fixtures\activity-processes.txt'))
    $s.Count | Should -Be 5
    $s[1586].Persistent | Should -BeTrue
    $s[10513].Reason | Should -Be 'top-activity'
    $s[21268].Type | Should -Be 'cch+2'
    $s[3344].Reason | Should -Be 'started-services'   # Android 14 line ("t: 0" instead of "trm:15")
  }
}

Describe 'Speed: process states' {
  It 'protects system processes' {
    (Get-TvProcessState $null).Closable | Should -BeFalse
    (Get-TvProcessState @{ Type = 'pers'; Reason = 'fixed'; Persistent = $true }).Label | Should -Be 'System (always running)'
  }

  It 'labels app states in plain language' {
    (Get-TvProcessState @{ Type = 'fore'; Reason = 'top-activity'; Persistent = $false }).Label | Should -Be 'On screen'
    (Get-TvProcessState @{ Type = 'cch+2'; Reason = 'cch-empty'; Persistent = $false }).Label | Should -Be 'Cached (idle)'
    (Get-TvProcessState @{ Type = 'prcp'; Reason = 'fg-service'; Persistent = $false }).Label | Should -Be 'Foreground service'
    (Get-TvProcessState @{ Type = 'svc'; Reason = 'started-services'; Persistent = $false }).Label | Should -Be 'Background service'
  }

  It 'treats quicken as not optimized and speed-profile as optimized' {
    $script:TvUnoptimizedFilters | Should -Contain 'quicken'
    $script:TvUnoptimizedFilters | Should -Not -Contain 'speed-profile'
  }
}

Describe 'Black screenshot detection' {
  BeforeAll {
    Add-Type -AssemblyName System.Drawing
    function New-TestPng([string]$Path, [Drawing.Color]$Color, [switch]$WithLogo) {
      $b = New-Object Drawing.Bitmap 192, 108; $g = [Drawing.Graphics]::FromImage($b); $g.Clear($Color)
      if ($WithLogo) { $g.FillRectangle([Drawing.Brushes]::White, 40, 30, 100, 40) }
      $g.Dispose(); $b.Save($Path, [Drawing.Imaging.ImageFormat]::Png); $b.Dispose()
    }
    $black = Join-Path $TestDrive 'black.png'; $menu = Join-Path $TestDrive 'menu.png'
    New-TestPng $black ([Drawing.Color]::Black)
    New-TestPng $menu ([Drawing.Color]::Black) -WithLogo
  }

  It 'flags an all-black capture' { Test-TvImageBlack $black | Should -BeTrue }
  It 'accepts a mostly dark screen with content on it' { Test-TvImageBlack $menu | Should -BeFalse }
}

Describe 'Restore points belong to one TV' {
  It 'accepts a point from the same TV' {
    Test-TvSameDevice @{ serial = 'A1'; model = 'X' } @{ serial = 'A1'; model = 'X' } | Should -BeNullOrEmpty
  }

  It 'refuses a point from another TV by serial' {
    Test-TvSameDevice @{ serial = 'A1'; model = 'X' } @{ serial = 'B2'; model = 'X' } | Should -Match 'another TV'
  }

  It 'falls back to model and Android version for points without a serial' {
    Test-TvSameDevice @{ model = 'Old TV'; android = '8.0.0' } @{ serial = 'B2'; model = 'New TV'; android = '11' } | Should -Match 'Old TV'
    Test-TvSameDevice @{ model = 'TV'; android = '8.0.0' } @{ serial = 'B2'; model = 'TV'; android = '11' } | Should -Match 'Android'
    Test-TvSameDevice @{ model = 'TV'; android = '8.0.0' } @{ serial = 'B2'; model = 'TV'; android = '8.1.0' } | Should -BeNullOrEmpty
  }
}

Describe 'No TV configured' {
  BeforeEach { $script:savedDevice = $script:TvDevice; $script:TvDevice = $null }
  AfterEach { $script:TvDevice = $script:savedDevice }

  It 'reports the TV as unreachable without trying the network' {
    Test-TvPort | Should -BeFalse
  }

  It 'explains how to set the address' {
    { Invoke-Tv 'echo hi' } | Should -Throw '*tv connect*'
  }
}
