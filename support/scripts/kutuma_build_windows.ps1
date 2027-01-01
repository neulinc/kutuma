# Added by Neulinc
# Builds the Kutuma Windows app. Use this instead of `fvm flutter build windows`.
#
#   powershell -ExecutionPolicy Bypass -File support\scripts\kutuma_build_windows.ps1            # debug
#   powershell -ExecutionPolicy Bypass -File support\scripts\kutuma_build_windows.ps1 -Release
#
# Why: Flutter records each build output by its full path and, when the build configuration changes,
# deletes the previous outputs that are not in the new list. It compares the paths as case-sensitive text,
# so after a build from C:\ a build from c:\ deletes files it needs, such as the C++ client wrapper.
# This script always builds from the path as it is spelled on disk, with an upper case drive letter.
param([switch]$Release, [string[]]$FlutterArgs = @())

$ErrorActionPreference = 'Stop'

function Get-DiskSpelling([string]$Path) {
    $directory = New-Object IO.DirectoryInfo ([IO.Path]::GetFullPath($Path))
    if (-not $directory.Parent) {
        return $directory.FullName.ToUpperInvariant()
    }
    $parent = Get-DiskSpelling $directory.Parent.FullName
    $name = (New-Object IO.DirectoryInfo $parent).GetDirectories($directory.Name)[0].Name
    return Join-Path $parent $name
}

$app = Get-DiskSpelling (Join-Path $PSScriptRoot '..\..\app')

# fvm may be on the user's PATH without being on the PATH of this process yet.
$env:Path = "$env:Path;$([Environment]::GetEnvironmentVariable('Path', 'User'))"
if (-not (Get-Command fvm -ErrorAction SilentlyContinue)) {
    throw 'fvm was not found on the PATH.'
}

$mode = '--debug'
if ($Release) { $mode = '--release' }

# Leave the folder first: changing to the current folder may keep its old spelling.
Push-Location ([IO.Path]::GetPathRoot($app))
try {
    Set-Location $app
    [Environment]::CurrentDirectory = $app
    Write-Host "Building in $app ($mode)"
    $ErrorActionPreference = 'Continue'
    & fvm flutter build windows $mode @FlutterArgs
    $code = $LASTEXITCODE
} finally {
    Pop-Location
}
exit $code
