# Static checks on every script and on the app's XAML; no TV needed.
BeforeDiscovery {
  $root = Split-Path $PSScriptRoot -Parent
  $scripts = Get-ChildItem $root -Recurse -Include *.ps1 -File |
    Where-Object { $_.FullName -notmatch '\\(restore-points|scrcpy|captures)\\' } |
    ForEach-Object { @{ Name = $_.Name; Path = $_.FullName } }
}

Describe 'Script <Name>' -ForEach $scripts {
  It 'parses without errors' {
    $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$errors)
    $errors | Should -BeNullOrEmpty
  }

  It 'is ASCII-only (Windows PowerShell 5.1 reads BOM-less files as ANSI)' {
    @([IO.File]::ReadAllBytes($Path) | Where-Object { $_ -gt 127 }).Count | Should -Be 0
  }
}

Describe 'Desktop app' {
  BeforeAll {
    $app = Get-Content (Join-Path (Split-Path $PSScriptRoot -Parent) 'TvRemote.ps1') -Raw
    $xamlText = [regex]::Match($app, "(?s)\[xml\]\`$xaml = @'\r?\n(.*?)\r?\n'@").Groups[1].Value
  }

  It 'has well-formed XAML' {
    $xamlText | Should -Not -BeNullOrEmpty
    { [xml]$xamlText } | Should -Not -Throw
  }

  It 'handles every button action' {
    $actions = [regex]::Matches($xamlText, 'Tag="a:([\w-]+)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
    $actions | Should -Not -BeNullOrEmpty
    foreach ($a in $actions) { $app | Should -Match "(?m)^\s+'$([regex]::Escape($a))'\s+\{" -Because "button action '$a' needs a case in Invoke-Action" }
  }

  It 'only holds keys that exist on the remote' {
    . (Join-Path (Split-Path $PSScriptRoot -Parent) 'TvRemoteLib.ps1')
    $held = [regex]::Matches($xamlText, 'Tag="h:(\w+)"') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
    foreach ($k in $held) { $script:TvRemoteKeys.Contains($k) | Should -BeTrue -Because "'$k' is a hold button" }
  }
}

Describe 'Command line' {
  It 'prints help without a TV' {
    $out = & (Join-Path (Split-Path $PSScriptRoot -Parent) 'tv.ps1') help | Out-String
    $out | Should -Match 'REMOTE KEYS'
    $out | Should -Match 'RESTORE POINTS'
  }
}
