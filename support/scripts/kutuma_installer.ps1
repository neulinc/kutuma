# Added by Neulinc
# Builds the Kutuma installer: the release app, the Visual C++ runtime, the licenses, then Inno Setup 6.
#
#   powershell -ExecutionPolicy Bypass -File support\scripts\kutuma_installer.ps1
#
# The result is in app\build\installer\result. Nothing is signed or uploaded.
# The parameters are only for test builds (an update test against a local server). Releases pass none.
param([string[]]$FlutterArgs = @(), [string[]]$IsccArgs = @())

$ErrorActionPreference = 'Stop'

$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$release = Join-Path $root 'app\build\windows\x64\runner\Release'
$payload = Join-Path $root 'app\build\installer\payload'

$iscc = @(
    (Get-Command iscc -ErrorAction SilentlyContinue).Source,
    "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
    "$env:ProgramFiles\Inno Setup 6\ISCC.exe",
    "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe"
) | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
if (-not $iscc) { throw 'Inno Setup 6 (ISCC.exe) was not found.' }

# The runtime must be at least as new as the compiler, so take it from the Visual Studio that builds the app.
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$vs = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (-not $vs) { throw 'Visual Studio with the C++ tools was not found.' }
$crt = Get-ChildItem "$vs\VC\Redist\MSVC\*\x64\Microsoft.VC*.CRT" -Directory |
    Sort-Object { [version]$_.Parent.Parent.Name } | Select-Object -Last 1
if (-not $crt) { throw 'The Visual C++ redistributable files were not found.' }

& (Join-Path $PSScriptRoot 'kutuma_build_windows.ps1') -Release -FlutterArgs $FlutterArgs
if ($LASTEXITCODE -ne 0) { throw 'The app did not build.' }

if (Test-Path $payload) { Remove-Item $payload -Recurse -Force }
New-Item -ItemType Directory -Force $payload | Out-Null
Copy-Item "$release\kutuma.exe", "$release\*.dll" $payload
Copy-Item "$release\data" $payload -Recurse
foreach ($dll in 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll') {
    Copy-Item (Join-Path $crt.FullName $dll) $payload
}
Copy-Item (Join-Path $root 'LICENSE') (Join-Path $payload 'LICENSE.txt')
Copy-Item (Join-Path $root 'NOTICE') (Join-Path $payload 'NOTICE.txt')

$env:Path = "$env:Path;$([Environment]::GetEnvironmentVariable('Path', 'User'))"
Push-Location $root
try {
    $ErrorActionPreference = 'Continue'
    & fvm dart (Join-Path $PSScriptRoot 'kutuma_rust_licenses.dart') (Join-Path $payload 'THIRD-PARTY-RUST-LICENSES.txt')
    if ($LASTEXITCODE -ne 0) { throw 'The Rust licenses could not be collected.' }
} finally {
    Pop-Location
}

& $iscc @IsccArgs (Join-Path $PSScriptRoot 'compile_windows_exe-inno.iss')
exit $LASTEXITCODE
