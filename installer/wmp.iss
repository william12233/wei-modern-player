; WMP Windows installer (Inno Setup).
; Same AppId for every version/channel -> setup exe upgrades in place,
; which is what makes in-app overlay updates work on Windows.
; Settings live in AppData and are never touched by the installer.
; Version is injected by CI: ISCC /DMyAppVersion=x.y.z installer\wmp.iss

#ifndef MyAppVersion
  #define MyAppVersion "0.1.0"
#endif

#define MyAppName "WMP"
#define MyAppExeName "wei_modern_player.exe"
#define BuildDir "..\build\windows\x64\runner\Release"

[Setup]
AppId={{8E4A2B6C-9D31-4F7A-B5C2-1A6E3D90F411}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher=Wei
DefaultDirName={autopf}\WMP
DefaultGroupName=WMP
DisableProgramGroupPage=yes
OutputDir=..\dist
OutputBaseFilename=WMP-{#MyAppVersion}-setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
; Close the running app before upgrading, restart it afterwards.
CloseApplications=yes
RestartApplications=yes
ChangesAssociations=yes

[Languages]
Name: "chinesetraditional"; MessagesFile: "ChineseTraditional.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "建立桌面捷徑"; GroupDescription: "捷徑："

[Files]
Source: "{#BuildDir}\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs ignoreversion

[Icons]
Name: "{group}\WMP"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\WMP"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Registry]
Root: HKA; Subkey: "Software\Classes\WMP.Video"; ValueType: string; ValueData: "WMP 影片"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.Video\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\.mp4\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mkv\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.avi\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mov\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.webm\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.wmv\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.ts\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "啟動 WMP"; Flags: nowait postinstall skipifsilent
