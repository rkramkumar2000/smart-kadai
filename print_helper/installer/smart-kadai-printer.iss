; Smart Kadai Printer: one-click installer for the shop PC.
; Build: iscc /DAppVersion=1.0.0 installer\smart-kadai-printer.iss
; (expects build\SmartKadaiPrinter.exe)

#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif

[Setup]
AppId={{6B0E7C1E-5A2B-4C55-9C51-5E4D1B7A8687}
AppName=Smart Kadai Printer
AppVersion={#AppVersion}
AppPublisher=Smart Kadai
DefaultDirName={autopf}\Smart Kadai Printer
DefaultGroupName=Smart Kadai
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableReadyPage=yes
PrivilegesRequired=admin
OutputDir=..\build
OutputBaseFilename=SmartKadaiPrinter-Setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayName=Smart Kadai Printer
CloseApplications=force

[Files]
Source: "..\build\SmartKadaiPrinter.exe"; DestDir: "{app}"; Flags: ignoreversion

[Dirs]
; Shared settings, writable by every Windows user of the PC.
Name: "{commonappdata}\SmartKadaiPrinter"; Permissions: users-modify

[Icons]
Name: "{autodesktop}\Smart Kadai Printer"; Filename: "{app}\SmartKadaiPrinter.exe"
Name: "{group}\Smart Kadai Printer"; Filename: "{app}\SmartKadaiPrinter.exe"

[Registry]
; Starts quietly every time Windows starts, for every user.
Root: HKLM; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "SmartKadaiPrinter"; ValueData: """{app}\SmartKadaiPrinter.exe"" --background"; Flags: uninsdeletevalue

[Run]
; Let the phones on the shop Wi-Fi reach the helper.
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=""Smart Kadai Printer"""; Flags: runhidden
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall add rule name=""Smart Kadai Printer"" dir=in action=allow protocol=TCP localport=8687 profile=any program=""{app}\SmartKadaiPrinter.exe"" enable=yes"; Flags: runhidden
Filename: "{app}\SmartKadaiPrinter.exe"; Description: "Start Smart Kadai Printer"; Flags: nowait postinstall runasoriginaluser

[UninstallRun]
Filename: "{sys}\taskkill.exe"; Parameters: "/F /IM SmartKadaiPrinter.exe"; Flags: runhidden; RunOnceId: "StopPrinter"
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=""Smart Kadai Printer"""; Flags: runhidden; RunOnceId: "RemoveFirewall"

[Code]
procedure CurStepChanged(CurStep: TSetupStep);
var
  Code: Integer;
begin
  // Stop an older copy before its file is replaced.
  if CurStep = ssInstall then
    Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /IM SmartKadaiPrinter.exe', '', SW_HIDE, ewWaitUntilTerminated, Code);
end;
