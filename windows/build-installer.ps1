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
$screenshotRevision = 'c055f6ac31ca50ede3f988c2e4d3a7fe18f41040'
$screenshotHash = 'FA916C0E2533760A1032244BC763FA56CD8471951607019E8690EF9544478820'
$screenshotVersion = '0.6.1-beta.1'
$sourceName = "better-screenshot-$screenshotRevision"
if (!$ScreenshotArchive) {
    $ScreenshotArchive = Join-Path $dist "$sourceName.zip"
    if (!(Test-Path -LiteralPath $ScreenshotArchive -PathType Leaf)) {
        $download = "$ScreenshotArchive.$([Guid]::NewGuid().ToString('N')).download"
        try {
            Invoke-WebRequest -UseBasicParsing -Uri "https://github.com/chop0r/better-screenshot/archive/$screenshotRevision.zip" -OutFile $download
            if ((Get-FileHash -LiteralPath $download -Algorithm SHA256).Hash -ne $screenshotHash) {
                throw 'Better Screenshot source archive checksum mismatch.'
            }
            Move-Item -LiteralPath $download -Destination $ScreenshotArchive
        } finally {
            if (Test-Path -LiteralPath $download) { Remove-Item -LiteralPath $download }
        }
    }
}
if ((Get-FileHash -LiteralPath $ScreenshotArchive -Algorithm SHA256).Hash -ne $screenshotHash) {
    throw 'Better Screenshot source archive checksum mismatch.'
}

Add-Type -AssemblyName System.IO.Compression.FileSystem
$source = New-Item -ItemType Directory -Path (Join-Path $dist ("screenshot-build-" + [Guid]::NewGuid().ToString('N')))
try {
    [IO.Compression.ZipFile]::ExtractToDirectory((Resolve-Path -LiteralPath $ScreenshotArchive).Path, $source.FullName)
    $windows = Join-Path $source.FullName "$sourceName\windows"
    & (Join-Path $windows 'build.ps1')
    if ($LASTEXITCODE -ne 0) { throw 'Better Screenshot build failed.' }
    $editor = Get-Item -LiteralPath (Join-Path $windows 'dist\BetterScreenshot.exe')
    if ($editor.VersionInfo.ProductVersion -ne $screenshotVersion) {
        throw 'Incorrect Better Screenshot product version.'
    }
    Copy-Item -LiteralPath $editor.FullName -Destination (Join-Path $dist 'BetterScreenshot.exe') -Force
} finally {
    $distRoot = (Get-Item -LiteralPath $dist).FullName
    if ($source.Parent.FullName -ne $distRoot -or $source.Name -notmatch '^screenshot-build-[0-9a-f]{32}$') {
        throw 'Unexpected Better Screenshot build directory.'
    }
    Remove-Item -LiteralPath $source.FullName -Force -Recurse
}
& $Compiler "/DAppVersion=$Version" "/DAppFileVersion=$($Version.Split('-')[0]).0" "/O$dist" (Join-Path $PSScriptRoot 'BetterClipboard.iss')
if ($LASTEXITCODE -ne 0) { throw 'Inno Setup build failed.' }
Get-Item -LiteralPath (Join-Path $dist "Better-Clipboard-$Version-Windows-Setup.exe")
