# Collects what belongs on the Kobo into dist/, laid out like the device:
#     tools/package.ps1              both apps, with the Primitive images
#     tools/package.ps1 -NoImages    without the images
#     tools/package.ps1 -Dev         also the menu entries "SSH on", "Telnet on" and "FTP on"
# Then copy dist/.adds onto the Kobo and merge it with the .adds folder there.
# settings.ini and logs are left out, so the settings made on the Kobo stay.
# It does not build: run tools/build-<app>.sh first if the C sources changed.

param(
    [switch]$NoImages,
    [switch]$Dev
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$Dist = Join-Path $Root 'dist'
$Target = Join-Path $Dist '.adds'

$Apps = @(
    @{ Folder = 'ShanShui'; App = 'ShanShui' },
    @{ Folder = 'Primitive';        App = 'Primitive' }
)
# Files an app or a test run writes next to its scripts.
$Skip = @('settings.ini', 'log.txt', 'pwrtest.csv', 'selftest.txt', 'frame.txt', 'test.pgm', 'PUT_IMAGES_HERE')

# Start empty, so nothing from an earlier run is left over.
if (Test-Path -LiteralPath $Dist) { Remove-Item -LiteralPath $Dist -Recurse -Force }
New-Item -ItemType Directory -Force (Join-Path $Target 'nm') | Out-Null

foreach ($a in $Apps) {
    $adds = Join-Path $Root (Join-Path $a.Folder '.adds')
    $source = Join-Path $adds $a.App
    foreach ($file in Get-ChildItem -LiteralPath $source -Recurse -File -Force) {
        $relative = $file.FullName.Substring($adds.Length + 1)
        if ($Skip -contains $file.Name) { continue }
        if ($NoImages -and $relative -like '*\images\*') { continue }
        $to = Join-Path $Target $relative
        New-Item -ItemType Directory -Force (Split-Path -Parent $to) | Out-Null
        Copy-Item -LiteralPath $file.FullName -Destination $to
    }
    Copy-Item -LiteralPath (Join-Path $adds "nm\$($a.App).ini") -Destination (Join-Path $Target 'nm')
}
# The Primitive viewer reads its pictures from here, also when none were packaged.
New-Item -ItemType Directory -Force (Join-Path $Target 'Primitive\images') | Out-Null

if ($Dev) {
    foreach ($name in 'ssh.ini', 'telnet.ini') {
        Copy-Item -LiteralPath (Join-Path $Root "ShanShui\.adds\nm\$name") -Destination (Join-Path $Target 'nm')
    }
}

$files = Get-ChildItem -LiteralPath $Dist -Recurse -File -Force
Write-Host ('dist: {0} files, {1:N1} MB' -f $files.Count, (($files | Measure-Object Length -Sum).Sum / 1MB))
Write-Host "Copy $Target onto the Kobo (merge with the .adds folder there)."
