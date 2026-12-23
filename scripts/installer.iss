; Lumière: unsigned, local QA package. No download, privileged installation or auto-update.
; Source only. Direct invocation must supply the fresh run directory and exact file list.
#ifndef MyAppVersion
  #error Please use the reviewed packaging script with an explicit version
#endif
#ifndef StageDir
  #error StageDir missing
#endif
#ifndef OutDir
  #error OutDir missing
#endif
#ifndef PayloadInclude
  #error Explicit payload list missing
#endif
#ifndef RepoRoot
  #error RepoRoot missing
#endif

#define MyAppName "Lumière"
#define MyAppExeName "Lumiere.exe"

[Setup]
; Distinct per-user installation. Never upgrade/uninstall the upstream application.
AppId={{74E26A99-7579-406C-9182-42CF8C9EC918}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion} (QA)
AppPublisher=Lumière (projeto experimental)
; Runtime still uses the upstream process mutex; keep these names in lock-step.
AppMutex=Local\VersaillesWinAppSingleInstance
DefaultDirName={localappdata}\Programs\Lumiere
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir={#OutDir}
OutputBaseFilename=Lumiere-Setup-{#MyAppVersion}-x64-unsigned-dev
SetupIconFile={#RepoRoot}\Resources\AppIcon\AppIcon.ico
UninstallDisplayIcon={app}\AppIcon.ico
UninstallDisplayName={#MyAppName} (QA)
LicenseFile={#RepoRoot}\LICENSE
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=no
RestartApplications=no

[Languages]
Name: "portuguese"; MessagesFile: "compiler:Languages\Portuguese.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[CustomMessages]
portuguese.AutoStartTask=Iniciar o Lumière ao entrar no Windows
english.AutoStartTask=Start Lumière when I sign in to Windows
portuguese.LaunchAfterInstall=Abrir o Lumière
english.LaunchAfterInstall=Open Lumière

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked
Name: "autostart"; Description: "{cm:AutoStartTask}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
#include PayloadInclude

[Icons]
Name: "{autoprograms}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; IconFilename: "{app}\AppIcon.ico"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; IconFilename: "{app}\AppIcon.ico"; Tasks: desktopicon

[Registry]
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "Lumiere"; ValueData: """{app}\{#MyAppExeName}"""; Flags: uninsdeletevalue; Tasks: autostart

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchAfterInstall}"; Flags: unchecked nowait postinstall skipifsilent
