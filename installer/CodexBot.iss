#define AppCanonicalVersion "0.1.11"
#define AppPublisher "Open Bot contributors"
#define AppURL "https://github.com/LimonLimez/Open-Bot"
#define DevelopmentBuild GetEnv("CODEX_BOT_INSTALLER_DEVELOPMENT")
#define VendorVersion "0.24.0"
#define VendorInstallerName "Grok_Bot_0.24.0_Setup.exe"
#define VendorInstallerURL "https://downloads.cursor.com/grokbot/stable/win32-x64/0.24.0/Grok_Bot_0.24.0_Setup.exe"
#define VendorInstallerSHA256 "CA83A45EE489371D18D919B17FA49C547F9E9229B8CB0A2406B8E708D59DFF7D"
#define VendorInstallerSize "124035544"

#if DevelopmentBuild == "1"
  #define AppName "Open Bot DEVELOPMENT TEST BUILD"
  #define AppVersion "0.1.11 DEVELOPMENT TEST BUILD"
  #define AppOutputBaseFilename GetEnv("CODEX_BOT_INSTALLER_OUTPUT_BASENAME")
  #define AppVersionInfoDescription "Open Bot DEVELOPMENT TEST installer - DO NOT PUBLISH"
  #define AppVersionInfoProductName "Open Bot DEVELOPMENT TEST BUILD"
#else
  #define AppName "Open Bot"
  #define AppVersion "0.1.11"
  #define AppOutputBaseFilename "OpenBot-Setup-0.1.11"
  #define AppVersionInfoDescription "Open Bot installer"
  #define AppVersionInfoProductName "Open Bot"
#endif

[Setup]
AppId={{E76F3A8B-12D0-4F6C-9C73-C11881446E1B}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher={#AppPublisher}
AppPublisherURL={#AppURL}
AppSupportURL=https://github.com/LimonLimez/Open-Bot/issues
AppUpdatesURL=https://github.com/LimonLimez/Open-Bot/releases
DefaultDirName={localappdata}\Programs\Open Bot
DefaultGroupName=Open Bot
DisableProgramGroupPage=yes
OutputDir=..\artifacts
OutputBaseFilename={#AppOutputBaseFilename}
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=lowest
RedirectionGuard=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayName=Open Bot
CloseApplications=yes
RestartApplications=no
VersionInfoVersion={#AppCanonicalVersion}.0
VersionInfoCompany={#AppPublisher}
VersionInfoDescription={#AppVersionInfoDescription}
VersionInfoProductName={#AppVersionInfoProductName}
SetupIconFile=..\assets\codex-bot.ico
UninstallDisplayIcon={app}\app\Open Bot.exe

[Files]
Source: "..\src\bridge.cjs"; DestDir: "{app}\tools\src"; Flags: ignoreversion
Source: "..\src\codex-connection.cjs"; DestDir: "{app}\tools\src"; Flags: ignoreversion
Source: "..\src\browser-seat-bridge.cjs"; DestDir: "{app}\tools\src"; Flags: ignoreversion
Source: "..\src\composio-manager.cjs"; DestDir: "{app}\tools\src"; Flags: ignoreversion
Source: "..\src\group-task-tracker.cjs"; DestDir: "{app}\tools\src"; Flags: ignoreversion
Source: "..\src\official-computer-client.cjs"; DestDir: "{app}\tools\src"; Flags: ignoreversion
Source: "..\src\official-computer-helper.cjs"; DestDir: "{app}\tools\src"; Flags: ignoreversion
Source: "..\src\browser-seats\browser-seat-manager.cjs"; DestDir: "{app}\tools\src\browser-seats"; Flags: ignoreversion
Source: "..\src\browser-seats\public-web-proxy.cjs"; DestDir: "{app}\tools\src\browser-seats"; Flags: ignoreversion
Source: "..\src\browser-seats\browser-action-approval.cjs"; DestDir: "{app}\tools\src\browser-seats"; Flags: ignoreversion
Source: "..\src\browser-seats\browser-control-lease.cjs"; DestDir: "{app}\tools\src\browser-seats"; Flags: ignoreversion
Source: "..\src\browser-seats\browser-page-hardening.cjs"; DestDir: "{app}\tools\src\browser-seats"; Flags: ignoreversion
Source: "..\src\renderer\codex-ui.js"; DestDir: "{app}\tools\src\renderer"; Flags: ignoreversion
Source: "..\src\renderer\live-seat-component.jsfrag"; DestDir: "{app}\tools\src\renderer"; Flags: ignoreversion
Source: "..\src\runtime\Launch-Codex-Bot.ps1"; DestDir: "{app}\tools\runtime"; Flags: ignoreversion
Source: "..\src\runtime\CodexBot-Watchdog.ps1"; DestDir: "{app}\tools\runtime"; Flags: ignoreversion
Source: "..\src\runtime\CodexBot-Hidden-Runner.vbs"; DestDir: "{app}\tools\runtime"; Flags: ignoreversion
Source: "..\src\runtime\Local-Service-Identity.ps1"; DestDir: "{app}\tools\runtime"; Flags: ignoreversion
Source: "..\src\runtime\Enable-Always-On.ps1"; DestDir: "{app}\tools\runtime"; Flags: ignoreversion
Source: "..\src\runtime\Disable-Always-On.ps1"; DestDir: "{app}\tools\runtime"; Flags: ignoreversion
Source: "..\src\runtime\Disable-Always-On.ps1"; Flags: dontcopy
Source: "..\scripts\patch-app.cjs"; DestDir: "{app}\tools\scripts"; Flags: ignoreversion
Source: "..\scripts\brand-executable.cjs"; DestDir: "{app}\tools\scripts"; Flags: ignoreversion
Source: "..\scripts\Install-CodexBot.ps1"; DestDir: "{app}\tools\scripts"; Flags: ignoreversion
Source: "..\scripts\Verify-GrokBotInstaller.ps1"; DestDir: "{app}\tools\integrity"; Flags: ignoreversion
Source: "..\scripts\Verify-GrokBotInstaller.ps1"; Flags: dontcopy
Source: "..\scripts\Verify-GrokBotRuntime.ps1"; DestDir: "{app}\tools\integrity"; Flags: ignoreversion
Source: "..\scripts\Verify-GrokBotRuntime.ps1"; Flags: dontcopy
Source: "..\scripts\Prepare-VendorRuntimeAlias.ps1"; Flags: dontcopy
Source: "..\assets\grok-bot-0.24.0-windows-x64.manifest.json"; DestDir: "{app}\tools\integrity"; Flags: ignoreversion
Source: "..\assets\grok-bot-0.24.0-windows-x64.manifest.json"; Flags: dontcopy
Source: "..\assets\codex-bot.ico"; DestDir: "{app}\tools\assets"; Flags: ignoreversion
Source: "..\assets\provider-icons\openai-codex.png"; DestDir: "{app}\tools\assets\provider-icons"; Flags: ignoreversion
Source: "..\assets\provider-icons\anthropic-claude.png"; DestDir: "{app}\tools\assets\provider-icons"; Flags: ignoreversion
Source: "..\assets\provider-icons\moonshot-kimi.png"; DestDir: "{app}\tools\assets\provider-icons"; Flags: ignoreversion
Source: "..\assets\provider-icons\xai.png"; DestDir: "{app}\tools\assets\provider-icons"; Flags: ignoreversion
Source: "..\assets\provider-icons\google-vertex.png"; DestDir: "{app}\tools\assets\provider-icons"; Flags: ignoreversion
Source: "..\assets\provider-icons\openrouter.png"; DestDir: "{app}\tools\assets\provider-icons"; Flags: ignoreversion
Source: "..\node_modules\*"; DestDir: "{app}\tools\node_modules"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "..\build\vendor\cliproxyapi\cli-proxy-api.exe"; DestDir: "{app}\tools\cliproxyapi"; Flags: ignoreversion
Source: "..\build\vendor\cliproxyapi\LICENSE"; DestDir: "{app}\licenses"; DestName: "CLIProxyAPI-LICENSE.txt"; Flags: ignoreversion
Source: "..\LICENSE"; DestDir: "{app}\licenses"; DestName: "OpenBot-LICENSE.txt"; Flags: ignoreversion
Source: "..\NOTICE.md"; DestDir: "{app}"; Flags: ignoreversion
Source: "{code:GetVendorRoot}\*"; DestDir: "{app}\app"; ExternalSize: 467270919; Flags: external ignoreversion recursesubdirs createallsubdirs

[InstallDelete]
Type: files; Name: "{app}\app\Open Bot.exe"
Type: files; Name: "{app}\app\Codex Bot.exe"
Type: files; Name: "{app}\app\resources\app.openbot.asar"
Type: files; Name: "{app}\app\resources\app.codex.asar"
Type: filesandordirs; Name: "{app}\app\resources\app.openbot.asar.unpacked"
Type: filesandordirs; Name: "{app}\app\resources\app.codex.asar.unpacked"

[Icons]
Name: "{autoprograms}\Open Bot"; Filename: "{sys}\wscript.exe"; Parameters: "//B //NoLogo ""{app}\tools\runtime\CodexBot-Hidden-Runner.vbs"" launcher"; WorkingDir: "{app}"
Name: "{autodesktop}\Open Bot"; Filename: "{sys}\wscript.exe"; Parameters: "//B //NoLogo ""{app}\tools\runtime\CodexBot-Hidden-Runner.vbs"" launcher"; WorkingDir: "{app}"; Tasks: desktopicon

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Shortcuts:"; Flags: checkedonce

[Run]
Filename: "{sys}\wscript.exe"; Parameters: "//B //NoLogo ""{app}\tools\runtime\CodexBot-Hidden-Runner.vbs"" launcher"; Description: "Launch Open Bot"; Flags: nowait postinstall skipifsilent runhidden

[UninstallRun]
Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; Parameters: "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File ""{app}\tools\runtime\Disable-Always-On.ps1"""; Flags: runhidden waituntilterminated; RunOnceId: "DisableOpenBot"

[UninstallDelete]
Type: files; Name: "{app}\app\Open Bot.exe"
Type: files; Name: "{app}\app\Codex Bot.exe"

[Code]
var
  VendorChoicePage: TInputOptionWizardPage;
  DownloadPage: TDownloadWizardPage;
  VendorProgressPage: TOutputMarqueeProgressWizardPage;
  InstallExitCode: Integer;
  RemoveUserDataOnUninstall: Boolean;
  IntegrityFilesExtracted: Boolean;
  VendorPrepared: Boolean;
  VendorInstalledBySetup: Boolean;
  VerifiedVendorRoot: String;
  VendorCopyRoot: String;
  VendorTargetPathFile: String;
  VendorAliasPathFile: String;
  RequestedVendorRoot: String;
  LastVendorError: String;
  LastVendorVerificationDiagnostic: String;
  VendorDownloadPolicyError: String;
  InstalledRuntimeQuiesced: Boolean;

const
  VendorUninstallKey = 'Software\Microsoft\Windows\CurrentVersion\Uninstall';
  VendorDisplayName = 'Grok Bot 0.24.0';

function GetVendorRoot(Param: String): String;
begin
  if VendorCopyRoot <> '' then
    Result := VendorCopyRoot
  else
    Result := VerifiedVendorRoot;
end;

function GetVendorInstallerSizeBytes: Int64;
begin
  Result := {#VendorInstallerSize};
end;

function OnVendorDownloadProgress(const Url, Filename: String;
  const Progress, ProgressMax: Int64): Boolean;
begin
  Result := False;
  if Progress < 0 then
  begin
    VendorDownloadPolicyError := 'The official Grok Bot download reported an invalid byte count and was stopped before verification.';
    Exit;
  end;
  if (ProgressMax > 0) and
     (ProgressMax <> GetVendorInstallerSizeBytes) then
  begin
    VendorDownloadPolicyError := 'The official Grok Bot download size did not match the pinned {#VendorInstallerSize}-byte installer and was stopped before verification.';
    Exit;
  end;
  if Progress > GetVendorInstallerSizeBytes then
  begin
    VendorDownloadPolicyError := 'The official Grok Bot download exceeded the pinned {#VendorInstallerSize}-byte limit and was stopped before verification.';
    Exit;
  end;
  Result := True;
end;

procedure InitializeWizard;
begin
  InstallExitCode := 0;
  RequestedVendorRoot := Trim(ExpandConstant('{param:GROKBOTDIR|}'));
  VendorChoicePage := CreateInputOptionPage(
    wpSelectDir,
    'Grok Bot frontend',
    'Choose how Setup obtains the required third-party frontend.',
    'Setup always reuses an exact Grok Bot 0.24.0 installation when one is available and never modifies it. Otherwise you can authorize Setup to download the exact separate 119 MiB per-user installer directly from downloads.cursor.com, verify its pinned SHA-256 and Anysphere signature, and install it as a separate vendor app. That app remains installed if Open Bot Setup fails, is canceled, or Open Bot is later uninstalled. Cursor Terms of Service and Privacy Policy apply: https://cursor.com/terms-of-service and https://cursor.com/privacy.',
    True,
    False
  );
  VendorChoicePage.Add('I authorize Setup to download and silently install the separate, pinned 119 MiB official Grok Bot 0.24.0 user app from downloads.cursor.com if no exact installed copy is found.');
  VendorChoicePage.Add('Never download or install it; continue only with an exact existing Grok Bot 0.24.0 installation.');
  VendorChoicePage.SelectedValueIndex := -1;

  DownloadPage := CreateDownloadPage(
    'Downloading official Grok Bot 0.24.0',
    'The vendor installer is downloaded directly from downloads.cursor.com and is not contained in Open Bot.',
    @OnVendorDownloadProgress
  );
  DownloadPage.ShowBaseNameInsteadOfUrl := True;
  VendorProgressPage := CreateOutputMarqueeProgressPage(
    'Preparing Grok Bot 0.24.0',
    'Verifying and installing the separate vendor application.'
  );
end;

procedure EnsureIntegrityFilesExtracted;
begin
  if IntegrityFilesExtracted then
    Exit;
  ExtractTemporaryFile('Verify-GrokBotInstaller.ps1');
  ExtractTemporaryFile('Verify-GrokBotRuntime.ps1');
  ExtractTemporaryFile('Prepare-VendorRuntimeAlias.ps1');
  ExtractTemporaryFile('grok-bot-0.24.0-windows-x64.manifest.json');
  ExtractTemporaryFile('Disable-Always-On.ps1');
  IntegrityFilesExtracted := True;
end;

function NormalizeCandidate(Value: String): String;
begin
  Value := Trim(Value);
  if (Length(Value) >= 2) and (Value[1] = '"') and
     (Value[Length(Value)] = '"') then
  begin
    Delete(Value, Length(Value), 1);
    Delete(Value, 1, 1);
    Value := Trim(Value);
  end;
  if (Value = '') or (Pos('"', Value) > 0) or (Pos('\\', Value) = 1) then
  begin
    Result := '';
    Exit;
  end;
  Result := RemoveBackslashUnlessRoot(ExpandFileName(Value));
end;

function CandidateFromCommandLine(Value: String): String;
var
  QuoteAt: Integer;
  SpaceAt: Integer;
  ExecutablePath: String;
begin
  Result := '';
  Value := Trim(Value);
  if Value = '' then
    Exit;
  if Value[1] = '"' then
  begin
    Delete(Value, 1, 1);
    QuoteAt := Pos('"', Value);
    if QuoteAt = 0 then
      Exit;
    ExecutablePath := Copy(Value, 1, QuoteAt - 1);
  end
  else
  begin
    SpaceAt := Pos(' ', Value);
    if SpaceAt = 0 then
      ExecutablePath := Value
    else
      ExecutablePath := Copy(Value, 1, SpaceAt - 1);
  end;
  Result := NormalizeCandidate(ExtractFileDir(ExecutablePath));
end;

function VerifyVendorCandidate(Candidate: String): Boolean;
var
  ResultCode: Integer;
  Parameters: String;
  DiagnosticPath: String;
  DiagnosticText: AnsiString;
begin
  Result := False;
  LastVendorVerificationDiagnostic := '';
  Candidate := NormalizeCandidate(Candidate);
  if (Candidate = '') or (not DirExists(Candidate)) then
    Exit;
  DiagnosticPath := ExpandConstant('{tmp}\OpenBot-vendor-verification.txt');
  DeleteFile(DiagnosticPath);
  Parameters := '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' +
    ExpandConstant('{tmp}\Verify-GrokBotRuntime.ps1') + '" -InstallRoot "' + Candidate +
    '" -ManifestPath "' + ExpandConstant('{tmp}\grok-bot-0.24.0-windows-x64.manifest.json') +
    '" -DiagnosticPath "' + DiagnosticPath + '"';
  if Exec(
    ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'),
    Parameters,
    ExpandConstant('{tmp}'),
    SW_HIDE,
    ewWaitUntilTerminated,
    ResultCode
  ) and (ResultCode = 0) then
  begin
    VerifiedVendorRoot := Candidate;
    Result := True;
  end;
  if (not Result) and LoadStringFromFile(DiagnosticPath, DiagnosticText) then
    LastVendorVerificationDiagnostic := Copy(Trim(String(DiagnosticText)), 1, 1024);
  DeleteFile(DiagnosticPath);
end;

function RegistryCandidate(RootKey: Integer; Subkey: String): String;
var
  InstallLocation: String;
  UninstallString: String;
  DisplayIcon: String;
  CommaAt: Integer;
begin
  Result := '';
  if RegQueryStringValue(RootKey, Subkey, 'InstallLocation', InstallLocation) and
     (NormalizeCandidate(InstallLocation) <> '') then
  begin
    Result := NormalizeCandidate(InstallLocation);
    Exit;
  end;
  if RegQueryStringValue(RootKey, Subkey, 'UninstallString', UninstallString) then
  begin
    Result := CandidateFromCommandLine(UninstallString);
    if Result <> '' then
      Exit;
  end;
  if RegQueryStringValue(RootKey, Subkey, 'DisplayIcon', DisplayIcon) then
  begin
    CommaAt := Pos(',', DisplayIcon);
    if CommaAt > 0 then
      DisplayIcon := Copy(DisplayIcon, 1, CommaAt - 1);
    Result := CandidateFromCommandLine(DisplayIcon);
  end;
end;

function FindVendorInRegistry(RootKey: Integer): Boolean;
var
  Names: TArrayOfString;
  Index: Integer;
  Subkey: String;
  DisplayName: String;
  DisplayVersion: String;
begin
  Result := False;
  if not RegGetSubkeyNames(RootKey, VendorUninstallKey, Names) then
    Exit;
  for Index := 0 to GetArrayLength(Names) - 1 do
  begin
    Subkey := VendorUninstallKey + '\' + Names[Index];
    DisplayName := '';
    DisplayVersion := '';
    RegQueryStringValue(RootKey, Subkey, 'DisplayName', DisplayName);
    RegQueryStringValue(RootKey, Subkey, 'DisplayVersion', DisplayVersion);
    if ((CompareText(Trim(DisplayName), VendorDisplayName) = 0) or
        ((Pos('GROK BOT', Uppercase(Trim(DisplayName))) = 1) and
         (CompareText(Trim(DisplayVersion), '{#VendorVersion}') = 0))) and
       VerifyVendorCandidate(RegistryCandidate(RootKey, Subkey)) then
    begin
      Result := True;
      Exit;
    end;
  end;
end;

function HasPerUserVendorInRegistry(RootKey: Integer): Boolean;
var
  Names: TArrayOfString;
  Index: Integer;
  Subkey: String;
  DisplayName: String;
begin
  Result := False;
  if not RegGetSubkeyNames(RootKey, VendorUninstallKey, Names) then
    Exit;
  for Index := 0 to GetArrayLength(Names) - 1 do
  begin
    Subkey := VendorUninstallKey + '\' + Names[Index];
    DisplayName := '';
    RegQueryStringValue(RootKey, Subkey, 'DisplayName', DisplayName);
    if Pos('GROK BOT', Uppercase(Trim(DisplayName))) = 1 then
    begin
      Result := True;
      Exit;
    end;
  end;
end;

function HasConflictingPerUserVendor: Boolean;
begin
  Result := HasPerUserVendorInRegistry(HKCU64) or
    HasPerUserVendorInRegistry(HKCU32) or
    DirExists(ExpandConstant('{localappdata}\Programs\Grok Bot')) or
    DirExists(ExpandConstant('{localappdata}\Programs\grok-bot'));
end;

function FindExactVendorRoot: Boolean;
begin
  Result := False;
  EnsureIntegrityFilesExtracted;
  if RequestedVendorRoot <> '' then
  begin
    Result := VerifyVendorCandidate(RequestedVendorRoot);
    if not Result then
    begin
      LastVendorError := 'The /GROKBOTDIR folder is not the exact supported, signed Grok Bot 0.24.0 Windows x64 installation.';
      if (LastVendorVerificationDiagnostic <> '') and
         (CompareText(LastVendorVerificationDiagnostic, 'ok') <> 0) then
        LastVendorError := LastVendorError + #13#10 + #13#10 +
          'Verifier: ' + LastVendorVerificationDiagnostic;
    end;
    Exit;
  end;

  if FindVendorInRegistry(HKCU64) then
  begin
    Result := True;
    Exit;
  end;
  if FindVendorInRegistry(HKCU32) then
  begin
    Result := True;
    Exit;
  end;
  if FindVendorInRegistry(HKLM64) then
  begin
    Result := True;
    Exit;
  end;
  if FindVendorInRegistry(HKLM32) then
  begin
    Result := True;
    Exit;
  end;
  if VerifyVendorCandidate(ExpandConstant('{localappdata}\Programs\Grok Bot')) then
  begin
    Result := True;
    Exit;
  end;
  if VerifyVendorCandidate(ExpandConstant('{localappdata}\Programs\grok-bot')) then
  begin
    Result := True;
    Exit;
  end;
  Result := VerifyVendorCandidate(ExpandConstant('{commonpf}\Grok Bot'));
end;

function BootstrapAllowed: Boolean;
begin
  if WizardSilent then
    Result := CompareText(Trim(ExpandConstant('{param:BOOTSTRAPGROKBOT|0}')), '1') = 0
  else
    Result := VendorChoicePage.SelectedValueIndex = 0;
end;

function DownloadAndVerifyVendorInstaller: Boolean;
var
  ResultCode: Integer;
  Parameters: String;
  DownloadedBytes: Int64;
  DownloadedFileSize: Int64;
  DownloadedInstallerPath: String;
  VerifyAttempt: Integer;
  VerifyStarted: Boolean;
  VerifyDiagnostic: AnsiString;
begin
  Result := False;
  VendorDownloadPolicyError := '';
  DownloadedBytes := -1;
  DownloadPage.Clear;
  DownloadPage.Add(
    '{#VendorInstallerURL}',
    '{#VendorInstallerName}',
    Lowercase('{#VendorInstallerSHA256}')
  );
  if not WizardSilent then
    DownloadPage.Show;
  try
    try
      DownloadedBytes := DownloadPage.Download;
    except
      if DownloadPage.AbortedByUser then
        LastVendorError := 'The official Grok Bot download was canceled.'
      else if VendorDownloadPolicyError <> '' then
        LastVendorError := VendorDownloadPolicyError
      else
        LastVendorError := 'The official Grok Bot download failed: ' + GetExceptionMessage;
      Exit;
    end;
  finally
    if not WizardSilent then
      DownloadPage.Hide;
  end;

  DownloadedInstallerPath := ExpandConstant('{tmp}\{#VendorInstallerName}');
  if not FileSize64(DownloadedInstallerPath, DownloadedFileSize) then
  begin
    LastVendorError := 'The official Grok Bot download did not produce a readable installer and was stopped before verification.';
    Exit;
  end;

  if DownloadedFileSize <> GetVendorInstallerSizeBytes then
  begin
    LastVendorError := 'The official Grok Bot download produced a file that did not match the pinned {#VendorInstallerSize}-byte installer and was stopped before verification.';
    Exit;
  end;

  { Inno returns zero when this exact hash-verified file is already present in
    the current Setup session. This is the normal retry/cache-hit result. }
  if (DownloadedBytes <> GetVendorInstallerSizeBytes) and
     (DownloadedBytes <> 0) then
  begin
    LastVendorError := 'The official Grok Bot download returned an unexpected byte count and was stopped before verification.';
    Exit;
  end;

  Parameters := '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' +
    ExpandConstant('{tmp}\Verify-GrokBotInstaller.ps1') + '" -InstallerPath "' +
    DownloadedInstallerPath + '" -DiagnosticPath "' +
    ExpandConstant('{tmp}\grok-installer-verification.txt') + '"';
  VerifyStarted := False;
  ResultCode := -1;
  for VerifyAttempt := 1 to 3 do
  begin
    VerifyStarted := Exec(
      ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'),
      Parameters,
      ExpandConstant('{tmp}'),
      SW_HIDE,
      ewWaitUntilTerminated,
      ResultCode
    );
    if not VerifyStarted then
    begin
      LastVendorError := 'Could not start the pinned Grok Bot installer integrity check.';
      Exit;
    end;
    if ResultCode = 0 then
      Break;
    if VerifyAttempt < 3 then
      Sleep(1000);
  end;
  if ResultCode <> 0 then
  begin
    VerifyDiagnostic := '';
    LoadStringFromFile(
      ExpandConstant('{tmp}\grok-installer-verification.txt'),
      VerifyDiagnostic
    );
    LastVendorError := 'The downloaded Grok Bot installer failed its pinned size, SHA-256, version, or Authenticode signer check and was not executed.';
    if VerifyDiagnostic <> '' then
      LastVendorError := LastVendorError + ' ' + VerifyDiagnostic;
    Exit;
  end;
  Result := True;
end;

function InstallVendorDependency: Boolean;
var
  ResultCode: Integer;
begin
  Result := False;
  if HasConflictingPerUserVendor then
  begin
    LastVendorError := 'A per-user Grok Bot installation or install folder is already present, but it is not the exact supported 0.24.0 tree. Setup will not repair, overwrite, update, or downgrade it. Manage that separate app yourself, then rerun Setup with an exact 0.24.0 tree or /GROKBOTDIR="folder".';
    Exit;
  end;

  if not WizardSilent then
  begin
    VendorProgressPage.SetText(
      'Installing the verified official Grok Bot 0.24.0 user app...',
      'This separate vendor application remains installed if Open Bot Setup is later canceled or fails.'
    );
    VendorProgressPage.Show;
    VendorProgressPage.Animate;
  end;
  try
    if not ExecAsOriginalUser(
      ExpandConstant('{tmp}\{#VendorInstallerName}'),
      '/S /currentuser',
      ExpandConstant('{tmp}'),
      SW_HIDE,
      ewWaitUntilTerminated,
      ResultCode
    ) then
    begin
      LastVendorError := 'Could not start the verified official Grok Bot 0.24.0 user installer.';
      Exit;
    end;
  finally
    if not WizardSilent then
      VendorProgressPage.Hide;
  end;
  if ResultCode <> 0 then
  begin
    LastVendorError := Format('The official Grok Bot 0.24.0 user installer failed (exit code %d). Any separate vendor files it created are not managed or removed by Open Bot Setup.', [ResultCode]);
    Exit;
  end;
  VendorInstalledBySetup := True;
  Result := True;
end;

function PrepareVendorDependency: Boolean;
begin
  Result := False;
  LastVendorError := '';
  if VendorPrepared then
  begin
    Result := True;
    Exit;
  end;
  if FindExactVendorRoot then
  begin
    VendorPrepared := True;
    Result := True;
    Exit;
  end;
  if RequestedVendorRoot <> '' then
    Exit;
  if not BootstrapAllowed then
  begin
    LastVendorError := 'No exact Grok Bot 0.24.0 installation was found and downloading it was not authorized. Interactive Setup can authorize the vendor-hosted download; silent Setup requires /BOOTSTRAPGROKBOT=1.';
    Exit;
  end;
  if HasConflictingPerUserVendor then
  begin
    LastVendorError := 'A per-user Grok Bot installation or install folder is already present, but it is not the exact supported 0.24.0 tree. Setup will not repair, overwrite, update, or downgrade it. Manage that separate app yourself, then rerun Setup with an exact 0.24.0 tree or /GROKBOTDIR="folder".';
    Exit;
  end;
  if not DownloadAndVerifyVendorInstaller then
    Exit;
  if not InstallVendorDependency then
    Exit;
  if not FindExactVendorRoot then
  begin
    LastVendorError := 'The separate Grok Bot installer returned success, but Setup could not locate and fully verify the exact 0.24.0 installed tree. The separate vendor installation was not rolled back.';
    Exit;
  end;
  VendorPrepared := True;
  Result := True;
end;

procedure InvalidateInteractiveVendorChoiceCache;
begin
  VendorPrepared := False;
  VerifiedVendorRoot := '';
end;

function PrepareVendorDependencyAndRecordExitCode: Boolean;
begin
  Result := PrepareVendorDependency;
  if Result then
    InstallExitCode := 0
  else
    InstallExitCode := 7;
end;

function GetCustomSetupExitCode: Integer;
begin
  Result := InstallExitCode;
end;

function StopInstalledOpenBotForUpgrade: Boolean;
var
  ResultCode: Integer;
  Parameters: String;
  ScriptPath: String;
begin
  Result := True;
  if InstalledRuntimeQuiesced then
    Exit;
  EnsureIntegrityFilesExtracted;
  ScriptPath := ExpandConstant('{tmp}\Disable-Always-On.ps1');
  Parameters := '-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "' +
    ScriptPath + '" -InstallRoot "' + ExpandConstant('{app}') + '"';
  if not Exec(
    ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'),
    Parameters,
    ExpandConstant('{tmp}'),
    SW_HIDE,
    ewWaitUntilTerminated,
    ResultCode
  ) then
  begin
    LastVendorError := 'Setup could not start the Open Bot upgrade shutdown step. Close Open Bot and try again.';
    Result := False;
    Exit;
  end;
  if ResultCode <> 0 then
  begin
    LastVendorError := Format('Open Bot could not stop its Always On worker before the upgrade (exit code %d). Close Open Bot and try again.', [ResultCode]);
    Result := False;
    Exit;
  end;
  InstalledRuntimeQuiesced := True;
end;

procedure RemoveVendorCopyAlias;
var
  ResultCode: Integer;
  Parameters: String;
begin
  if VendorCopyRoot = '' then
    Exit;
  Parameters := '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' +
    ExpandConstant('{tmp}\Prepare-VendorRuntimeAlias.ps1') +
    '" -TargetPathFile "' + VendorTargetPathFile +
    '" -AliasPathFile "' + VendorAliasPathFile + '" -Remove';
  if not Exec(
    ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'),
    Parameters,
    ExpandConstant('{tmp}'),
    SW_HIDE,
    ewWaitUntilTerminated,
    ResultCode
  ) or (ResultCode <> 0) then
    Log('Open Bot Setup could not safely remove its temporary vendor runtime drive alias: ' + VendorCopyRoot);
  VendorCopyRoot := '';
end;

function PrepareVendorCopySource: Boolean;
var
  ResultCode: Integer;
  Parameters: String;
  AliasText: AnsiString;
begin
  Result := False;
  if VendorCopyRoot <> '' then
  begin
    Result := True;
    Exit;
  end;
  if VerifiedVendorRoot = '' then
  begin
    LastVendorError := 'Setup lost the verified Grok Bot runtime path before copying files.';
    InstallExitCode := 8;
    Exit;
  end;
  EnsureIntegrityFilesExtracted;
  VendorTargetPathFile := ExpandConstant('{tmp}\OpenBot-verified-vendor-root.txt');
  VendorAliasPathFile := ExpandConstant('{tmp}\OpenBot-vendor-alias.txt');
  DeleteFile(VendorTargetPathFile);
  DeleteFile(VendorAliasPathFile);
  if not SaveStringToFile(VendorTargetPathFile, VerifiedVendorRoot, False) then
  begin
    LastVendorError := 'Setup could not prepare the verified Grok Bot runtime for copying.';
    InstallExitCode := 8;
    Exit;
  end;
  Parameters := '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' +
    ExpandConstant('{tmp}\Prepare-VendorRuntimeAlias.ps1') +
    '" -TargetPathFile "' + VendorTargetPathFile +
    '" -AliasPathFile "' + VendorAliasPathFile + '"';
  if not Exec(
    ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'),
    Parameters,
    ExpandConstant('{tmp}'),
    SW_HIDE,
    ewWaitUntilTerminated,
    ResultCode
  ) or (ResultCode <> 0) or
     (not LoadStringFromFile(VendorAliasPathFile, AliasText)) then
  begin
    LastVendorError := 'Setup could not create a safe short-path view of the verified Grok Bot runtime.';
    InstallExitCode := 8;
    Exit;
  end;
  VendorCopyRoot := Trim(String(AliasText));
  if (Length(VendorCopyRoot) <> 3) or
     (VendorCopyRoot[2] <> ':') or (VendorCopyRoot[3] <> '\') or
     (not DirExists(VendorCopyRoot)) then
  begin
    RemoveVendorCopyAlias;
    LastVendorError := 'Setup created an invalid short-path view of the verified Grok Bot runtime.';
    InstallExitCode := 8;
    Exit;
  end;
  Result := True;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := '';
  if not PrepareVendorDependencyAndRecordExitCode then
  begin
    Result := LastVendorError;
    Exit;
  end;
  if not PrepareVendorCopySource then
  begin
    Result := LastVendorError;
    Exit;
  end;
  if not StopInstalledOpenBotForUpgrade then
    Result := LastVendorError;
end;

function NextButtonClick(CurPageID: Integer): Boolean;
var
  ExactVendorFound: Boolean;
begin
  Result := True;
  if (CurPageID = VendorChoicePage.ID) and (not WizardSilent) then
  begin
    InvalidateInteractiveVendorChoiceCache;
    if VendorChoicePage.SelectedValueIndex < 0 then
    begin
      LastVendorError := 'Choose whether Setup may download and install the separate vendor app. Nothing will be downloaded until you deliberately select the authorization option.';
      SuppressibleMsgBox(LastVendorError, mbError, MB_OK, IDOK);
      Result := False;
      Exit;
    end;
    if VendorChoicePage.SelectedValueIndex = 1 then
    begin
      LastVendorError := '';
      VendorProgressPage.SetText(
        'Checking the installed Grok Bot 0.24.0 app...',
        'Setup is verifying the complete installed vendor application. No download will occur.'
      );
      VendorProgressPage.Show;
      VendorProgressPage.Animate;
      try
        ExactVendorFound := FindExactVendorRoot;
      finally
        VendorProgressPage.Hide;
      end;
      if not ExactVendorFound then
      begin
        if LastVendorError = '' then
        begin
          if HasConflictingPerUserVendor then
            LastVendorError := 'A per-user Grok Bot installation or install folder is present, but it is not the exact supported 0.24.0 tree. Setup will not repair, overwrite, update, or downgrade it. Manage that separate app yourself, then rerun Setup.'
          else
            LastVendorError := 'Setup did not find an exact, signed Grok Bot 0.24.0 installation. Select the download authorization option to let this one Setup obtain it securely, or cancel Setup and install an exact copy yourself.';
        end;
        SuppressibleMsgBox(LastVendorError, mbError, MB_OK, IDOK);
        Result := False;
        Exit;
      end;
      VendorPrepared := True;
    end;
  end;
  if (CurPageID = wpReady) and (not WizardSilent) then
  begin
    Result := PrepareVendorDependencyAndRecordExitCode;
    if not Result then
      SuppressibleMsgBox(LastVendorError, mbCriticalError, MB_OK, IDOK);
  end;
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  ResultCode: Integer;
  Parameters: String;
begin
  if CurStep = ssPostInstall then
  begin
    RemoveVendorCopyAlias;
    Parameters := '-NoProfile -ExecutionPolicy Bypass -File "' +
      ExpandConstant('{app}\tools\scripts\Install-CodexBot.ps1') +
      '" -InstallRoot "' + ExpandConstant('{app}') + '"';
    if not Exec(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'), Parameters, ExpandConstant('{app}'), SW_HIDE, ewWaitUntilTerminated, ResultCode) then
    begin
      InstallExitCode := 1;
      RaiseException('Could not start the Open Bot installation step.');
    end;
    if ResultCode <> 0 then
    begin
      InstallExitCode := ResultCode;
      if VendorInstalledBySetup then
        RaiseException(Format('Open Bot patching failed (exit code %d). The separately installed official Grok Bot app remains installed and is not rolled back by Open Bot Setup.', [ResultCode]))
      else
        RaiseException(Format('Open Bot patching failed (exit code %d). The separate Grok Bot installation was not changed.', [ResultCode]));
    end;
  end;
end;

procedure DeinitializeSetup;
begin
  RemoveVendorCopyAlias;
end;

function InitializeUninstall(): Boolean;
begin
  Result := True;
  RemoveUserDataOnUninstall := False;
  if not UninstallSilent then
    RemoveUserDataOnUninstall := MsgBox(
      'Also permanently delete Open Bot conversations, account sign-ins, browser profiles, downloads, and local settings?' + #13#10 + #13#10 +
      'Choose No to keep that data for a future reinstall.',
      mbConfirmation,
      MB_YESNO
    ) = IDYES;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  StateRoot: String;
  LocalAppDataRoot: String;
begin
  if (CurUninstallStep = usPostUninstall) and RemoveUserDataOnUninstall then
  begin
    StateRoot := AddBackslash(ExpandConstant('{localappdata}\Open Bot'));
    LocalAppDataRoot := AddBackslash(ExpandConstant('{localappdata}'));
    if Pos(Uppercase(LocalAppDataRoot), Uppercase(StateRoot)) = 1 then
    begin
      if (not DelTree(StateRoot, True, True, True)) or DirExists(StateRoot) then
        MsgBox(
          'Open Bot was uninstalled, but Windows could not delete all local conversations, account sign-ins, browser profiles, downloads, and settings.' + #13#10 + #13#10 +
          'Close programs using this folder and delete it manually:' + #13#10 + StateRoot,
          mbError,
          MB_OK
        );
    end;
  end;
end;
