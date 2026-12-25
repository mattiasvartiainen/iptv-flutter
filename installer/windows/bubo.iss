#define AppName "Bubo IPTV Player"
#define AppGuid "{AC67B8DB-13AF-4D0A-9865-81C7D3B4D9A2}"
#define AppIdValue "{" + AppGuid
#ifndef AppVersion
  #define AppVersion "0.0.1"
#endif
#ifndef AppArchitecture
  #define AppArchitecture "x64"
#endif
#if AppArchitecture == "arm64"
  #define SetupArchitecture "arm64"
#elif AppArchitecture == "x64"
  #define SetupArchitecture "x64compatible"
#else
  #error AppArchitecture must be x64 or arm64
#endif
#define AppPublisher "Smulsoft"
#define AppExeName "bubo_iptv.exe"
#define ReleaseDir "..\..\build\windows\" + AppArchitecture + "\runner\Release"

[Setup]
AppId={#AppIdValue}
AppName={#AppName}
AppVersion={#AppVersion}
VersionInfoVersion={#AppVersion}
VersionInfoCompany={#AppPublisher}
VersionInfoCopyright=Copyright (C) 2026 {#AppPublisher}
AppPublisher={#AppPublisher}
DefaultDirName={localappdata}\Programs\{#AppName}
DefaultGroupName={#AppName}
OutputDir=..\..\artifacts
OutputBaseFilename=BuboIPTVPlayer-{#AppVersion}-{#AppArchitecture}
Compression=lzma2
SolidCompression=yes
PrivilegesRequired=lowest
ArchitecturesAllowed={#SetupArchitecture}
ArchitecturesInstallIn64BitMode={#SetupArchitecture}
UninstallDisplayIcon={app}\{#AppExeName}

[Files]
Source: "..\..\LICENSE"; DestDir: "{app}"; DestName: "Bubo-LICENSE.txt"; Flags: ignoreversion
Source: "{#ReleaseDir}\{#AppExeName}"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#ReleaseDir}\*.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#ReleaseDir}\native_assets.json"; DestDir: "{app}"; Flags: ignoreversion skipifsourcedoesntexist
Source: "{#ReleaseDir}\vk_swiftshader_icd.json"; DestDir: "{app}"; Flags: ignoreversion skipifsourcedoesntexist
Source: "{#ReleaseDir}\*LICENSE*"; DestDir: "{app}"; Flags: ignoreversion skipifsourcedoesntexist
Source: "{#ReleaseDir}\data\*"; DestDir: "{app}\data"; Flags: ignoreversion recursesubdirs createallsubdirs

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExeName}"; WorkingDir: "{app}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExeName}"; WorkingDir: "{app}"; Tasks: desktopicon

[Code]
function InitializeSetup(): Boolean;
var
  Uninstaller: String;
  ErrorCode: Integer;
begin
  Result := True;
  if WizardSilent then
    Exit;
  if not RegQueryStringValue(HKCU64,
    'Software\Microsoft\Windows\CurrentVersion\Uninstall\{#AppGuid}_is1',
    'UninstallString', Uninstaller) then
    Exit;
  Uninstaller := RemoveQuotes(Uninstaller);
  if not FileExists(Uninstaller) then
    Exit;

  Result := False;
  case TaskDialogMsgBox('{#AppName} is already installed',
    'Choose whether to install again or uninstall. Uninstalling keeps your saved app data.',
    mbConfirmation, MB_YESNOCANCEL, ['Install again', 'Uninstall'], 0) of
    IDYES: Result := True;
    IDNO:
      if not Exec(Uninstaller, '', ExtractFileDir(Uninstaller), SW_SHOWNORMAL,
        ewNoWait, ErrorCode) then
        MsgBox('Could not start the uninstaller. ' + SysErrorMessage(ErrorCode),
          mbError, MB_OK);
  end;
end;
