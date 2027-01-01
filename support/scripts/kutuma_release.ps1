# Added by Neulinc
# Builds the installer of the version in app\pubspec.yaml, signs it with the update key and puts both files
# on a DRAFT GitHub release. It never publishes; do that on GitHub after testing.
#
#   powershell -ExecutionPolicy Bypass -File support\scripts\kutuma_release.ps1
#
# Before running: set the new version in app\pubspec.yaml and in compile_windows_exe-inno.iss, write
# support\release-notes\<version>.md from TEMPLATE.md there ({sha256} in it is replaced), commit and push.
#
# The update key is an Ed25519 private key outside of the repository. The app only installs updates
# that carry a signature of this key, so without it no installed copy can be updated.
param([string]$KeyFile = (Join-Path $env:USERPROFILE '.kutuma\update-signing-key.pem'))

$ErrorActionPreference = 'Stop'
$repo = 'neulinc/kutuma'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path

# Runs a program and stops if it fails. Its error output is not turned into a PowerShell error.
function Invoke-Tool([string]$Exe, [string[]]$Arguments) {
    $ErrorActionPreference = 'Continue'
    $output = & $Exe @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Exe $($Arguments -join ' ') failed with exit code $LASTEXITCODE" }
    return $output
}

$version = [regex]::Match((Get-Content (Join-Path $root 'app\pubspec.yaml') -Raw), '(?m)^version:\s*(\d+\.\d+\.\d+)').Groups[1].Value
if (-not $version) { throw 'No version in app\pubspec.yaml.' }
$iss = Get-Content (Join-Path $PSScriptRoot 'compile_windows_exe-inno.iss') -Raw
if ($iss -notmatch "(?m)^#define MyAppVersion `"$([regex]::Escape($version))`"") {
    throw "compile_windows_exe-inno.iss does not have version $version."
}
$notesFile = Join-Path $root "support\release-notes\$version.md"
if (-not (Test-Path $notesFile)) { throw "Missing $notesFile" }
if (-not (Test-Path $KeyFile)) { throw "The update key is missing: $KeyFile. Restore it from your backup." }

$openssl = @("$env:ProgramFiles\Git\mingw64\bin\openssl.exe", "$env:ProgramFiles\Git\usr\bin\openssl.exe") |
    Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $openssl) { throw 'openssl.exe of Git for Windows was not found.' }

# The release must be built from exactly what is on GitHub.
Push-Location $root
try {
    $changes = Invoke-Tool git @('status', '--porcelain') | Where-Object { $_ -ne '?? prompts/' }
    if ($changes) { throw "Commit or remove these first:`n$($changes -join "`n")" }
    $commit = Invoke-Tool git @('rev-parse', 'HEAD')
    if (-not (Invoke-Tool git @('branch', '-r', '--contains', $commit))) { throw 'Push this commit first.' }
} finally {
    Pop-Location
}

$tag = "v$version"
$releases = Invoke-Tool gh @('release', 'list', '-R', $repo, '--limit', '100', '--json', 'tagName,isDraft') | ConvertFrom-Json
$existing = $releases | Where-Object { $_.tagName -eq $tag }
if ($existing -and -not $existing.isDraft) { throw "$tag is already published. Set a new version." }

& (Join-Path $PSScriptRoot 'kutuma_installer.ps1')
if ($LASTEXITCODE -ne 0) { throw 'The installer was not built.' }

$name = "Kutuma-$version-windows-x86-64-setup.exe"
$installer = Join-Path $root "app\build\installer\result\$name"
$signature = "$installer.sig"
$hash = (Get-FileHash $installer -Algorithm SHA256).Hash.ToLowerInvariant()
$size = (Get-Item $installer).Length

# The same text as UpdateRelease.signedMessage in app\lib\kutuma\update\update_backend.dart.
$work = Join-Path $root 'app\build\installer\signing'
New-Item -ItemType Directory -Force $work | Out-Null
$message = Join-Path $work 'message'
[IO.File]::WriteAllText($message, "kutuma-update-v1`n$name`n$size`n$hash`n")
Invoke-Tool $openssl @('pkeyutl', '-sign', '-inkey', $KeyFile, '-rawin', '-in', $message, '-out', $signature) | Out-Null

# A release signed with another key could not be installed by any copy of the app.
$config = Get-Content (Join-Path $root 'app\lib\kutuma\update\update_config.dart') -Raw
$publicKey = [regex]::Match($config, "const _releaseKey = '([A-Za-z0-9+/=]+)';").Groups[1].Value
if (-not $publicKey) { throw 'No public key in update_config.dart.' }
$publicKeyFile = Join-Path $work 'public.pem'
[IO.File]::WriteAllText($publicKeyFile, "-----BEGIN PUBLIC KEY-----`n$publicKey`n-----END PUBLIC KEY-----`n")
Invoke-Tool $openssl @('pkeyutl', '-verify', '-pubin', '-inkey', $publicKeyFile, '-rawin', '-in', $message, '-sigfile', $signature) | Out-Null

$notes = Join-Path $work 'notes.md'
$body = [IO.File]::ReadAllText($notesFile).Replace('{sha256}', $hash)
[IO.File]::WriteAllText($notes, $body)

if ($existing) {
    Invoke-Tool gh @('release', 'upload', $tag, $installer, $signature, '--clobber', '-R', $repo) | Out-Null
    Invoke-Tool gh @('release', 'edit', $tag, '-R', $repo, '--draft=true', '--title', "Kutuma $version", '--notes-file', $notes,
        '--target', $commit) | Out-Null
} else {
    Invoke-Tool gh @('release', 'create', $tag, $installer, $signature, '-R', $repo, '--draft', '--title', "Kutuma $version",
        '--notes-file', $notes, '--target', $commit) | Out-Null
}

$release = Invoke-Tool gh @('release', 'view', $tag, '-R', $repo, '--json', 'isDraft,url,assets') | ConvertFrom-Json
$uploaded = $release.assets | Where-Object { $_.name -eq $name }
if ($uploaded.digest -ne "sha256:$hash" -or -not ($release.assets | Where-Object { $_.name -eq "$name.sig" })) {
    throw 'The files on the release are not the ones that were built.'
}

Write-Host ""
Write-Host "Draft release: $($release.url)"
Write-Host "Installer:     $installer"
Write-Host "SHA-256:       $hash"
Write-Host "Commit:        $commit"
Write-Host "Not published."
