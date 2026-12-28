; DuoDesk-Setup.exe: the app (connect from this PC) and the helper (connect to it)
; in one installer. duo/windows/package.sh makes it.
;
;   DuoDesk-Setup.exe /S                  without questions
;   ... /NOAPP /NOHELPER                  leaves that part out
;   ... /RUSTDESK or /NORUSTDESK          install or update RustDesk, or leave it alone
;
; RustDesk is only installed where there is none. One that is there is left as it
; is, unless its box is ticked.
;
; Two names to keep: RustDesk's code takes itself for installed, with a service,
; if DuoDesk.exe is directly in "Program Files\DuoDesk", or if the uninstall key
; is called "DuoDesk" (platform/windows.rs, is_installed). Hence app\ and DuoDeskSetup.
Unicode true
ManifestDPIAware true
ManifestSupportedOS all
RequestExecutionLevel admin
SetCompressor /SOLID lzma
!include MUI2.nsh
!include x64.nsh
!include WinVer.nsh
!include LogicLib.nsh
!include FileFunc.nsh

!define KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\DuoDeskSetup"
!define PS '"$WINDIR\Sysnative\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File'

Name "DuoDesk"
OutFile "${OUT}"
BrandingText "DuoDesk ${VERSION}"
ShowInstDetails show
ShowUninstDetails show
VIProductVersion "${VERSION}.0.0"
VIAddVersionKey ProductName "DuoDesk"
VIAddVersionKey FileDescription "DuoDesk Setup"
VIAddVersionKey FileVersion "${VERSION}"
VIAddVersionKey LegalCopyright "AGPL-3.0"

!define MUI_ICON "DuoDesk.ico"
!define MUI_UNICON "DuoDesk.ico"
!define MUI_ABORTWARNING
!define MUI_COMPONENTSPAGE_SMALLDESC
!define MUI_COMPONENTSPAGE_TEXT_TOP "DuoDesk connects this PC with your phone and your other computers. Leave it as it is if you're not sure."
!insertmacro MUI_PAGE_COMPONENTS
!insertmacro MUI_PAGE_INSTFILES
!define MUI_FINISHPAGE_NOAUTOCLOSE
!define MUI_FINISHPAGE_TEXT "DuoDesk is ready. You'll find it in the Start menu."
!define MUI_FINISHPAGE_RUN
!define MUI_FINISHPAGE_RUN_TEXT "Open DuoDesk"
!define MUI_FINISHPAGE_RUN_FUNCTION OpenApp
!define MUI_PAGE_CUSTOMFUNCTION_SHOW FinishShow
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE English

; Waits until DuoDesk is closed: its files can't be replaced while it runs.
!macro CLOSED un
Function ${un}Closed
  again:
    ClearErrors
    ${IfNot} ${FileExists} "$INSTDIR\app\DuoDesk.exe"
      Return
    ${EndIf}
    FileOpen $0 "$INSTDIR\app\DuoDesk.exe" a
    ${If} ${Errors}
      MessageBox MB_RETRYCANCEL|MB_ICONEXCLAMATION "DuoDesk is open. Close it, then choose Retry." /SD IDCANCEL IDRETRY again
      SetErrorLevel 2
      Abort "DuoDesk is open, so nothing was changed."
    ${EndIf}
    FileClose $0
FunctionEnd
!macroend
!insertmacro CLOSED ""
!insertmacro CLOSED "un."

Section "-check"
  Call Closed
SectionEnd

Section "Connect from this PC (the DuoDesk app)" APP
  RMDir /r "$INSTDIR\app"
  SetOutPath "$INSTDIR\app"
  File /r "${APPDIR}\*"
  SetOutPath "$INSTDIR"
  File "DuoDesk.ico"
  CreateShortcut "$SMPROGRAMS\DuoDesk.lnk" "$INSTDIR\app\DuoDesk.exe" "" "$INSTDIR\DuoDesk.ico"
SectionEnd

Section "Connect to this PC (from phone or computer)" HELPER
  SetOutPath "$INSTDIR\helper"
  File /x Install.cmd "${HELPERDIR}\*"
SectionEnd

Section "RustDesk" RUSTDESK
SectionEnd

Section "-finish"
  SetOutPath "$INSTDIR"
  WriteUninstaller "$INSTDIR\Uninstall.exe"
  WriteRegStr HKLM "${KEY}" DisplayName "DuoDesk"
  WriteRegStr HKLM "${KEY}" DisplayVersion "${VERSION}"
  WriteRegStr HKLM "${KEY}" DisplayIcon "$INSTDIR\Uninstall.exe"
  WriteRegStr HKLM "${KEY}" Publisher "DuoDesk"
  WriteRegStr HKLM "${KEY}" UninstallString '"$INSTDIR\Uninstall.exe"'
  WriteRegStr HKLM "${KEY}" QuietUninstallString '"$INSTDIR\Uninstall.exe" /S'
  WriteRegDWORD HKLM "${KEY}" NoModify 1
  WriteRegDWORD HKLM "${KEY}" NoRepair 1
  ${GetSize} "$INSTDIR" "/S=0K" $0 $1 $2
  IntFmt $0 "0x%08X" $0
  WriteRegDWORD HKLM "${KEY}" EstimatedSize "$0"
  ${If} ${SectionIsSelected} ${HELPER}
    StrCpy $1 "-SkipRustDesk"
    ${If} ${SectionIsSelected} ${RUSTDESK}
      StrCpy $1 ""
      DetailPrint "Downloading and installing RustDesk and the virtual monitor. This can take some minutes."
    ${Else}
      DetailPrint "Setting up the helper. This can take a minute."
    ${EndIf}
    nsExec::ExecToLog '${PS} "$INSTDIR\helper\install.ps1" $1'
    Pop $0
    ${If} $0 != 0
      SetErrorLevel 3
      MessageBox MB_OK|MB_ICONEXCLAMATION "Connecting to this PC couldn't be set up. The list behind this window says why. Run this installer again to retry." /SD IDOK
      Abort "Connecting to this PC isn't set up."
    ${EndIf}
  ${EndIf}
SectionEnd

LangString APPTEXT ${LANG_ENGLISH} "Puts DuoDesk into the Start menu, for connecting to your other computers."
LangString HELPERTEXT ${LANG_ENGLISH} "Makes this PC work well from your phone: app switcher, keyboard, menus and a screen in the phone's size. Runs in the background."
LangString RUSTDESKTEXT ${LANG_ENGLISH} "Carries the connection to this PC. Needed once. If you already have it, tick this only to update it."
!insertmacro MUI_FUNCTION_DESCRIPTION_BEGIN
  !insertmacro MUI_DESCRIPTION_TEXT ${APP} $(APPTEXT)
  !insertmacro MUI_DESCRIPTION_TEXT ${HELPER} $(HELPERTEXT)
  !insertmacro MUI_DESCRIPTION_TEXT ${RUSTDESK} $(RUSTDESKTEXT)
!insertmacro MUI_FUNCTION_DESCRIPTION_END

Function .onInit
  ${IfNot} ${RunningX64}
  ${OrIfNot} ${AtLeastWin10}
    MessageBox MB_OK|MB_ICONSTOP "DuoDesk needs 64-bit Windows 10 or 11." /SD IDOK
    Abort
  ${EndIf}
  SetRegView 64
  SetShellVarContext all
  StrCpy $INSTDIR "$PROGRAMFILES64\DuoDesk"
  ${If} ${FileExists} "$PROGRAMFILES64\RustDesk\rustdesk.exe"
    !insertmacro UnselectSection ${RUSTDESK}
    SectionSetText ${RUSTDESK} "Update RustDesk (already installed)"
  ${EndIf}
  ${GetParameters} $9
  ClearErrors
  ${GetOptions} $9 "/NOAPP" $0
  ${IfNot} ${Errors}
    !insertmacro UnselectSection ${APP}
  ${EndIf}
  ClearErrors
  ${GetOptions} $9 "/RUSTDESK" $0
  ${IfNot} ${Errors}
    !insertmacro SelectSection ${RUSTDESK}
  ${EndIf}
  ClearErrors
  ${GetOptions} $9 "/NORUSTDESK" $0
  ${IfNot} ${Errors}
    !insertmacro UnselectSection ${RUSTDESK}
  ${EndIf}
  ClearErrors
  ${GetOptions} $9 "/NOHELPER" $0
  ${IfNot} ${Errors}
    !insertmacro UnselectSection ${HELPER}
    !insertmacro UnselectSection ${RUSTDESK}
  ${EndIf}
FunctionEnd

; RustDesk is there for the helper, and installed by its script.
Function .onSelChange
  ${IfNot} ${SectionIsSelected} ${HELPER}
    !insertmacro UnselectSection ${RUSTDESK}
  ${EndIf}
FunctionEnd

Function FinishShow
  ${IfNot} ${FileExists} "$INSTDIR\app\DuoDesk.exe"
    SendMessage $mui.FinishPage.Run ${BM_SETCHECK} ${BST_UNCHECKED} 0
    ShowWindow $mui.FinishPage.Run ${SW_HIDE}
  ${EndIf}
FunctionEnd

; Through the desktop, or it would run with the installer's administrator rights.
Function OpenApp
  Exec '"$WINDIR\explorer.exe" "$SMPROGRAMS\DuoDesk.lnk"'
FunctionEnd

Function un.onInit
  SetRegView 64
  SetShellVarContext all
FunctionEnd

Section "Uninstall"
  Call un.Closed
  ${If} ${FileExists} "$INSTDIR\helper\install.ps1"
    nsExec::ExecToLog '${PS} "$INSTDIR\helper\install.ps1" -Uninstall'
    Pop $0
    ${If} $0 != 0
      SetErrorLevel 3
      Abort "The helper couldn't be removed. Restart the PC and try again."
    ${EndIf}
  ${EndIf}
  Delete "$SMPROGRAMS\DuoDesk.lnk"
  RMDir /r "$INSTDIR\app"
  RMDir /r "$INSTDIR\helper"
  Delete "$INSTDIR\DuoDesk.ico"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
  DeleteRegKey HKLM "${KEY}"
  DetailPrint "RustDesk and DuoDesk's settings are still there."
SectionEnd
