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
; QA is a clean-install channel, not an update or migration channel.
DefaultDirName={localappdata}\Programs\Lumiere-QA
DisableDirPage=yes
UsePreviousAppDir=no
DefaultGroupName={#MyAppName} (QA)
DisableProgramGroupPage=yes
UsePreviousGroup=no
UsePreviousTasks=no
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
portuguese.LaunchAfterInstall=Abrir o Lumière
english.LaunchAfterInstall=Open Lumière

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
#include PayloadInclude

[Icons]
Name: "{userprograms}\{#MyAppName} (QA)"; Filename: "{app}\{#MyAppExeName}"; IconFilename: "{app}\AppIcon.ico"
Name: "{userdesktop}\{#MyAppName} (QA)"; Filename: "{app}\{#MyAppExeName}"; IconFilename: "{app}\AppIcon.ico"; Tasks: desktopicon

; QA deliberately has no Run registry value, startup task or cleanup of user data.

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchAfterInstall}"; Flags: unchecked nowait postinstall skipifsilent

[Code]
// Pre-flight only; not a protection against another process replacing paths
// after the check. QA always uses a private VM with no concurrent writers.
const
  InvalidAttributes = $FFFFFFFF;
  DirectoryAttribute = $10;
  ReparseAttribute = $400;
  FixedDrive = 3;
  NotFound = 2;
  PathNotFound = 3;
  QAFolder = '{localappdata}\Programs\Lumiere-QA';
  QAUninstallKey = 'Software\Microsoft\Windows\CurrentVersion\Uninstall\{74E26A99-7579-406C-9182-42CF8C9EC918}_is1';

function NativeFileAttributes(Path: String): Cardinal;
  external 'GetFileAttributesW@kernel32.dll stdcall';
function NativeDriveType(Root: String): Cardinal;
  external 'GetDriveTypeW@kernel32.dll stdcall';

function NormalPath(const Path: String): String;
begin
  Result := RemoveBackslashUnlessRoot(ExpandFileName(Path));
end;

function PlainDirectoryChain(const Path: String; MustExist: Boolean): Boolean;
var
  Current, Parent: String;
  Attr, Err: Cardinal;
begin
  Result := False;
  Current := NormalPath(Path);
  if Length(Current) < 3 then Exit;
  if (Current[2] <> ':') or (Current[3] <> '\') then Exit;
  if NativeDriveType(Copy(Current, 1, 3)) <> FixedDrive then Exit;
  while True do begin
    Attr := NativeFileAttributes(Current);
    if Attr = InvalidAttributes then begin
      Err := DLLGetLastError;
      if MustExist or (Length(Current) = 3) or
        ((Err <> NotFound) and (Err <> PathNotFound)) then Exit;
    end else begin
      if ((Attr and DirectoryAttribute) = 0) or
        ((Attr and ReparseAttribute) <> 0) then Exit;
    end;
    if Length(Current) = 3 then begin
      Result := True;
      Exit;
    end;
    Parent := ExtractFileDir(Current);
    if (Length(Parent) < 3) or (CompareText(Parent, Current) = 0) then Exit;
    Current := Parent;
  end;
end;

function FreshLeaf(const Path: String): Boolean;
var
  Attr, Err: Cardinal;
begin
  Result := False;
  if not PlainDirectoryChain(ExtractFileDir(Path), False) then Exit;
  Attr := NativeFileAttributes(Path);
  // An existing directory/file, link, access failure, or ambiguous state is
  // never treated as permission to overwrite it.
  if Attr <> InvalidAttributes then Exit;
  Err := DLLGetLastError;
  Result := (Err = NotFound) or (Err = PathNotFound);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Target: String;
begin
  Result := 'O instalador QA exige uma pasta nova e local. Nenhum destino existente é reutilizado.';
  if ActiveLanguage <> 'portuguese' then
    Result := 'The QA installer requires a new, local destination. Existing paths are not reused.';
  Target := NormalPath(ExpandConstant(QAFolder));
  if WizardDirValue = '' then Exit;
  // DisableDirPage alone does not prevent /DIR from selecting another path.
  if CompareText(NormalPath(WizardDirValue), Target) <> 0 then Exit;
  if not FreshLeaf(Target) then Exit;
  if RegKeyExists(HKCU, QAUninstallKey) then Exit;
  if not FreshLeaf(ExpandConstant('{userprograms}\{#MyAppName} (QA).lnk')) then Exit;
  if WizardIsTaskSelected('desktopicon') then
    if not FreshLeaf(ExpandConstant('{userdesktop}\{#MyAppName} (QA).lnk')) then Exit;
  Result := '';
end;

function InitializeUninstall: Boolean;
var
  Target: String;
  Attr: Cardinal;
  Item: TFindRec;
begin
  Result := False;
  Target := NormalPath(ExpandConstant(QAFolder));
  if CompareText(NormalPath(ExpandConstant('{app}')), Target) <> 0 then Exit;
  if not PlainDirectoryChain(Target, True) then Exit;
  // A missing manifest or replaced directory is not a request to clean it up.
  Attr := NativeFileAttributes(Target + '\payload-manifest.json');
  if (Attr = InvalidAttributes) or
     ((Attr and (DirectoryAttribute or ReparseAttribute)) <> 0) then Exit;
  // Payload entries are flat. Refuse any reparse point at this level, even
  // if it does not belong to the payload. Uninstall only uses its normal logs.
  if not FindFirst(AddBackslash(Target) + '*', Item) then Exit;
  try
    repeat
      if ((Item.Attributes and ReparseAttribute) <> 0) then Exit;
    until not FindNext(Item);
  finally
    FindClose(Item);
  end;
  Result := True;
end;
