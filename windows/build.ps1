param([string] $Version)
if (!$Version) {
    $versionPath = Join-Path $PSScriptRoot '..\VERSION'
    $Version = if (Test-Path -LiteralPath $versionPath) { (Get-Content -LiteralPath $versionPath -Raw).Trim() } else { '0.4.0-dev' }
}
if ($Version -notmatch '^\d+\.\d+\.\d+(?:-[0-9A-Za-z]+(?:[.-][0-9A-Za-z]+)*)?$') { throw 'Invalid version.' }
$ErrorActionPreference = 'Stop'
$buildDir = Join-Path $PSScriptRoot 'dist'
New-Item -ItemType Directory -Path $buildDir -Force | Out-Null
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$output = Join-Path $buildDir 'BetterClipboard.exe'
$versionSource = Join-Path $buildDir 'VersionInfo.g.cs'
$fileVersion = "$($Version.Split('-')[0]).0"
Set-Content -LiteralPath $versionSource -Encoding UTF8 -Value @"
[assembly:System.Reflection.AssemblyVersion("$fileVersion")]
[assembly:System.Reflection.AssemblyFileVersion("$fileVersion")]
[assembly:System.Reflection.AssemblyInformationalVersion("$Version")]
"@

& $csc /nologo /target:winexe /platform:anycpu /optimize+ /r:System.Windows.Forms.dll /r:System.Drawing.dll /r:System.Core.dll /r:System.Web.Extensions.dll "/out:$output" "/win32icon:$PSScriptRoot\AppIcon.ico" (Join-Path $PSScriptRoot 'Common.cs') (Join-Path $PSScriptRoot 'BetterClipboard.cs') (Join-Path $PSScriptRoot 'LanWindow.cs') (Join-Path $PSScriptRoot 'PairedDevices.cs') (Join-Path $PSScriptRoot 'LanPermissions.cs') $versionSource
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
$goExecutable = if ($env:BETTER_CLIPBOARD_GO) { $env:BETTER_CLIPBOARD_GO } else { (Get-Command go -ErrorAction Stop).Source }
Push-Location (Join-Path $PSScriptRoot '..\sync')
try {
    & $goExecutable build -trimpath -o (Join-Path $buildDir 'BetterClipboardLink.exe') .
    if ($LASTEXITCODE -ne 0) { throw 'LAN helper build failed' }
} finally { Pop-Location }
$start = New-Object Diagnostics.ProcessStartInfo
$start.FileName = $output
$start.Arguments = '--self-test'
$start.UseShellExecute = $false
$start.CreateNoWindow = $true
$process = [Diagnostics.Process]::Start($start)
if (!$process.WaitForExit(10000) -or $process.ExitCode -ne 0) { throw 'Self-test failed' }
Write-Output $output
