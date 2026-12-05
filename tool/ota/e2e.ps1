<#
.SYNOPSIS
  One real Windows update, end to end, through the shipped code path.

.DESCRIPTION
  Unzips -OldZip into %USERPROFILE%\Desktop\Madar (the tills' layout), serves
  a signed channel file for -NewZip from a local server, starts the OLD app
  with --madar-update-selftest (its own core checks, verifies, downloads,
  stages and starts the NEW build's helper), then waits for the helper's
  result and checks the folder:
    updated  - Desktop\Madar holds the new build (the exe's version), the old
               one is in %LOCALAPPDATA%\Madar\<app>\previous, the new exe at
               the same path starts (--madar-verify-boot) and writes its
               boot marker;
    reverted - the old build is back, whole; the new one is in failed\ and
               marked bad.
  Used by .github/workflows/ota-windows.yml (two builds of this commit,
  signed with a throwaway key) and by the release gate (the previous stable
  zip to the new one, with the real signature).

.EXAMPLE
  tool/ota/e2e.ps1 -App pos -Exe madar.exe -OldZip v1.zip -NewZip v2.zip `
    -Release v2.release.json -Signature v2.release.json.sig `
    -Folder 0.22.0 -Name Madar-POS-0.22.0-windows.zip `
    -ExpectVersion 0.22.0+1002 -TestKeyHex <hex>
#>
param(
  [Parameter(Mandatory)] [string] $App,
  [Parameter(Mandatory)] [string] $Exe,
  [Parameter(Mandatory)] [string] $OldZip,
  [Parameter(Mandatory)] [string] $NewZip,
  [Parameter(Mandatory)] [string] $Release,
  [Parameter(Mandatory)] [string] $Signature,
  [Parameter(Mandatory)] [string] $Folder,
  [Parameter(Mandatory)] [string] $Name,
  [Parameter(Mandatory)] [string] $ExpectVersion,
  [string] $TestKeyHex = '',
  [ValidateSet('close', 'restart')] [string] $Mode = 'close',
  [ValidateSet('updated', 'reverted')] [string] $Expect = 'updated',
  [int] $TimeoutSeconds = 420
)

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$install = Join-Path $env:USERPROFILE 'Desktop\Madar'
$root = Join-Path $env:LOCALAPPDATA "Madar\$App"
$work = Join-Path ([IO.Path]::GetTempPath()) "madar-ota-e2e-$App-$PID"
$srv = Join-Path $work 'srv'

function Fail([string] $msg) {
  Write-Host "::error::$msg"
  Show-Log
  throw $msg
}

function Show-Log {
  $log = Join-Path $root 'update.log'
  if (Test-Path $log) {
    Write-Host '----- update.log -----'
    Get-Content $log | ForEach-Object { Write-Host $_ }
    Write-Host '----------------------'
  }
}

function Exe-Version([string] $path) {
  (Get-Item $path).VersionInfo.ProductVersion
}

# Start an exe and wait for IT to exit (not its descendants: -Wait would also
# wait for the helper and, after a restart, the relaunched app).
function Run-Exe([string] $path, [string[]] $argv, [int] $seconds = 300) {
  $p = Start-Process -PassThru -FilePath $path -ArgumentList $argv -WorkingDirectory (Split-Path -Parent $path)
  $null = $p.Handle
  if (-not $p.WaitForExit($seconds * 1000)) {
    Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
    Fail "$path $argv did not exit within $seconds s"
  }
  return $p.ExitCode
}

function Stop-App {
  $base = [IO.Path]::GetFileNameWithoutExtension($Exe)
  Get-Process -Name $base -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
  Get-Process -Name 'madar-updater' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
  Start-Sleep -Milliseconds 500
}

# A clean till: the old build unzipped by hand, no update state.
Stop-App
foreach ($p in @($install, $root, $work)) {
  if (Test-Path $p) { Remove-Item -Recurse -Force $p }
}
New-Item -ItemType Directory -Force -Path $install, $srv | Out-Null
Expand-Archive -Path $OldZip -DestinationPath $install
if (-not (Test-Path (Join-Path $install $Exe))) { Fail "$Exe is not at the top of $OldZip" }
if (-not (Test-Path (Join-Path $install 'madar-updater.exe'))) {
  Fail "$OldZip has no madar-updater.exe: it predates Windows updates"
}
$oldVersion = Exe-Version (Join-Path $install $Exe)
$newDir = Join-Path $work 'new'
Expand-Archive -Path $NewZip -DestinationPath $newDir
$newVersion = Exe-Version (Join-Path $newDir $Exe)
Write-Host "old build $oldVersion -> new build $newVersion (expect $Expect, mode $Mode)"

# The downloads host, locally: the channel files and the zip at the signed path.
$chan = Join-Path $srv "updates\$App\windows"
$files = Join-Path $srv "files\$App\$Folder"
New-Item -ItemType Directory -Force -Path $chan, $files | Out-Null
Copy-Item $NewZip (Join-Path $files $Name)
python -I (Join-Path $here 'channel.py') $Release $Signature (Join-Path $chan 'stable.json')
if ($LASTEXITCODE -ne 0) { Fail 'channel.py failed' }
Copy-Item (Join-Path $chan 'stable.json') (Join-Path $chan 'beta.json')
$listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
$listener.Start(); $port = $listener.LocalEndpoint.Port; $listener.Stop()
$server = Start-Process -PassThru -WindowStyle Hidden python -ArgumentList @('-m', 'http.server', "$port", '--bind', '127.0.0.1', '--directory', $srv)
Start-Sleep -Seconds 2

try {
  $env:MADAR_UPDATE_BASE = "http://127.0.0.1:$port"
  if ($TestKeyHex) { $env:MADAR_UPDATE_TEST_PUBKEY = $TestKeyHex } else { Remove-Item Env:MADAR_UPDATE_TEST_PUBKEY -ErrorAction SilentlyContinue }

  # The old build's own update code: check, verify, download, stage, hand off.
  $selftest = @('--madar-update-selftest')
  if ($Mode -eq 'restart') { $selftest += '--restart' }
  $code = Run-Exe (Join-Path $install $Exe) $selftest
  if ($code -ne 0) { Fail "the old build's selftest exited $code (3 nothing to install, 4 not staged, 5 helper not started, 6 core did not start)" }

  # The helper's result.
  $resultFile = Join-Path $root 'last-result.json'
  $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
  while (-not (Test-Path $resultFile)) {
    if ((Get-Date) -gt $deadline) { Fail "no helper result after $TimeoutSeconds s" }
    Start-Sleep -Seconds 1
  }
  Start-Sleep -Seconds 1
  $result = Get-Content $resultFile -Raw | ConvertFrom-Json
  Write-Host "helper result: $($result.result) $($result.detail)"
  Show-Log
  if ($result.result -ne $Expect) { Fail "expected $Expect, the helper said $($result.result): $($result.detail)" }

  $installed = Exe-Version (Join-Path $install $Exe)
  if ($Expect -eq 'updated') {
    if ($installed -ne $newVersion) { Fail "Desktop\Madar holds $installed, not the new $newVersion" }
    $prev = Join-Path $root "previous\$Exe"
    if (-not (Test-Path $prev)) { Fail 'the old build was not kept as previous' }
    if ((Exe-Version $prev) -ne $oldVersion) { Fail "previous holds $(Exe-Version $prev), not $oldVersion" }
    foreach ($f in @('madar-updater.exe', 'flutter_windows.dll')) {
      if (-not (Test-Path (Join-Path $install $f))) { Fail "$f is missing from the new install" }
    }
    $boot = (Get-Content (Join-Path $root 'boot-ok') -Raw).Trim()
    if ($boot -ne $ExpectVersion) { Fail "boot marker says $boot, expected $ExpectVersion" }
    Stop-App
    # The exe at the same path starts again and writes its marker.
    Remove-Item (Join-Path $root 'boot-ok') -Force
    $code = Run-Exe (Join-Path $install $Exe) @('--madar-verify-boot') 120
    if ($code -ne 0) { Fail "the updated exe exited $code on a fresh start" }
    $boot = (Get-Content (Join-Path $root 'boot-ok') -Raw).Trim()
    if ($boot -ne $ExpectVersion) { Fail "after a fresh start the marker says $boot" }
  } else {
    if ($installed -ne $oldVersion) { Fail "Desktop\Madar holds $installed after a revert, not the old $oldVersion" }
    if (-not (Test-Path (Join-Path $root 'failed'))) { Fail 'the failed build was not set aside' }
    if (-not (Test-Path (Join-Path $root "bad-$ExpectVersion"))) { Fail "bad-$ExpectVersion marker missing" }
    $code = Run-Exe (Join-Path $install $Exe) @('--madar-verify-boot') 120
    if ($code -ne 0) { Fail "the restored exe exited $code" }
  }
  Write-Host "OK: $Expect ($Mode) $oldVersion -> $installed"
} finally {
  Stop-App
  if ($server -and -not $server.HasExited) { Stop-Process -Id $server.Id -Force -ErrorAction SilentlyContinue }
  Remove-Item Env:MADAR_UPDATE_BASE -ErrorAction SilentlyContinue
  Remove-Item Env:MADAR_UPDATE_TEST_PUBKEY -ErrorAction SilentlyContinue
}
