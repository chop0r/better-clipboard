param(
    [string] $Version,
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
& $Compiler "/DAppVersion=$Version" "/DAppFileVersion=$($Version.Split('-')[0]).0" "/O$dist" (Join-Path $PSScriptRoot 'BetterClipboard.iss')
if ($LASTEXITCODE -ne 0) { throw 'Inno Setup build failed.' }
Get-Item -LiteralPath (Join-Path $dist "Better-Clipboard-$Version-Windows-Setup.exe")
