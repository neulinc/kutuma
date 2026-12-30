# Modified by Neulinc
# Builds the Windows installer. See neusend_installer.ps1.
& (Join-Path $PSScriptRoot 'neusend_installer.ps1')
exit $LASTEXITCODE
