# Builds Clippy's Windows installer into desktop-rs/target/installer.
#
#   ./package.ps1                  Clippy Preview: its own profile, beside the real Clippy
#   ./package.ps1 -Channel stable  Clippy, which opens the real profile
#
# Needs NSIS with the WinShell plugin; electron-builder's cached copy does.
param(
    [ValidateSet('preview', 'stable')] [string] $Channel = 'preview',
    [string] $Nsis = "$env:LOCALAPPDATA\electron-builder\Cache\nsis\nsis-3.0.4.1",
    [string] $NsisPlugins = "$env:LOCALAPPDATA\electron-builder\Cache\nsis\nsis-resources-3.4.1\plugins\x86-unicode"
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path "$PSScriptRoot\..\..").Path
$makensis = Join-Path $Nsis 'Bin\makensis.exe'
foreach ($f in $makensis, (Join-Path $NsisPlugins 'WinShell.dll')) {
    if (-not (Test-Path $f)) { throw "Missing $f" }
}

# Its own target folder: the channel is compiled in, and a dev build must never pick one up.
$target = Join-Path $root "target\package-$Channel"
$triple = 'x86_64-pc-windows-msvc'
$before, $flags = $env:CLIPPY_RELEASE, $env:RUSTFLAGS
$env:CLIPPY_RELEASE = $Channel
# The C runtime goes in the exe: nothing else has to be installed first.
$env:RUSTFLAGS = '-C target-feature=+crt-static'
try {
    cargo build --release --locked --target $triple -p clippy-desktop --manifest-path "$root\Cargo.toml" --target-dir $target
    if ($LASTEXITCODE) { throw "cargo build failed" }
} finally {
    $env:CLIPPY_RELEASE, $env:RUSTFLAGS = $before, $flags
}
$exe = Join-Path $target "$triple\release\clippy.exe"
$version = (Get-Item $exe).VersionInfo.ProductVersion.Trim()

$preview = $Channel -eq 'preview'
$name = if ($preview) { 'Clippy Preview' } else { 'Clippy' }
$out = New-Item -ItemType Directory -Force (Join-Path $root 'target\installer')
$setup = Join-Path $out "$name Setup $version.exe"
$defines = @{
    NAME      = $name
    APP_ID    = if ($preview) { 'io.clippy.app.preview' } else { 'io.clippy.app' }
    RUN_VALUE = $name
    FOLDER    = $name
    VERSION   = $version
    EXE       = $exe
    ICON      = "$root\assets\clippy.ico"
    OUT       = $setup
    PLUGINS   = $NsisPlugins
}
& $makensis /V2 /WX @($defines.GetEnumerator() | ForEach-Object { "/D$($_.Key)=$($_.Value)" }) "$PSScriptRoot\clippy.nsi"
if ($LASTEXITCODE) { throw "makensis failed" }
Get-Item $setup | Select-Object FullName, Length
