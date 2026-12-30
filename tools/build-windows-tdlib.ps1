# Build Telegram's official Local Bot API server (telegram-bot-api.exe) and tdjson.dll/tdjson.lib
# from pinned commits on Windows x86_64 (MSVC + vcpkg).
#
# Usage: pwsh -File tools/build-windows-tdlib.ps1 [-Jobs 2] [-VcpkgToolchain <path>]
param(
    [int]$Jobs = 2,
    [string]$VcpkgToolchain = ""
)

$ErrorActionPreference = "Stop"

# ---- pins (keep in sync with tools/build-local-bot-api.sh) ----------------
$TBA_REPO = "https://github.com/tdlib/telegram-bot-api.git"
$TBA_COMMIT = "5df614c91dab8662cfbb24a501ec89949fdcfebb"   # server version 10.5
$TD_REPO = "https://github.com/tdlib/td.git"
$TD_COMMIT = "f10611ee1f03f91ddae8185483a1ccfd3d664668"    # submodule pin of TBA_COMMIT
# -----------------------------------------------------------------------------

$root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$work = Join-Path $root ".build\telegram-bot-api"
$src = Join-Path $work "src"
$build = Join-Path $work "build"
$tbaDest = Join-Path $root "vendor\telegram-bot-api\windows-x86_64"
$tdDest = Join-Path $root "vendor\tdlib\windows-x86_64"

New-Item -ItemType Directory -Force -Path $work, (Join-Path $tbaDest "bin"), (Join-Path $tdDest "lib") | Out-Null

function Fetch-Pinned {
    param([string]$Repo, [string]$Commit, [string]$Dir)
    if (-not (Test-Path (Join-Path $Dir ".git"))) {
        New-Item -ItemType Directory -Force -Path $Dir | Out-Null
        git init -q $Dir
        git -C $Dir remote add origin $Repo
    }
    git -C $Dir fetch -q --depth 1 origin $Commit
    git -C $Dir checkout -q --force FETCH_HEAD
    $got = (git -C $Dir rev-parse HEAD).Trim()
    if ($got -ne $Commit) {
        throw "integrity failure: $Repo expected $Commit got $got"
    }
    Write-Host "verified $Repo @ $Commit"
}

Fetch-Pinned -Repo $TBA_REPO -Commit $TBA_COMMIT -Dir $src
Fetch-Pinned -Repo $TD_REPO -Commit $TD_COMMIT -Dir (Join-Path $src "td")

$gperf = (Get-Command gperf -ErrorAction SilentlyContinue).Source
if (-not $gperf) {
    throw "gperf not found. Install it (e.g. choco install -y gperf)."
}

if (-not $VcpkgToolchain) {
    if ($env:VCPKG_ROOT) {
        $VcpkgToolchain = Join-Path $env:VCPKG_ROOT "scripts\buildsystems\vcpkg.cmake"
    } elseif ($env:VCPKG_INSTALLATION_ROOT) {
        $VcpkgToolchain = Join-Path $env:VCPKG_INSTALLATION_ROOT "scripts\buildsystems\vcpkg.cmake"
    }
}
if (-not $VcpkgToolchain -or -not (Test-Path $VcpkgToolchain)) {
    throw "vcpkg toolchain file not found. Set VCPKG_ROOT or pass -VcpkgToolchain."
}

$cmakeArgs = @(
    "-S", $src,
    "-B", $build,
    "-A", "x64",
    "-DCMAKE_BUILD_TYPE=Release",
    "-DCMAKE_TOOLCHAIN_FILE=$VcpkgToolchain",
    "-DVCPKG_TARGET_TRIPLET=x64-windows",
    "-DGPERF_EXECUTABLE=$gperf"
)
& cmake @cmakeArgs
if ($LASTEXITCODE -ne 0) { throw "cmake configure failed" }

& cmake --build $build --config Release --target telegram-bot-api -j $Jobs
if ($LASTEXITCODE -ne 0) { throw "cmake build (telegram-bot-api) failed" }

# `td` is added with EXCLUDE_FROM_ALL, so the Visual Studio generator leaves tdjson out of the
# solution and `cmake --build --target tdjson` looks for tdjson.vcxproj in the wrong directory.
# Build the generated project directly with MSBuild instead.
$msbuild = (Get-Command msbuild.exe -ErrorAction SilentlyContinue).Source
if (-not $msbuild) {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"
    if (Test-Path $vswhere) {
        $msbuild = (& $vswhere -latest -requires Microsoft.Component.MSBuild -find "MSBuild\**\Bin\MSBuild.exe" | Select-Object -First 1)
    }
}
if (-not $msbuild) {
    throw "msbuild.exe not found (install Visual Studio Build Tools)."
}
$tdjsonProj = Join-Path $build "td\tdjson.vcxproj"
if (-not (Test-Path $tdjsonProj)) {
    throw "tdjson.vcxproj not found at $tdjsonProj"
}
& $msbuild $tdjsonProj "/p:Configuration=Release" "/p:Platform=x64" "/m:$Jobs" "/nologo" "/v:minimal"
if ($LASTEXITCODE -ne 0) { throw "msbuild (tdjson) failed" }

$tbaExe = Join-Path $build "Release\telegram-bot-api.exe"
if (-not (Test-Path $tbaExe)) {
    throw "telegram-bot-api.exe not found at $tbaExe"
}
Copy-Item -Force $tbaExe (Join-Path $tbaDest "bin\telegram-bot-api.exe")

$tdDll = Join-Path $build "td\Release\tdjson.dll"
$tdLib = Join-Path $build "td\Release\tdjson.lib"
if (-not (Test-Path $tdDll) -or -not (Test-Path $tdLib)) {
    throw "tdjson.dll/tdjson.lib not found under $build\td\Release"
}
Copy-Item -Force $tdDll (Join-Path $tdDest "lib\tdjson.dll")
Copy-Item -Force $tdLib (Join-Path $tdDest "lib\tdjson.lib")

# Bundle companion runtime DLLs (OpenSSL, zlib) emitted alongside the build.
foreach ($dllDir in @((Join-Path $build "Release"), (Join-Path $build "td\Release"), (Join-Path $build "vcpkg_installed\x64-windows\bin"))) {
    if (Test-Path $dllDir) {
        Get-ChildItem -Path $dllDir -Filter "*.dll" | ForEach-Object {
            Copy-Item -Force $_.FullName (Join-Path $tdDest "lib\$($_.Name)")
        }
    }
}
if ($env:VCPKG_ROOT -and (Test-Path (Join-Path $env:VCPKG_ROOT "installed\x64-windows\bin"))) {
    Get-ChildItem -Path (Join-Path $env:VCPKG_ROOT "installed\x64-windows\bin") -Filter "*.dll" | ForEach-Object {
        Copy-Item -Force $_.FullName (Join-Path $tdDest "lib\$($_.Name)")
    }
}

$tbaSha = (Get-FileHash -Algorithm SHA256 (Join-Path $tbaDest "bin\telegram-bot-api.exe")).Hash.ToLower()
$tdSha = (Get-FileHash -Algorithm SHA256 (Join-Path $tdDest "lib\tdjson.dll")).Hash.ToLower()
$now = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")

@"
telegram_bot_api_commit=$TBA_COMMIT
td_commit=$TD_COMMIT
arch=windows-x86_64
sha256=$tbaSha
built_at=$now
"@ | Set-Content -Encoding UTF8 (Join-Path $tbaDest "BUILDINFO")

@"
td_commit=$TD_COMMIT
arch=windows-x86_64
file=tdjson.dll
sha256=$tdSha
built_at=$now
"@ | Set-Content -Encoding UTF8 (Join-Path $tdDest "BUILDINFO")

Write-Host "installed telegram-bot-api.exe ($tbaSha) and tdjson.dll ($tdSha)"
