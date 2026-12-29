Unicode true
RequestExecutionLevel user
SetCompressor /SOLID lzma
SetCompressorDictSize 8
Name "Open Bot"
Caption "Open Bot @VERSION@ Setup"
BrandingText "Open Bot  ·  @VERSION@"
OutFile "@OUT@"
InstallDir "$LOCALAPPDATA\Programs\Open Bot Desktop"
ManifestDPIAware True
VIProductVersion "@VERSION@.0"
VIAddVersionKey /LANG=1033 "ProductName" "Open Bot"
VIAddVersionKey /LANG=1033 "CompanyName" "Open Bot contributors"
VIAddVersionKey /LANG=1033 "FileDescription" "Open Bot for Windows"
VIAddVersionKey /LANG=1033 "LegalCopyright" "Open Bot contributors"
VIAddVersionKey /LANG=1033 "FileVersion" "@VERSION@"
VIAddVersionKey /LANG=1033 "ProductVersion" "@VERSION@"

!include "MUI2.nsh"
!define MUI_ICON "@ICON@"
!define MUI_UNICON "@ICON@"
!define MUI_ABORTWARNING
!define MUI_WELCOMEPAGE_TITLE "Welcome to Open Bot"
!define MUI_WELCOMEPAGE_TEXT "Install Open Bot for your Windows account. Close any running copy of Open Bot Desktop first.$\r$\n$\r$\nThe Grok Bot interface is a separate, optional download during first launch. You can also use a verified local copy. Your conversations stay separate from earlier Windows editions."
!define MUI_FINISHPAGE_RUN "$INSTDIR\Open Bot.exe"
!define MUI_FINISHPAGE_TEXT "Choose your local copy or approve the interface download, then select a model in Open Bot."
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"

Section "Open Bot" main
  SetShellVarContext current
  SetRegView 64
  StrCpy $INSTDIR "$LOCALAPPDATA\Programs\Open Bot Desktop"
  IfFileExists "$INSTDIR\Open Bot.exe" 0 ready
    IfFileExists "$INSTDIR\Uninstall Open Bot.exe" 0 unknown
    ClearErrors
    Rename "$INSTDIR\Open Bot.exe" "$INSTDIR\Open Bot.old"
    IfErrors busy
    Rename "$INSTDIR\Open Bot.old" "$INSTDIR\Open Bot.exe"
    Goto ready
  unknown:
    MessageBox MB_OK|MB_ICONSTOP "The destination contains an unrecognized copy of Open Bot." /SD IDOK
    Abort
  busy:
    MessageBox MB_OK|MB_ICONSTOP "Close Open Bot before updating." /SD IDOK
    Abort
  ready:
  SetOutPath "$INSTDIR"
  File /r "@FILES@/*"
  WriteUninstaller "$INSTDIR\Uninstall Open Bot.exe"
  CreateShortcut "$SMPROGRAMS\Open Bot Desktop.lnk" "$INSTDIR\Open Bot.exe"
  CreateShortcut "$DESKTOP\Open Bot Desktop.lnk" "$INSTDIR\Open Bot.exe"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\OpenBotDesktop" "DisplayName" "Open Bot Desktop"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\OpenBotDesktop" "Publisher" "Open Bot contributors"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\OpenBotDesktop" "DisplayVersion" "@VERSION@"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\OpenBotDesktop" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\OpenBotDesktop" "DisplayIcon" "$INSTDIR\Open Bot.exe"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\OpenBotDesktop" "UninstallString" '"$INSTDIR\Uninstall Open Bot.exe"'
  WriteRegDWORD HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\OpenBotDesktop" "NoModify" 1
  WriteRegDWORD HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\OpenBotDesktop" "NoRepair" 1
SectionEnd

Section "Uninstall"
  SetShellVarContext current
  SetRegView 64
  StrCmp "$INSTDIR" "$LOCALAPPDATA\Programs\Open Bot Desktop" +2 0
  Abort
  Delete "$INSTDIR\Open Bot.exe"
  IfFileExists "$INSTDIR\Open Bot.exe" 0 clear
    MessageBox MB_OK|MB_ICONSTOP "Close Open Bot before uninstalling." /SD IDOK
    Abort
  clear:
  Delete "$SMPROGRAMS\Open Bot Desktop.lnk"
  Delete "$DESKTOP\Open Bot Desktop.lnk"
  DeleteRegKey HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\OpenBotDesktop"
  ; Remove only files we installed. Leave conversations and any user files alone.
@DELETE@
  Delete "$INSTDIR\Uninstall Open Bot.exe"
  RMDir "$INSTDIR"
SectionEnd
