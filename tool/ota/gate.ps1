<#
.SYNOPSIS
  The release gate: update the PREVIOUS stable Windows build to this one, on a
  Windows runner, before this build's update is published.

.DESCRIPTION
  Downloads <base>-latest-windows.zip from downloads.madar-pos.cloud (the
  previous stable) and runs tool/ota/e2e.ps1 from it to -NewZip with the real
  signed release (no test key): the old build's own update code checks,
  verifies, downloads and hands off; the new build's helper swaps and the new
  exe must start. Writes `verdict=<v>` to $env:GITHUB_OUTPUT:
    passed          - the update worked: publish it;
    skipped-pre-ota - there is no previous stable (a 404) or it has no
                      updater (the first OTA release): nothing installed can
                      take it, publish;
    skipped-same    - the previous stable IS this build (a re-run): publish
                      nothing new;
    failed          - refuse to publish (exit 1).
#>
param(
  [Parameter(Mandatory)] [string] $App,
  [Parameter(Mandatory)] [string] $Exe,
  [Parameter(Mandatory)] [string] $Base,
  [Parameter(Mandatory)] [string] $NewZip,
  [Parameter(Mandatory)] [string] $OtaDir,
  [Parameter(Mandatory)] [string] $Folder,
  [Parameter(Mandatory)] [string] $Name,
  [string] $Downloads = 'https://downloads.madar-pos.cloud'
)

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
function Verdict([string] $v) {
  Write-Host "gate verdict: $v"
  if ($env:GITHUB_OUTPUT) { "verdict=$v" | Out-File -Append -Encoding utf8 $env:GITHUB_OUTPUT }
}

$release = Join-Path $OtaDir "$Name.release.json"
$signature = "$release.sig"
if (-not (Test-Path $release) -or -not (Test-Path $signature)) { throw "no signed release in $OtaDir" }
$r = Get-Content $release -Raw -Encoding utf8 | ConvertFrom-Json
$expect = "$($r.version)+$($r.build)"

$work = Join-Path ([IO.Path]::GetTempPath()) "madar-gate-$App"
if (Test-Path $work) { Remove-Item -Recurse -Force $work }
New-Item -ItemType Directory -Force -Path $work | Out-Null
$prevZip = Join-Path $work 'previous.zip'
try {
  Invoke-WebRequest -UseBasicParsing -MaximumRetryCount 3 -RetryIntervalSec 10 `
    -Uri "$Downloads/files/$App/latest/$Base-latest-windows.zip" -OutFile $prevZip
} catch {
  # Only a missing latest link means there is no previous build; a timeout, a
  # 5xx or a 403 says nothing about the tills, so the update is held back.
  if ([int]$_.Exception.Response.StatusCode -eq 404) {
    Write-Host "::notice::no previous stable Windows build to update from ($($_.Exception.Message))"
    Verdict 'skipped-pre-ota'; exit 0
  }
  Write-Host "::error::could not download the previous stable Windows build: the update is NOT published, re-run this job. $($_.Exception.Message)"
  Verdict 'failed'; exit 1
}
$prevDir = Join-Path $work 'previous'
Expand-Archive -Path $prevZip -DestinationPath $prevDir
if (-not (Test-Path (Join-Path $prevDir 'madar-updater.exe'))) {
  Write-Host '::notice::the previous stable build predates Windows updates: this is the first OTA release, nothing installed can take it'
  Verdict 'skipped-pre-ota'; exit 0
}
$newDir = Join-Path $work 'new'
Expand-Archive -Path $NewZip -DestinationPath $newDir
$prevVersion = (Get-Item (Join-Path $prevDir $Exe)).VersionInfo.ProductVersion
$newVersion = (Get-Item (Join-Path $newDir $Exe)).VersionInfo.ProductVersion
if ($prevVersion -eq $newVersion) {
  Write-Host "::notice::the previous stable is this build ($newVersion): a re-run, nothing new to publish"
  Verdict 'skipped-same'; exit 0
}

try {
  & (Join-Path $here 'e2e.ps1') -App $App -Exe $Exe -OldZip $prevZip -NewZip $NewZip `
    -Release $release -Signature $signature -Folder $Folder -Name $Name -ExpectVersion $expect
} catch {
  Write-Host "::error::the update from the previous stable ($prevVersion) to $newVersion failed on Windows: the update is NOT published. $($_.Exception.Message)"
  Verdict 'failed'; exit 1
}
Verdict 'passed'
