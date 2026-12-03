$ErrorActionPreference = 'Stop'
$buildDir = Join-Path $PSScriptRoot 'dist'
New-Item -ItemType Directory -Path $buildDir -Force | Out-Null
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$output = Join-Path $buildDir 'BetterClipboard.exe'
& $csc /nologo /target:winexe /platform:anycpu /optimize+ /r:System.Windows.Forms.dll /r:System.Drawing.dll /r:System.Core.dll "/out:$output" "/win32icon:$PSScriptRoot\AppIcon.ico" (Join-Path $PSScriptRoot 'Common.cs') (Join-Path $PSScriptRoot 'BetterClipboard.cs')
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
$start = New-Object Diagnostics.ProcessStartInfo
$start.FileName = $output
$start.Arguments = '--self-test'
$start.UseShellExecute = $false
$start.CreateNoWindow = $true
$process = [Diagnostics.Process]::Start($start)
if (!$process.WaitForExit(10000) -or $process.ExitCode -ne 0) { throw 'Self-test failed' }
Write-Output $output
