$ErrorActionPreference = 'Stop'
# Compile the production Windows types into a standalone STA fixture.
# No running Better Clipboard process, network or real clipboard contents are needed.
$buildDir = Join-Path $PSScriptRoot 'dist'
New-Item -ItemType Directory -Path $buildDir -Force | Out-Null
$caseDir = Join-Path $buildDir ('paired-test-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $caseDir | Out-Null
$exe = Join-Path $caseDir 'PairedWindowsTests.exe'
$history = Join-Path $caseDir 'history.bin'
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
try {
    & $csc /nologo /target:exe /main:PairedWindowsTests /r:System.Windows.Forms.dll /r:System.Drawing.dll /r:System.Core.dll /r:System.Web.Extensions.dll "/out:$exe" (Join-Path $PSScriptRoot 'Common.cs') (Join-Path $PSScriptRoot 'BetterClipboard.cs') (Join-Path $PSScriptRoot 'LanWindow.cs') (Join-Path $PSScriptRoot 'PairedDevices.cs') (Join-Path $PSScriptRoot 'LanPermissions.cs') (Join-Path $PSScriptRoot 'PairedWindowsTests.cs')
    if ($LASTEXITCODE -ne 0) { throw 'Windows paired-device tests did not compile.' }
    & $exe $caseDir
    if ($LASTEXITCODE -ne 0) { throw 'Windows paired-device tests failed.' }
} finally {
    foreach ($path in @($exe, $history, "$history.tmp")) {
        if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -ErrorAction Stop }
    }
    if ((Test-Path -LiteralPath $caseDir) -and !(Get-ChildItem -LiteralPath $caseDir -Force | Select-Object -First 1)) {
        Remove-Item -LiteralPath $caseDir -ErrorAction Stop
    }
}
