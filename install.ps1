# Download a pinned release, verify its installer and open the per-user wizard.
$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') { throw 'Use install.sh on Linux or macOS.' }
$arch = $env:PROCESSOR_ARCHITEW6432
if (-not $arch) { $arch = $env:PROCESSOR_ARCHITECTURE }
if ($arch -ne 'AMD64') { throw 'This installer requires x64 Windows.' }
if (Get-Process -Name Catpture -ErrorAction SilentlyContinue) { throw 'Quit Catpture before updating.' }

$base = 'https://github.com/smolijar/catpture/releases'
$name = 'Catpture-windows-x64-setup.exe'
$options = @('--disable','--fail','--silent','--show-error','--location','--proto','=https',
             '--proto-redir','=https','--connect-timeout','15','--max-time','300','--retry','2')
$resolved = curl.exe @options --head --output NUL --write-out '%{url_effective}' "$base/latest"
if ($LASTEXITCODE -ne 0) { throw 'Could not find a release.' }
$match = [regex]::Match($resolved, ('\A' + [regex]::Escape($base) + '/tag/(v[0-9]+\.[0-9]+\.[0-9]+)\z'))
if (-not $match.Success) { throw 'Unexpected release URL.' }
$tag = $match.Groups[1].Value
$dir = Join-Path ([IO.Path]::GetTempPath()) "CatptureInstall-$([guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory -Path $dir | Out-Null
try {
    foreach ($asset in @('SHA256SUMS',$name)) {
        curl.exe @options --output (Join-Path $dir $asset) "$base/download/$tag/$asset"
        if ($LASTEXITCODE -ne 0) { throw "Cannot download $asset for $tag." }
    }
    $installer = Join-Path $dir $name
    $pattern = '^([0-9a-f]{64})  ' + [regex]::Escape($name) + '$'
    $entries = @(Select-String -LiteralPath (Join-Path $dir 'SHA256SUMS') -Pattern $pattern -CaseSensitive)
    if ($entries.Count -ne 1 -or
        (Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash -ne $entries[0].Matches[0].Groups[1].Value) {
        throw 'Invalid checksum. Nothing was installed.'
    }
    $setup = Start-Process -FilePath $installer -Wait -PassThru
    if ($setup.ExitCode -ne 0) { throw "Setup exited with code $($setup.ExitCode)." }
} finally {
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
}
