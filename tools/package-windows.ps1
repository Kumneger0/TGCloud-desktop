# Package TGCloud for Windows (x86_64) as a portable .zip archive.
#
# Usage: pwsh -File tools/package-windows.ps1 -Version 0.1.0 [-OutDir dist]
param(
    [Parameter(Mandatory = $true)]
    [string]$Version,
    [string]$OutDir = "dist"
)

$ErrorActionPreference = "Stop"

$cleanVersion = $Version.TrimStart("v")
$root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$tgcloudExe = Join-Path $root "tgcloud.exe"
$tbaExe = Join-Path $root "vendor\telegram-bot-api\windows-x86_64\bin\telegram-bot-api.exe"
$tdLibDir = Join-Path $root "vendor\tdlib\windows-x86_64\lib"

foreach ($req in @($tgcloudExe, $tbaExe, (Join-Path $tdLibDir "tdjson.dll"))) {
    if (-not (Test-Path $req)) {
        throw "required input missing: $req"
    }
}

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$outAbs = (Resolve-Path $OutDir).Path

$pkgName = "tgcloud-v$cleanVersion-windows-x86_64"
$stage = Join-Path ([System.IO.Path]::GetTempPath()) ("tgcloud-win-stage-" + [Guid]::NewGuid().ToString("N"))
$pkgDir = Join-Path $stage $pkgName
New-Item -ItemType Directory -Force -Path $pkgDir | Out-Null

try {
    Copy-Item -Force $tgcloudExe (Join-Path $pkgDir "tgcloud.exe")
    Copy-Item -Force $tbaExe (Join-Path $pkgDir "telegram-bot-api.exe")
    Get-ChildItem -Path $tdLibDir -Filter "*.dll" | ForEach-Object {
        Copy-Item -Force $_.FullName (Join-Path $pkgDir $_.Name)
    }
    if (Test-Path (Join-Path $root "README.md")) {
        Copy-Item -Force (Join-Path $root "README.md") (Join-Path $pkgDir "README.md")
    }

    $buildInfo = @("tgcloud_version=v$cleanVersion", "arch=windows-x86_64")
    $tbaInfo = Join-Path $root "vendor\telegram-bot-api\windows-x86_64\BUILDINFO"
    $tdInfo = Join-Path $root "vendor\tdlib\windows-x86_64\BUILDINFO"
    if (Test-Path $tbaInfo) {
        $buildInfo += "", "[telegram-bot-api]"
        $buildInfo += (Get-Content $tbaInfo)
    }
    if (Test-Path $tdInfo) {
        $buildInfo += "", "[tdlib]"
        $buildInfo += (Get-Content $tdInfo)
    }
    $buildInfo | Set-Content -Encoding UTF8 (Join-Path $pkgDir "BUILDINFO")

    $zipPath = Join-Path $outAbs "$pkgName.zip"
    if (Test-Path $zipPath) { Remove-Item -Force $zipPath }
    Compress-Archive -Path $pkgDir -DestinationPath $zipPath -Force
    Write-Host "created $zipPath"
} finally {
    if (Test-Path $stage) {
        Remove-Item -Recurse -Force $stage
    }
}
