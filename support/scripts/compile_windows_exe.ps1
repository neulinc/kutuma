# Modified by Neulinc
# Builds the Windows installer. See kutuma_installer.ps1.
& (Join-Path $PSScriptRoot 'kutuma_installer.ps1')
exit $LASTEXITCODE
