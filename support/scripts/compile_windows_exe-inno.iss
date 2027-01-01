; Modified by Neulinc
; The Kutuma installer. Build it with support/scripts/kutuma_installer.ps1, which also collects the files it packs.
; The script is not signed: Windows SmartScreen warns about the installer until it is.

#ifndef PayloadDir
  #define PayloadDir "..\..\app\build\installer\payload"
#endif
#ifndef ResultDir
  #define ResultDir "..\..\app\build\installer\result"
#endif

; The name, version and ID can be set on the ISCC command line, for a test installation next to the real one.
#ifndef MyAppName
#define MyAppName "Kutuma"
#endif
#ifndef MyAppVersion
#define MyAppVersion "0.3.0"
#endif
#define MyAppPublisher "Neulinc LLC"
#define MyAppURL "https://neulinc.com/kutuma"
#define MyAppExeName "kutuma.exe"
#ifndef MyAppId
#define MyAppId "{{2F4B9AB7-37F7-4C43-AF6F-A4A0581E6183}"
#endif

[Setup]
; NOTE: AppId identifies the application, so that an update replaces the installed version. Never change it,
; and never use LocalSend's: both must be installable next to each other.
AppId={#MyAppId}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}
AppUpdatesURL={#MyAppURL}
AppCopyright=Copyright (C) 2026 {#MyAppPublisher}
VersionInfoVersion={#MyAppVersion}
DefaultDirName={autopf}\{#MyAppName}
DisableProgramGroupPage=yes
PrivilegesRequiredOverridesAllowed=dialog
; Flutter needs Windows 10 or later.
MinVersion=10.0
OutputDir={#ResultDir}
OutputBaseFilename=Kutuma-{#MyAppVersion}-windows-x86-64-setup
SetupIconFile=..\..\app\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
LicenseFile=..\..\LICENSE
Compression=lzma
SolidCompression=yes
WizardStyle=modern
ArchitecturesInstallIn64BitMode=x64compatible
ArchitecturesAllowed=x64compatible

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#PayloadDir}\{#MyAppExeName}"; DestDir: "{app}"; Flags: ignoreversion
; Includes the Visual C++ runtime, so that the app starts on a PC without it.
Source: "{#PayloadDir}\*.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#PayloadDir}\data\*"; DestDir: "{app}\data"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#PayloadDir}\LICENSE.txt"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#PayloadDir}\NOTICE.txt"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#PayloadDir}\THIRD-PARTY-RUST-LICENSES.txt"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}";
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(MyAppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent

; An update started from the app runs silently, which skips the entry above. It passes /RELAUNCH to get the app back.
Filename: "{app}\{#MyAppExeName}"; Flags: nowait runasoriginaluser; Check: RelaunchRequested

[UninstallRun]
; [UninstallRun] runs before any file is removed. Kutuma may still be running (e.g. hidden in the tray after autostart),
; which would keep its exe and DLLs in use. Terminate the instances started from this installation, also those of other users.
Filename: "powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -Command ""$exe = Join-Path $PWD.Path '{#MyAppExeName}'; Get-Process kutuma -ErrorAction SilentlyContinue | Where-Object Path -eq $exe | ForEach-Object {{ $_.Kill(); $_.WaitForExit(10000) }"""; WorkingDir: {app}; Flags: runhidden waituntilterminated; RunOnceId: "CloseApp"
; The app itself, not this installer, creates the "Send to" shortcut on its first start (context_menu_helper.dart). Remove it if it
; starts this installation. This runs in 64-bit PowerShell because a 32-bit process, like the uninstaller, reads a shortcut
; into C:\Program Files as C:\Program Files (x86).
Filename: "powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -Command ""$exe = Join-Path $PWD.Path '{#MyAppExeName}'; $lnk = Join-Path ([Environment]::GetFolderPath('SendTo')) '{#MyAppName}.lnk'; if ((Test-Path -LiteralPath $lnk) -and (New-Object -ComObject WScript.Shell).CreateShortcut($lnk).TargetPath -eq $exe) {{ Remove-Item -LiteralPath $lnk }"""; WorkingDir: {app}; Flags: runhidden waituntilterminated; RunOnceId: "RemoveSendToShortcut"
; Windows adds firewall rules for the exe when the user allows access on the first start. Removing them requires admin rights.
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=all program=""{app}\{#MyAppExeName}"""; Flags: runhidden waituntilterminated; Check: IsAdminInstallMode; RunOnceId: "DeleteFirewallRules"

[Code]
const
  RunKey = 'Software\Microsoft\Windows\CurrentVersion\Run';
  RunValue = 'Kutuma';

function RelaunchRequested: Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 1 to ParamCount do
    if CompareText(ParamStr(I), '/RELAUNCH') = 0 then
      Result := True;
end;

function IsAppExe(Path: String): Boolean;
begin
  Result := CompareText(Path, ExpandConstant('{app}\{#MyAppExeName}')) = 0;
end;

// The exe of a command line like "C:\Program Files\Kutuma\kutuma.exe" --hidden
function CommandExe(Command: String): String;
var
  P: Integer;
begin
  Result := Trim(Command);
  if (Length(Result) > 0) and (Result[1] = '"') then
  begin
    Delete(Result, 1, 1);
    P := Pos('"', Result);
    if P > 0 then
      Result := Copy(Result, 1, P - 1);
  end;
end;

// The app itself, not this installer, adds the autostart value (autostart_helper.dart). Remove it if it starts this
// installation, so that it doesn't start a missing exe at every sign-in. It belongs to the user running the uninstaller.
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  Value: String;
begin
  if (CurUninstallStep = usPostUninstall) and RegQueryStringValue(HKCU, RunKey, RunValue, Value) and IsAppExe(CommandExe(Value)) then
    RegDeleteValue(HKCU, RunKey, RunValue);
end;
