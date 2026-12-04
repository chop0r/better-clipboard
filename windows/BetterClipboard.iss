#ifndef AppVersion
  #error AppVersion must be supplied by build-installer.ps1
#endif

#ifndef AppFileVersion
  #define AppFileVersion "0.4.0.0"
#endif

#ifndef InstallerAppId
  #define InstallerAppId "chopor.BetterClipboard"
#endif
#ifndef InstallerAppName
  #define InstallerAppName "Better Clipboard"
#endif

[Setup]
AppId={#InstallerAppId}
AppName={#InstallerAppName}
AppVersion={#AppVersion}
VersionInfoVersion={#AppFileVersion}
VersionInfoProductTextVersion={#AppVersion}
AppPublisher=chop0r
DefaultDirName={localappdata}\Programs\{#InstallerAppName}
DefaultGroupName={#InstallerAppName}
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
MinVersion=10.0.17763
DisableProgramGroupPage=yes
UninstallDisplayIcon={app}\BetterClipboard.exe
AppMutex=Local\BetterClipboard.Windows
CloseApplications=yes
RestartApplications=no
UsePreviousTasks=no
OutputBaseFilename=Better-Clipboard-{#AppVersion}-Windows-Setup
SetupIconFile=AppIcon.ico
WizardStyle=modern
Compression=lzma2
SolidCompression=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"

[CustomMessages]
english.InstallScreenshot=Install Better Screenshot
russian.InstallScreenshot=Установить Better Screenshot

[Tasks]
Name: "screenshot"; Description: "{cm:InstallScreenshot}"; Flags: unchecked
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "dist\BetterScreenshot.exe"; DestDir: "{localappdata}\Programs\Better Screenshot"; Tasks: screenshot; Flags: onlyifdoesntexist uninsneveruninstall
Source: "..\LICENSE"; DestDir: "{localappdata}\Programs\Better Screenshot"; DestName: "BetterScreenshot-MIT.txt"; Tasks: screenshot; Flags: onlyifdoesntexist uninsneveruninstall
Source: "dist\BetterClipboard.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "dist\BetterClipboardLink.exe"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{userprograms}\Better Screenshot (Better Tools)"; Filename: "{localappdata}\Programs\Better Screenshot\BetterScreenshot.exe"; Tasks: screenshot; Flags: uninsneveruninstall
Name: "{group}\{#InstallerAppName}"; Filename: "{app}\BetterClipboard.exe"; WorkingDir: "{app}"
Name: "{autodesktop}\{#InstallerAppName}"; Filename: "{app}\BetterClipboard.exe"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\BetterClipboard.exe"; Description: "{cm:LaunchProgram,Better Clipboard}"; Flags: postinstall skipifsilent runasoriginaluser unchecked

[Code]
procedure CurUninstallStepChanged(Step: TUninstallStep);
var
  Startup: String;
  InstalledExe: String;
begin
  if Step <> usPostUninstall then
    Exit;
  InstalledExe := ExpandConstant('{app}\BetterClipboard.exe');
  if RegQueryStringValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run',
    'Better Clipboard', Startup) then
  begin
    if (CompareText(Startup, InstalledExe) = 0) or
      (CompareText(Startup, '"' + InstalledExe + '"') = 0) then
      RegDeleteValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run', 'Better Clipboard');
  end;
end;
