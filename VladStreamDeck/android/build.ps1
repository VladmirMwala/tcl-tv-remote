# Builds the VladStream Deck TV app without Gradle: aapt2 -> javac -> d8 -> zipalign -> apksigner.
# Needs a JDK (17+) and the Android SDK (build-tools + one platform). Output: build\VladStreamDeck.apk
param(
    [string]$VersionName = '1.1.0',
    [int]$VersionCode = 2,
    [string]$Sdk = $(if ($env:ANDROID_HOME) { $env:ANDROID_HOME } else { Join-Path $env:LOCALAPPDATA 'Android\Sdk' }),
    [string]$Jdk = $env:JAVA_HOME
)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$out = Join-Path $here 'build'

function Find-Latest($dir, $filter = '*') {
    if (-not (Test-Path $dir)) { return $null }
    Get-ChildItem $dir -Directory -Filter $filter | Where-Object { $_.Name -match '^\d+(\.\d+)+$' } | Sort-Object { [version]$_.Name } | Select-Object -Last 1
}
function Run($exe, [string[]]$argv) {
    $ErrorActionPreference = 'Continue'   # tools write warnings to stderr
    & $exe @argv 2>&1 | ForEach-Object { "$_" }
    if ($LASTEXITCODE -ne 0) { throw "$([IO.Path]::GetFileName($exe)) failed (exit $LASTEXITCODE)" }
}

if (-not $Jdk -or -not (Test-Path (Join-Path $Jdk 'bin\javac.exe'))) {
    $Jdk = Get-ChildItem 'C:\Program Files\Microsoft', 'C:\Program Files\Java', 'C:\Program Files\Eclipse Adoptium' -Directory -Filter 'jdk*' -ErrorAction SilentlyContinue |
        Sort-Object Name | Select-Object -Last 1 -ExpandProperty FullName
}
if (-not $Jdk) { throw 'No JDK found. Install one (e.g. winget install Microsoft.OpenJDK.21) or set JAVA_HOME.' }
$bt = (Find-Latest (Join-Path $Sdk 'build-tools')).FullName
# Stable platforms only ("android-35", not previews like "android-37.0"), newest first.
$platform = Get-ChildItem (Join-Path $Sdk 'platforms') -Directory | Where-Object { $_.Name -match '^android-\d+$' -and (Test-Path (Join-Path $_.FullName 'android.jar')) } |
    Sort-Object { [int]($_.Name -replace '^android-', '') } | Select-Object -Last 1
if (-not $bt -or -not $platform) { throw "Android SDK build-tools/platform not found under $Sdk" }
$androidJar = Join-Path $platform.FullName 'android.jar'
$env:JAVA_HOME = $Jdk
$env:Path = "$Jdk\bin;$env:Path"
Write-Host "JDK $Jdk`nbuild-tools $bt`nplatform $($platform.Name)"

if (Test-Path $out) { Remove-Item -Recurse -Force $out }
New-Item -ItemType Directory -Force "$out\gen", "$out\classes", "$out\dex" | Out-Null

if (-not (Test-Path (Join-Path $here 'res\drawable-xhdpi\banner.png'))) { & (Join-Path $here 'tools\Make-Icons.ps1') }

# Libraries (Media3 player): downloaded once by tools\fetch-libs.js into libs\ (not kept in git).
$libs = Join-Path $here 'libs'
if (-not (Test-Path (Join-Path $libs 'libs.json'))) {
    Write-Host 'Downloading the player library (Media3)...'
    & node (Join-Path $here 'tools\fetch-libs.js'); if ($LASTEXITCODE -ne 0) { throw 'Could not download the libraries' }
}
Add-Type -AssemblyName System.IO.Compression.FileSystem
New-Item -ItemType Directory -Force "$out\jars", "$out\aar-res" | Out-Null
$libJars = @(); $libRes = @(); $libPackages = @()
foreach ($lib in Get-ChildItem $libs -File | Where-Object { $_.Extension -in '.jar', '.aar' }) {
    if ($lib.Extension -eq '.jar') { $libJars += $lib.FullName; continue }
    $zip = [IO.Compression.ZipFile]::OpenRead($lib.FullName)
    try {
        $jar = Join-Path "$out\jars" ($lib.BaseName + '.jar')
        $entry = $zip.GetEntry('classes.jar'); if ($entry) { [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $jar, $true); $libJars += $jar }
        $resEntries = @($zip.Entries | Where-Object { $_.FullName -like 'res/*' -and $_.Length -gt 0 })
        if ($resEntries.Count) {   # library strings: compiled in, with an R class for the library's package
            $dir = Join-Path "$out\aar-res" $lib.BaseName
            foreach ($e in $resEntries) { $p = Join-Path $dir $e.FullName; New-Item -ItemType Directory -Force (Split-Path $p) | Out-Null; [IO.Compression.ZipFileExtensions]::ExtractToFile($e, $p, $true) }
            $manifest = (New-Object IO.StreamReader($zip.GetEntry('AndroidManifest.xml').Open())).ReadToEnd()
            if ($manifest -match 'package="([^"]+)"') { $libPackages += $Matches[1] }
            $libRes += Join-Path $dir 'res'
        }
    } finally { $zip.Dispose() }
}

Write-Host '1/5 resources'
$compiled = @()
$i = 0
foreach ($r in @((Join-Path $here 'res')) + $libRes) {
    $z = "$out\res$i.zip"; $i++
    Run "$bt\aapt2.exe" @('compile', '--dir', $r, '-o', $z); $compiled += $z
}
$linkArgs = @('link', '-o', "$out\base.apk", '-I', $androidJar, '--manifest', (Join-Path $here 'AndroidManifest.xml'),
    '--java', "$out\gen", '--min-sdk-version', '24', '--target-sdk-version', '34', '--auto-add-overlay',
    '--version-code', "$VersionCode", '--version-name', $VersionName)
if ($libPackages) { $linkArgs += @('--extra-packages', ($libPackages -join ':')) }
Run "$bt\aapt2.exe" ($linkArgs + $compiled)

Write-Host '2/5 java'
$sources = @(Get-ChildItem (Join-Path $here 'src'), "$out\gen" -Recurse -Filter *.java | ForEach-Object FullName)
Run "$Jdk\bin\javac.exe" (@('-nowarn', '-Xlint:-options', '-encoding', 'UTF-8', '--release', '8', '-classpath', ((@($androidJar) + $libJars) -join ';'), '-d', "$out\classes") + $sources)

Write-Host '3/5 dex'
$classes = @(Get-ChildItem "$out\classes" -Recurse -Filter *.class | ForEach-Object FullName)
Run "$bt\d8.bat" (@('--release', '--min-api', '24', '--lib', $androidJar, '--output', "$out\dex") + $classes + $libJars)

Write-Host '4/5 package'
Copy-Item "$out\base.apk" "$out\unsigned.apk"
$dexFiles = @(Get-ChildItem "$out\dex" -Filter 'classes*.dex' | ForEach-Object Name)   # classes.dex, classes2.dex, ...
Push-Location "$out\dex"; try { Run "$Jdk\bin\jar.exe" (@('uf', "$out\unsigned.apk") + $dexFiles) } finally { Pop-Location }
Run "$bt\zipalign.exe" @('-f', '-p', '4', "$out\unsigned.apk", "$out\aligned.apk")

Write-Host '5/5 sign'
$ks = Join-Path $here 'vladstream.keystore'
if (-not (Test-Path $ks)) {
    # One key per install: keep this file, or Android will refuse to update the app (uninstall first if it is lost).
    Run "$Jdk\bin\keytool.exe" @('-genkeypair', '-keystore', $ks, '-alias', 'vladstream', '-keyalg', 'RSA', '-keysize', '2048', '-validity', '10000',
        '-storepass', 'vladstream', '-keypass', 'vladstream', '-dname', 'CN=VladStream Deck, O=VladStream Deck')
}
Run "$bt\apksigner.bat" @('sign', '--ks', $ks, '--ks-pass', 'pass:vladstream', '--key-pass', 'pass:vladstream', '--ks-key-alias', 'vladstream',
    '--out', "$out\VladStreamDeck.apk", "$out\aligned.apk")
@{ versionName = $VersionName; versionCode = $VersionCode; built = (Get-Date).ToString('s') } | ConvertTo-Json | Set-Content -Encoding ascii "$out\version.json"
Remove-Item "$out\base.apk", "$out\unsigned.apk", "$out\aligned.apk", "$out\res*.zip", "$out\jars", "$out\aar-res" -Recurse -ErrorAction SilentlyContinue
$size = [math]::Round((Get-Item "$out\VladStreamDeck.apk").Length / 1KB)
Write-Host "Built $out\VladStreamDeck.apk ($size KB, version $VersionName)"
