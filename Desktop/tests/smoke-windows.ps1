# Run on a disposable windows-2022 runner.
$ErrorActionPreference = 'Stop'
$null = [scriptblock]::Create((Get-Content .\install.ps1 -Raw))
$root = Resolve-Path '.build\desktop-artifact'
$asset = 'Catpture-windows-x64-setup.exe'
$installer = Join-Path $root $asset
$version = (Get-Content (Join-Path $root 'version.txt') -Raw).Trim()
$expected = (Get-FileHash $installer -Algorithm SHA256).Hash.ToLowerInvariant()
if (-not ((Get-Content (Join-Path $root 'SHA256SUMS')) -ccontains "$expected  $asset")) {
    throw 'Windows installer checksum mismatch.'
}
function Invoke-CatptureTest([string]$File, [string]$Arguments) {
    $proc = Start-Process -FilePath $File -ArgumentList $Arguments -PassThru
    if (-not $proc.WaitForExit(60000)) { $proc.Kill(); throw "Timed out running $File" }
    if ($proc.ExitCode -ne 0) { throw "$File exited with $($proc.ExitCode)" }
}

$dir = Join-Path $env:LOCALAPPDATA 'Programs\Catpture'
$binary = Join-Path $dir 'Catpture.exe'
$registry = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Catpture'
if ((Test-Path $dir) -or (Test-Path $registry)) { throw 'Expected a clean Windows runner.' }
foreach ($step in 'Install','Update') {
    Invoke-CatptureTest $installer '/S'
    if ((Get-ItemProperty $registry).DisplayVersion -ne $version) { throw 'Unexpected installer version.' }
    if ((Get-Item $binary).VersionInfo.ProductVersion -ne $version) { throw 'Unexpected app version.' }
    Invoke-CatptureTest $binary '--self-test'
    Write-Output "$step and rendering passed for $version."
}
$process = Start-Process $binary -PassThru
try {
    for ($i = 0; $i -lt 100; $i++) {
        $process.Refresh()
        if ($process.HasExited) { throw 'Application exited during startup.' }
        if ($process.MainWindowTitle -eq 'Catpture Settings') { break }
        Start-Sleep -Milliseconds 150
    }
    if ($process.MainWindowTitle -ne 'Catpture Settings') { throw 'Settings did not open.' }
} finally {
    if (-not $process.HasExited) { $process.Kill(); $process.WaitForExit() }
}
Invoke-CatptureTest (Join-Path $dir 'Uninstall.exe') "/S _?=$dir"
if ((Test-Path $registry) -or (Test-Path $binary)) { throw 'Uninstall failed.' }
Write-Output 'Verified Windows startup and uninstall.'
