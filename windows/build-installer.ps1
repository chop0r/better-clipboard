param(
    [string] $Version,
    [string] $ScreenshotArchive,
    [string] $Compiler = $env:BETTER_CLIPBOARD_ISCC
)
$ErrorActionPreference = 'Stop'
if (!$Version) {
    $Version = (Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\VERSION') -Raw).Trim()
}
if ($Version -notmatch '^\d+\.\d+\.\d+-beta\.[1-9]\d*$') { throw 'Expected a beta version.' }
if (!$Compiler) {
    $cmd = Get-Command ISCC.exe -ErrorAction SilentlyContinue
    if ($cmd) { $Compiler = $cmd.Source }
}
if (!$Compiler) {
    foreach ($root in @([Environment]::GetFolderPath('ProgramFilesX86'), $env:ProgramFiles)) {
        if (!$root) { continue }
        $candidate = Join-Path $root 'Inno Setup 6\ISCC.exe'
        if (Test-Path -LiteralPath $candidate) { $Compiler = $candidate; break }
    }
}
if (!$Compiler -or !(Test-Path -LiteralPath $Compiler -PathType Leaf)) {
    throw 'Install Inno Setup 6 or set BETTER_CLIPBOARD_ISCC to ISCC.exe.'
}
& (Join-Path $PSScriptRoot 'build.ps1') -Version $Version
if ($LASTEXITCODE -ne 0) { throw 'Application build failed.' }
$dist = Join-Path $PSScriptRoot 'dist'
$screenshotRepo = 'chop0r/better-screenshot'
$screenshotTag = 'alpha-windows-0.1.11'
$screenshotAsset = 'Better-Tools-Windows-alpha-0.1.11.zip'
if (!$ScreenshotArchive) {
    $ScreenshotArchive = Join-Path $dist $screenshotAsset
    if (!(Test-Path -LiteralPath $ScreenshotArchive)) {
        Invoke-WebRequest -UseBasicParsing -Uri "https://github.com/$screenshotRepo/releases/download/$screenshotTag/$screenshotAsset" -OutFile $ScreenshotArchive
    }
}
if ((Get-FileHash -LiteralPath $ScreenshotArchive -Algorithm SHA256).Hash -ne 'F25E4645736A7E06299FF2CA5C1749B60628EBFB6A63291AC51C939CA701F451') {
    throw 'Better Screenshot archive checksum mismatch.'
}
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [IO.Compression.ZipFile]::OpenRead((Resolve-Path -LiteralPath $ScreenshotArchive).Path)
$editor = Join-Path $dist 'BetterScreenshot.exe'
try {
    $entry = $zip.GetEntry('BetterScreenshot.exe')
    if (!$entry) { throw 'BetterScreenshot.exe missing from the release archive.' }
    [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $editor, $true)
} finally {
    $zip.Dispose()
}
if ((Get-FileHash -LiteralPath $editor -Algorithm SHA256).Hash -ne 'D0F0A766B05758B4D4835E5117EF7B3AE141DA6DF2BBAB33B63E7CC25629F5C2') {
    throw 'BetterScreenshot.exe checksum mismatch.'
}
& $Compiler "/DAppVersion=$Version" "/DAppFileVersion=$($Version.Split('-')[0]).0" "/O$dist" (Join-Path $PSScriptRoot 'BetterClipboard.iss')
if ($LASTEXITCODE -ne 0) { throw 'Inno Setup build failed.' }
Get-Item -LiteralPath (Join-Path $dist "Better-Clipboard-$Version-Windows-Setup.exe")
