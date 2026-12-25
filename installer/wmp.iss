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

[CustomMessages]
chinesetraditional.DesktopIcon=建立桌面捷徑
chinesetraditional.Shortcuts=捷徑：
chinesetraditional.LaunchApp=啟動 WMP
english.DesktopIcon=Create a desktop shortcut
english.Shortcuts=Shortcuts:
english.LaunchApp=Launch WMP

[Tasks]
Name: "desktopicon"; Description: "{cm:DesktopIcon}"; GroupDescription: "{cm:Shortcuts}"

[Files]
Source: "{#BuildDir}\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs ignoreversion

[Icons]
Name: "{group}\WMP"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\WMP"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Registry]
; NOTE: this file must stay UTF-8 WITH BOM (Chinese UI strings).
; Per-extension ProgIds (WMP.mp4 = "MP4 Video") since v4/v5: Explorer
; Details type column shows the default ProgId friendly type name,
; so one shared WMP.Video made every container read "WMP Video".
; Legacy WMP.Video/WMP.Audio stay defined so existing UserChoice
; defaults keep opening; old OpenWithProgids values are deleted.
; ProgIds + FriendlyAppName + Capabilities + Applications\<exe>
; (SupportedTypes/OpenWithList): Explorer "Open with" and Settings
; > Default apps both offer WMP directly, no browsing to the exe.
; Same keys the portable build writes to HKCU (lib/open_request.dart
; windowsAssociationEntries); a unit test keeps the lists in sync.
Root: HKA; Subkey: "Software\Classes\WMP.mp4"; ValueType: string; ValueData: "MP4 Video"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mp4"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "MP4 Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.mp4\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mp4\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mp4\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mp4\ShellEx\{{e357fccd-a995-4576-b01f-234630154e96}"; ValueType: string; ValueData: "{{9DBD2C50-62AD-11D0-B806-00C04FD706EC}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mkv"; ValueType: string; ValueData: "MKV Video"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mkv"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "MKV Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.mkv\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mkv\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mkv\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mkv\ShellEx\{{e357fccd-a995-4576-b01f-234630154e96}"; ValueType: string; ValueData: "{{9DBD2C50-62AD-11D0-B806-00C04FD706EC}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.avi"; ValueType: string; ValueData: "AVI Video"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.avi"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "AVI Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.avi\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.avi\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.avi\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.avi\ShellEx\{{e357fccd-a995-4576-b01f-234630154e96}"; ValueType: string; ValueData: "{{9DBD2C50-62AD-11D0-B806-00C04FD706EC}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mov"; ValueType: string; ValueData: "MOV Video"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mov"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "MOV Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.mov\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mov\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mov\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mov\ShellEx\{{e357fccd-a995-4576-b01f-234630154e96}"; ValueType: string; ValueData: "{{9DBD2C50-62AD-11D0-B806-00C04FD706EC}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.webm"; ValueType: string; ValueData: "WEBM Video"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.webm"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "WEBM Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.webm\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.webm\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.webm\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.webm\ShellEx\{{e357fccd-a995-4576-b01f-234630154e96}"; ValueType: string; ValueData: "{{9DBD2C50-62AD-11D0-B806-00C04FD706EC}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.ts"; ValueType: string; ValueData: "TS Video"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.ts"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "TS Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.ts\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.ts\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.ts\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.ts\ShellEx\{{e357fccd-a995-4576-b01f-234630154e96}"; ValueType: string; ValueData: "{{9DBD2C50-62AD-11D0-B806-00C04FD706EC}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.m2ts"; ValueType: string; ValueData: "M2TS Video"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.m2ts"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "M2TS Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.m2ts\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.m2ts\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.m2ts\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.m2ts\ShellEx\{{e357fccd-a995-4576-b01f-234630154e96}"; ValueType: string; ValueData: "{{9DBD2C50-62AD-11D0-B806-00C04FD706EC}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mts"; ValueType: string; ValueData: "MTS Video"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mts"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "MTS Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.mts\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mts\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mts\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mts\ShellEx\{{e357fccd-a995-4576-b01f-234630154e96}"; ValueType: string; ValueData: "{{9DBD2C50-62AD-11D0-B806-00C04FD706EC}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.wmv"; ValueType: string; ValueData: "WMV Video"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.wmv"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "WMV Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.wmv\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.wmv\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.wmv\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.wmv\ShellEx\{{e357fccd-a995-4576-b01f-234630154e96}"; ValueType: string; ValueData: "{{9DBD2C50-62AD-11D0-B806-00C04FD706EC}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.flv"; ValueType: string; ValueData: "FLV Video"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.flv"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "FLV Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.flv\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.flv\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.flv\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.flv\ShellEx\{{e357fccd-a995-4576-b01f-234630154e96}"; ValueType: string; ValueData: "{{9DBD2C50-62AD-11D0-B806-00C04FD706EC}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mpg"; ValueType: string; ValueData: "MPG Video"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mpg"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "MPG Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.mpg\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mpg\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mpg\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mpg\ShellEx\{{e357fccd-a995-4576-b01f-234630154e96}"; ValueType: string; ValueData: "{{9DBD2C50-62AD-11D0-B806-00C04FD706EC}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mpeg"; ValueType: string; ValueData: "MPEG Video"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mpeg"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "MPEG Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.mpeg\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mpeg\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mpeg\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mpeg\ShellEx\{{e357fccd-a995-4576-b01f-234630154e96}"; ValueType: string; ValueData: "{{9DBD2C50-62AD-11D0-B806-00C04FD706EC}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.m4v"; ValueType: string; ValueData: "M4V Video"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.m4v"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "M4V Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.m4v\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.m4v\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.m4v\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.m4v\ShellEx\{{e357fccd-a995-4576-b01f-234630154e96}"; ValueType: string; ValueData: "{{9DBD2C50-62AD-11D0-B806-00C04FD706EC}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.3gp"; ValueType: string; ValueData: "3GP Video"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.3gp"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "3GP Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.3gp\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.3gp\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.3gp\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.3gp\ShellEx\{{e357fccd-a995-4576-b01f-234630154e96}"; ValueType: string; ValueData: "{{9DBD2C50-62AD-11D0-B806-00C04FD706EC}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.3g2"; ValueType: string; ValueData: "3G2 Video"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.3g2"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "3G2 Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.3g2\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.3g2\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.3g2\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.3g2\ShellEx\{{e357fccd-a995-4576-b01f-234630154e96}"; ValueType: string; ValueData: "{{9DBD2C50-62AD-11D0-B806-00C04FD706EC}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.rmvb"; ValueType: string; ValueData: "RMVB Video"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.rmvb"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "RMVB Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.rmvb\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.rmvb\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.rmvb\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.rmvb\ShellEx\{{e357fccd-a995-4576-b01f-234630154e96}"; ValueType: string; ValueData: "{{9DBD2C50-62AD-11D0-B806-00C04FD706EC}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.rm"; ValueType: string; ValueData: "RM Video"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.rm"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "RM Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.rm\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.rm\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.rm\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.rm\ShellEx\{{e357fccd-a995-4576-b01f-234630154e96}"; ValueType: string; ValueData: "{{9DBD2C50-62AD-11D0-B806-00C04FD706EC}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.vob"; ValueType: string; ValueData: "VOB Video"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.vob"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "VOB Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.vob\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.vob\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.vob\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.vob\ShellEx\{{e357fccd-a995-4576-b01f-234630154e96}"; ValueType: string; ValueData: "{{9DBD2C50-62AD-11D0-B806-00C04FD706EC}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.ogv"; ValueType: string; ValueData: "OGV Video"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.ogv"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "OGV Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.ogv\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.ogv\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.ogv\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.ogv\ShellEx\{{e357fccd-a995-4576-b01f-234630154e96}"; ValueType: string; ValueData: "{{9DBD2C50-62AD-11D0-B806-00C04FD706EC}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.f4v"; ValueType: string; ValueData: "F4V Video"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.f4v"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "F4V Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.f4v\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.f4v\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.f4v\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.f4v\ShellEx\{{e357fccd-a995-4576-b01f-234630154e96}"; ValueType: string; ValueData: "{{9DBD2C50-62AD-11D0-B806-00C04FD706EC}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.asf"; ValueType: string; ValueData: "ASF Video"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.asf"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "ASF Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.asf\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.asf\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.asf\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.asf\ShellEx\{{e357fccd-a995-4576-b01f-234630154e96}"; ValueType: string; ValueData: "{{9DBD2C50-62AD-11D0-B806-00C04FD706EC}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.divx"; ValueType: string; ValueData: "DIVX Video"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.divx"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "DIVX Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.divx\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.divx\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.divx\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.divx\ShellEx\{{e357fccd-a995-4576-b01f-234630154e96}"; ValueType: string; ValueData: "{{9DBD2C50-62AD-11D0-B806-00C04FD706EC}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.m2v"; ValueType: string; ValueData: "M2V Video"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.m2v"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "M2V Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.m2v\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.m2v\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.m2v\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.m2v\ShellEx\{{e357fccd-a995-4576-b01f-234630154e96}"; ValueType: string; ValueData: "{{9DBD2C50-62AD-11D0-B806-00C04FD706EC}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mp2"; ValueType: string; ValueData: "MP2 Video"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mp2"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "MP2 Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.mp2\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mp2\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mp2\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mp2\ShellEx\{{e357fccd-a995-4576-b01f-234630154e96}"; ValueType: string; ValueData: "{{9DBD2C50-62AD-11D0-B806-00C04FD706EC}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mpv"; ValueType: string; ValueData: "MPV Video"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mpv"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "MPV Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.mpv\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mpv\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mpv\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mpv\ShellEx\{{e357fccd-a995-4576-b01f-234630154e96}"; ValueType: string; ValueData: "{{9DBD2C50-62AD-11D0-B806-00C04FD706EC}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.qt"; ValueType: string; ValueData: "QT Video"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.qt"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "QT Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.qt\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.qt\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.qt\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.qt\ShellEx\{{e357fccd-a995-4576-b01f-234630154e96}"; ValueType: string; ValueData: "{{9DBD2C50-62AD-11D0-B806-00C04FD706EC}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.amv"; ValueType: string; ValueData: "AMV Video"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.amv"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "AMV Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.amv\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.amv\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.amv\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.amv\ShellEx\{{e357fccd-a995-4576-b01f-234630154e96}"; ValueType: string; ValueData: "{{9DBD2C50-62AD-11D0-B806-00C04FD706EC}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mxf"; ValueType: string; ValueData: "MXF Video"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mxf"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "MXF Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.mxf\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mxf\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mxf\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mxf\ShellEx\{{e357fccd-a995-4576-b01f-234630154e96}"; ValueType: string; ValueData: "{{9DBD2C50-62AD-11D0-B806-00C04FD706EC}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mp3"; ValueType: string; ValueData: "MP3 Audio"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mp3"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "MP3 Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.mp3\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mp3\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mp3\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.flac"; ValueType: string; ValueData: "FLAC Audio"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.flac"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "FLAC Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.flac\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.flac\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.flac\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.wav"; ValueType: string; ValueData: "WAV Audio"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.wav"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "WAV Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.wav\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.wav\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.wav\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.aac"; ValueType: string; ValueData: "AAC Audio"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.aac"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "AAC Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.aac\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.aac\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.aac\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.ogg"; ValueType: string; ValueData: "OGG Audio"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.ogg"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "OGG Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.ogg\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.ogg\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.ogg\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.oga"; ValueType: string; ValueData: "OGA Audio"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.oga"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "OGA Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.oga\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.oga\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.oga\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.opus"; ValueType: string; ValueData: "OPUS Audio"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.opus"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "OPUS Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.opus\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.opus\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.opus\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.m4a"; ValueType: string; ValueData: "M4A Audio"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.m4a"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "M4A Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.m4a\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.m4a\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.m4a\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.wma"; ValueType: string; ValueData: "WMA Audio"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.wma"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "WMA Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.wma\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.wma\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.wma\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.ape"; ValueType: string; ValueData: "APE Audio"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.ape"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "APE Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.ape\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.ape\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.ape\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.aif"; ValueType: string; ValueData: "AIF Audio"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.aif"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "AIF Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.aif\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.aif\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.aif\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.aiff"; ValueType: string; ValueData: "AIFF Audio"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.aiff"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "AIFF Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.aiff\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.aiff\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.aiff\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mid"; ValueType: string; ValueData: "MID Audio"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mid"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "MID Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.mid\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mid\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mid\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.midi"; ValueType: string; ValueData: "MIDI Audio"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.midi"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "MIDI Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.midi\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.midi\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.midi\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mka"; ValueType: string; ValueData: "MKA Audio"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mka"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "MKA Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.mka\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mka\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mka\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.ac3"; ValueType: string; ValueData: "AC3 Audio"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.ac3"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "AC3 Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.ac3\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.ac3\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.ac3\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.dts"; ValueType: string; ValueData: "DTS Audio"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.dts"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "DTS Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.dts\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.dts\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.dts\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.eac3"; ValueType: string; ValueData: "EAC3 Audio"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.eac3"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "EAC3 Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.eac3\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.eac3\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.eac3\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mp2a"; ValueType: string; ValueData: "MP2A Audio"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mp2a"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "MP2A Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.mp2a\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mp2a\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.mp2a\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.ra"; ValueType: string; ValueData: "RA Audio"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.ra"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "RA Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.ra\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.ra\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.ra\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.wv"; ValueType: string; ValueData: "WV Audio"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.wv"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "WV Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.wv\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.wv\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.wv\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.tta"; ValueType: string; ValueData: "TTA Audio"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.tta"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "TTA Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.tta\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.tta\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.tta\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.dsf"; ValueType: string; ValueData: "DSF Audio"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.dsf"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "DSF Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.dsf\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.dsf\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.dsf\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.dff"; ValueType: string; ValueData: "DFF Audio"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.dff"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "DFF Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.dff\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.dff\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.dff\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.Video"; ValueType: string; ValueData: "WMP Video"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.Video"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "WMP Video"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.Video\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.Video\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.Video\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.Video\ShellEx\{{e357fccd-a995-4576-b01f-234630154e96}"; ValueType: string; ValueData: "{{9DBD2C50-62AD-11D0-B806-00C04FD706EC}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.Audio"; ValueType: string; ValueData: "WMP Audio"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.Audio"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "WMP Audio"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\WMP.Audio\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.Audio\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\WMP.Audio\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities"; ValueType: string; ValueName: "ApplicationName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities"; ValueType: string; ValueName: "ApplicationDescription"; ValueData: "Wei Modern Player"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities"; ValueType: string; ValueName: "ApplicationIcon"; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "WMP"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\.mp4"; ValueType: string; ValueData: "WMP.mp4"
Root: HKA; Subkey: "Software\Classes\.mp4\OpenWithProgids"; ValueType: string; ValueName: "WMP.mp4"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mp4\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mp4\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mp4"; ValueData: "WMP.mp4"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".mp4"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mkv"; ValueType: string; ValueData: "WMP.mkv"
Root: HKA; Subkey: "Software\Classes\.mkv\OpenWithProgids"; ValueType: string; ValueName: "WMP.mkv"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mkv\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mkv\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mkv"; ValueData: "WMP.mkv"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".mkv"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.avi"; ValueType: string; ValueData: "WMP.avi"
Root: HKA; Subkey: "Software\Classes\.avi\OpenWithProgids"; ValueType: string; ValueName: "WMP.avi"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.avi\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.avi\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".avi"; ValueData: "WMP.avi"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".avi"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mov"; ValueType: string; ValueData: "WMP.mov"
Root: HKA; Subkey: "Software\Classes\.mov\OpenWithProgids"; ValueType: string; ValueName: "WMP.mov"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mov\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mov\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mov"; ValueData: "WMP.mov"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".mov"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.webm"; ValueType: string; ValueData: "WMP.webm"
Root: HKA; Subkey: "Software\Classes\.webm\OpenWithProgids"; ValueType: string; ValueName: "WMP.webm"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.webm\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.webm\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".webm"; ValueData: "WMP.webm"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".webm"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.ts"; ValueType: string; ValueData: "WMP.ts"
Root: HKA; Subkey: "Software\Classes\.ts\OpenWithProgids"; ValueType: string; ValueName: "WMP.ts"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.ts\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.ts\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".ts"; ValueData: "WMP.ts"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".ts"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.m2ts"; ValueType: string; ValueData: "WMP.m2ts"
Root: HKA; Subkey: "Software\Classes\.m2ts\OpenWithProgids"; ValueType: string; ValueName: "WMP.m2ts"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.m2ts\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.m2ts\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".m2ts"; ValueData: "WMP.m2ts"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".m2ts"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mts"; ValueType: string; ValueData: "WMP.mts"
Root: HKA; Subkey: "Software\Classes\.mts\OpenWithProgids"; ValueType: string; ValueName: "WMP.mts"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mts\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mts\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mts"; ValueData: "WMP.mts"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".mts"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.wmv"; ValueType: string; ValueData: "WMP.wmv"
Root: HKA; Subkey: "Software\Classes\.wmv\OpenWithProgids"; ValueType: string; ValueName: "WMP.wmv"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.wmv\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.wmv\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".wmv"; ValueData: "WMP.wmv"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".wmv"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.flv"; ValueType: string; ValueData: "WMP.flv"
Root: HKA; Subkey: "Software\Classes\.flv\OpenWithProgids"; ValueType: string; ValueName: "WMP.flv"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.flv\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.flv\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".flv"; ValueData: "WMP.flv"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".flv"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mpg"; ValueType: string; ValueData: "WMP.mpg"
Root: HKA; Subkey: "Software\Classes\.mpg\OpenWithProgids"; ValueType: string; ValueName: "WMP.mpg"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mpg\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mpg\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mpg"; ValueData: "WMP.mpg"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".mpg"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mpeg"; ValueType: string; ValueData: "WMP.mpeg"
Root: HKA; Subkey: "Software\Classes\.mpeg\OpenWithProgids"; ValueType: string; ValueName: "WMP.mpeg"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mpeg\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mpeg\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mpeg"; ValueData: "WMP.mpeg"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".mpeg"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.m4v"; ValueType: string; ValueData: "WMP.m4v"
Root: HKA; Subkey: "Software\Classes\.m4v\OpenWithProgids"; ValueType: string; ValueName: "WMP.m4v"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.m4v\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.m4v\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".m4v"; ValueData: "WMP.m4v"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".m4v"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.3gp"; ValueType: string; ValueData: "WMP.3gp"
Root: HKA; Subkey: "Software\Classes\.3gp\OpenWithProgids"; ValueType: string; ValueName: "WMP.3gp"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.3gp\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.3gp\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".3gp"; ValueData: "WMP.3gp"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".3gp"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.3g2"; ValueType: string; ValueData: "WMP.3g2"
Root: HKA; Subkey: "Software\Classes\.3g2\OpenWithProgids"; ValueType: string; ValueName: "WMP.3g2"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.3g2\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.3g2\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".3g2"; ValueData: "WMP.3g2"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".3g2"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.rmvb"; ValueType: string; ValueData: "WMP.rmvb"
Root: HKA; Subkey: "Software\Classes\.rmvb\OpenWithProgids"; ValueType: string; ValueName: "WMP.rmvb"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.rmvb\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.rmvb\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".rmvb"; ValueData: "WMP.rmvb"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".rmvb"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.rm"; ValueType: string; ValueData: "WMP.rm"
Root: HKA; Subkey: "Software\Classes\.rm\OpenWithProgids"; ValueType: string; ValueName: "WMP.rm"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.rm\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.rm\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".rm"; ValueData: "WMP.rm"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".rm"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.vob"; ValueType: string; ValueData: "WMP.vob"
Root: HKA; Subkey: "Software\Classes\.vob\OpenWithProgids"; ValueType: string; ValueName: "WMP.vob"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.vob\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.vob\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".vob"; ValueData: "WMP.vob"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".vob"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.ogv"; ValueType: string; ValueData: "WMP.ogv"
Root: HKA; Subkey: "Software\Classes\.ogv\OpenWithProgids"; ValueType: string; ValueName: "WMP.ogv"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.ogv\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.ogv\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".ogv"; ValueData: "WMP.ogv"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".ogv"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.f4v"; ValueType: string; ValueData: "WMP.f4v"
Root: HKA; Subkey: "Software\Classes\.f4v\OpenWithProgids"; ValueType: string; ValueName: "WMP.f4v"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.f4v\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.f4v\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".f4v"; ValueData: "WMP.f4v"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".f4v"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.asf"; ValueType: string; ValueData: "WMP.asf"
Root: HKA; Subkey: "Software\Classes\.asf\OpenWithProgids"; ValueType: string; ValueName: "WMP.asf"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.asf\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.asf\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".asf"; ValueData: "WMP.asf"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".asf"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.divx"; ValueType: string; ValueData: "WMP.divx"
Root: HKA; Subkey: "Software\Classes\.divx\OpenWithProgids"; ValueType: string; ValueName: "WMP.divx"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.divx\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.divx\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".divx"; ValueData: "WMP.divx"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".divx"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.m2v"; ValueType: string; ValueData: "WMP.m2v"
Root: HKA; Subkey: "Software\Classes\.m2v\OpenWithProgids"; ValueType: string; ValueName: "WMP.m2v"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.m2v\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.m2v\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".m2v"; ValueData: "WMP.m2v"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".m2v"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mp2"; ValueType: string; ValueData: "WMP.mp2"
Root: HKA; Subkey: "Software\Classes\.mp2\OpenWithProgids"; ValueType: string; ValueName: "WMP.mp2"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mp2\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mp2\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mp2"; ValueData: "WMP.mp2"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".mp2"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mpv"; ValueType: string; ValueData: "WMP.mpv"
Root: HKA; Subkey: "Software\Classes\.mpv\OpenWithProgids"; ValueType: string; ValueName: "WMP.mpv"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mpv\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mpv\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mpv"; ValueData: "WMP.mpv"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".mpv"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.qt"; ValueType: string; ValueData: "WMP.qt"
Root: HKA; Subkey: "Software\Classes\.qt\OpenWithProgids"; ValueType: string; ValueName: "WMP.qt"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.qt\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.qt\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".qt"; ValueData: "WMP.qt"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".qt"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.amv"; ValueType: string; ValueData: "WMP.amv"
Root: HKA; Subkey: "Software\Classes\.amv\OpenWithProgids"; ValueType: string; ValueName: "WMP.amv"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.amv\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.amv\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".amv"; ValueData: "WMP.amv"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".amv"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mxf"; ValueType: string; ValueData: "WMP.mxf"
Root: HKA; Subkey: "Software\Classes\.mxf\OpenWithProgids"; ValueType: string; ValueName: "WMP.mxf"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mxf\OpenWithProgids"; ValueType: string; ValueName: "WMP.Video"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mxf\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mxf"; ValueData: "WMP.mxf"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".mxf"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mp3"; ValueType: string; ValueData: "WMP.mp3"
Root: HKA; Subkey: "Software\Classes\.mp3\OpenWithProgids"; ValueType: string; ValueName: "WMP.mp3"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mp3\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mp3\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mp3"; ValueData: "WMP.mp3"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".mp3"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.flac"; ValueType: string; ValueData: "WMP.flac"
Root: HKA; Subkey: "Software\Classes\.flac\OpenWithProgids"; ValueType: string; ValueName: "WMP.flac"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.flac\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.flac\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".flac"; ValueData: "WMP.flac"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".flac"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.wav"; ValueType: string; ValueData: "WMP.wav"
Root: HKA; Subkey: "Software\Classes\.wav\OpenWithProgids"; ValueType: string; ValueName: "WMP.wav"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.wav\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.wav\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".wav"; ValueData: "WMP.wav"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".wav"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.aac"; ValueType: string; ValueData: "WMP.aac"
Root: HKA; Subkey: "Software\Classes\.aac\OpenWithProgids"; ValueType: string; ValueName: "WMP.aac"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.aac\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.aac\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".aac"; ValueData: "WMP.aac"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".aac"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.ogg"; ValueType: string; ValueData: "WMP.ogg"
Root: HKA; Subkey: "Software\Classes\.ogg\OpenWithProgids"; ValueType: string; ValueName: "WMP.ogg"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.ogg\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.ogg\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".ogg"; ValueData: "WMP.ogg"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".ogg"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.oga"; ValueType: string; ValueData: "WMP.oga"
Root: HKA; Subkey: "Software\Classes\.oga\OpenWithProgids"; ValueType: string; ValueName: "WMP.oga"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.oga\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.oga\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".oga"; ValueData: "WMP.oga"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".oga"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.opus"; ValueType: string; ValueData: "WMP.opus"
Root: HKA; Subkey: "Software\Classes\.opus\OpenWithProgids"; ValueType: string; ValueName: "WMP.opus"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.opus\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.opus\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".opus"; ValueData: "WMP.opus"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".opus"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.m4a"; ValueType: string; ValueData: "WMP.m4a"
Root: HKA; Subkey: "Software\Classes\.m4a\OpenWithProgids"; ValueType: string; ValueName: "WMP.m4a"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.m4a\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.m4a\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".m4a"; ValueData: "WMP.m4a"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".m4a"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.wma"; ValueType: string; ValueData: "WMP.wma"
Root: HKA; Subkey: "Software\Classes\.wma\OpenWithProgids"; ValueType: string; ValueName: "WMP.wma"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.wma\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.wma\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".wma"; ValueData: "WMP.wma"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".wma"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.ape"; ValueType: string; ValueData: "WMP.ape"
Root: HKA; Subkey: "Software\Classes\.ape\OpenWithProgids"; ValueType: string; ValueName: "WMP.ape"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.ape\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.ape\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".ape"; ValueData: "WMP.ape"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".ape"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.aif"; ValueType: string; ValueData: "WMP.aif"
Root: HKA; Subkey: "Software\Classes\.aif\OpenWithProgids"; ValueType: string; ValueName: "WMP.aif"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.aif\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.aif\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".aif"; ValueData: "WMP.aif"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".aif"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.aiff"; ValueType: string; ValueData: "WMP.aiff"
Root: HKA; Subkey: "Software\Classes\.aiff\OpenWithProgids"; ValueType: string; ValueName: "WMP.aiff"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.aiff\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.aiff\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".aiff"; ValueData: "WMP.aiff"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".aiff"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mid"; ValueType: string; ValueData: "WMP.mid"
Root: HKA; Subkey: "Software\Classes\.mid\OpenWithProgids"; ValueType: string; ValueName: "WMP.mid"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mid\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mid\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mid"; ValueData: "WMP.mid"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".mid"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.midi"; ValueType: string; ValueData: "WMP.midi"
Root: HKA; Subkey: "Software\Classes\.midi\OpenWithProgids"; ValueType: string; ValueName: "WMP.midi"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.midi\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.midi\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".midi"; ValueData: "WMP.midi"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".midi"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mka"; ValueType: string; ValueData: "WMP.mka"
Root: HKA; Subkey: "Software\Classes\.mka\OpenWithProgids"; ValueType: string; ValueName: "WMP.mka"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mka\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mka\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mka"; ValueData: "WMP.mka"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".mka"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.ac3"; ValueType: string; ValueData: "WMP.ac3"
Root: HKA; Subkey: "Software\Classes\.ac3\OpenWithProgids"; ValueType: string; ValueName: "WMP.ac3"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.ac3\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.ac3\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".ac3"; ValueData: "WMP.ac3"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".ac3"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.dts"; ValueType: string; ValueData: "WMP.dts"
Root: HKA; Subkey: "Software\Classes\.dts\OpenWithProgids"; ValueType: string; ValueName: "WMP.dts"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.dts\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.dts\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".dts"; ValueData: "WMP.dts"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".dts"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.eac3"; ValueType: string; ValueData: "WMP.eac3"
Root: HKA; Subkey: "Software\Classes\.eac3\OpenWithProgids"; ValueType: string; ValueName: "WMP.eac3"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.eac3\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.eac3\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".eac3"; ValueData: "WMP.eac3"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".eac3"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mp2a"; ValueType: string; ValueData: "WMP.mp2a"
Root: HKA; Subkey: "Software\Classes\.mp2a\OpenWithProgids"; ValueType: string; ValueName: "WMP.mp2a"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mp2a\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.mp2a\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mp2a"; ValueData: "WMP.mp2a"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".mp2a"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.ra"; ValueType: string; ValueData: "WMP.ra"
Root: HKA; Subkey: "Software\Classes\.ra\OpenWithProgids"; ValueType: string; ValueName: "WMP.ra"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.ra\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.ra\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".ra"; ValueData: "WMP.ra"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".ra"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.wv"; ValueType: string; ValueData: "WMP.wv"
Root: HKA; Subkey: "Software\Classes\.wv\OpenWithProgids"; ValueType: string; ValueName: "WMP.wv"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.wv\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.wv\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".wv"; ValueData: "WMP.wv"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".wv"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.tta"; ValueType: string; ValueData: "WMP.tta"
Root: HKA; Subkey: "Software\Classes\.tta\OpenWithProgids"; ValueType: string; ValueName: "WMP.tta"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.tta\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.tta\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".tta"; ValueData: "WMP.tta"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".tta"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.dsf"; ValueType: string; ValueData: "WMP.dsf"
Root: HKA; Subkey: "Software\Classes\.dsf\OpenWithProgids"; ValueType: string; ValueName: "WMP.dsf"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.dsf\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.dsf\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".dsf"; ValueData: "WMP.dsf"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".dsf"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.dff"; ValueType: string; ValueData: "WMP.dff"
Root: HKA; Subkey: "Software\Classes\.dff\OpenWithProgids"; ValueType: string; ValueName: "WMP.dff"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.dff\OpenWithProgids"; ValueType: string; ValueName: "WMP.Audio"; Flags: deletevalue uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.dff\OpenWithList\{#MyAppExeName}"; ValueType: string; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\WMP\Capabilities\FileAssociations"; ValueType: string; ValueName: ".dff"; ValueData: "WMP.dff"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".dff"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\RegisteredApplications"; ValueType: string; ValueName: "WMP"; ValueData: "Software\WMP\Capabilities"; Flags: uninsdeletevalue

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchApp}"; Flags: nowait postinstall skipifsilent
