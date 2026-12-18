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
; ProgIds + OpenWithProgids + Capabilities: Windows Settings >
; Default apps offers WMP for every extension below. Same keys the
; portable build writes to HKCU from Settings (lib/open_request.dart
; windowsAssociationRegCommands); a unit test keeps the lists in sync.
Root: HKA; Subkey: "Software\Classes\WMP.Video"; ValueType: string; ValueData: "WMP 影片"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.Video\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.Video\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.Audio"; ValueType: string; ValueData: "WMP 音訊"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.Audio\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.Audio\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities"; ValueType: string; ValueName: "ApplicationName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities"; ValueType: string; ValueName: "ApplicationDescription"; ValueData: "Wei Modern Player 影音播放器"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\RegisteredApplications"; ValueType: string; ValueName: "WMP"; ValueData: "Software\WMP\Capabilities"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mp4\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mp4"; ValueData: "WMP.Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mkv\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mkv"; ValueData: "WMP.Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.avi\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".avi"; ValueData: "WMP.Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mov\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mov"; ValueData: "WMP.Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.webm\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".webm"; ValueData: "WMP.Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.ts\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".ts"; ValueData: "WMP.Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.m2ts\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".m2ts"; ValueData: "WMP.Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mts\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mts"; ValueData: "WMP.Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.wmv\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".wmv"; ValueData: "WMP.Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.flv\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".flv"; ValueData: "WMP.Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mpg\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mpg"; ValueData: "WMP.Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mpeg\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mpeg"; ValueData: "WMP.Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.m4v\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".m4v"; ValueData: "WMP.Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.3gp\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".3gp"; ValueData: "WMP.Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.3g2\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".3g2"; ValueData: "WMP.Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.rmvb\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".rmvb"; ValueData: "WMP.Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.rm\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".rm"; ValueData: "WMP.Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.vob\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".vob"; ValueData: "WMP.Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.ogv\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".ogv"; ValueData: "WMP.Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.f4v\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".f4v"; ValueData: "WMP.Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.asf\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".asf"; ValueData: "WMP.Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.divx\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".divx"; ValueData: "WMP.Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.m2v\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".m2v"; ValueData: "WMP.Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mp2\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mp2"; ValueData: "WMP.Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mpv\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mpv"; ValueData: "WMP.Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.qt\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".qt"; ValueData: "WMP.Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.amv\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".amv"; ValueData: "WMP.Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mxf\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mxf"; ValueData: "WMP.Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mp3\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mp3"; ValueData: "WMP.Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.flac\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".flac"; ValueData: "WMP.Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.wav\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".wav"; ValueData: "WMP.Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.aac\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".aac"; ValueData: "WMP.Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.ogg\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".ogg"; ValueData: "WMP.Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.oga\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".oga"; ValueData: "WMP.Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.opus\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".opus"; ValueData: "WMP.Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.m4a\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".m4a"; ValueData: "WMP.Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.wma\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".wma"; ValueData: "WMP.Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.ape\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".ape"; ValueData: "WMP.Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.aif\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".aif"; ValueData: "WMP.Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.aiff\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".aiff"; ValueData: "WMP.Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mid\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mid"; ValueData: "WMP.Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.midi\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".midi"; ValueData: "WMP.Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mka\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mka"; ValueData: "WMP.Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.ac3\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".ac3"; ValueData: "WMP.Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.dts\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".dts"; ValueData: "WMP.Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.eac3\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".eac3"; ValueData: "WMP.Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mp2a\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mp2a"; ValueData: "WMP.Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.ra\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".ra"; ValueData: "WMP.Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.wv\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".wv"; ValueData: "WMP.Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.tta\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".tta"; ValueData: "WMP.Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.dsf\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".dsf"; ValueData: "WMP.Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.dff\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".dff"; ValueData: "WMP.Audio"; Flags: uninsdeletevalue

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "啟動 WMP"; Flags: nowait postinstall skipifsilent
