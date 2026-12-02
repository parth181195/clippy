; Clippy's Windows installer: for this user only, no elevation, as Electron's was. Built by
; package.ps1, which defines NAME, APP_ID, RUN_VALUE, FOLDER, VERSION, EXE, OUT and PLUGINS.

Unicode true
!include "MUI2.nsh"
!include "FileFunc.nsh"
!addplugindir "${PLUGINS}"

!define UNINSTALL "Software\Microsoft\Windows\CurrentVersion\Uninstall\${APP_ID}"
!define RUN "Software\Microsoft\Windows\CurrentVersion\Run"
!define TOAST "Software\Classes\AppUserModelId\${APP_ID}"

Name "${NAME}"
OutFile "${OUT}"
InstallDir "$LOCALAPPDATA\Programs\${FOLDER}"
InstallDirRegKey HKCU "${UNINSTALL}" "InstallLocation"
RequestExecutionLevel user
SetCompressor /SOLID lzma
ShowInstDetails nevershow
ShowUninstDetails nevershow
BrandingText " "

!define MUI_ICON "${ICON}"
!define MUI_UNICON "${ICON}"
!define MUI_FINISHPAGE_RUN "$INSTDIR\clippy.exe"
!define MUI_FINISHPAGE_RUN_TEXT "Run ${NAME}"
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"

; Waits until the installed clippy.exe isn't running. A running exe can be renamed but not opened
; for writing, so this never has to stop anything by name.
!macro WaitForClippy UN
Function ${UN}WaitForClippy
  again:
  IfFileExists "$INSTDIR\clippy.exe" 0 free
  ClearErrors
  FileOpen $0 "$INSTDIR\clippy.exe" a
  IfErrors busy
  FileClose $0
  Goto free
  busy:
  MessageBox MB_RETRYCANCEL|MB_ICONEXCLAMATION "${NAME} is running. Quit it from its tray icon, then press Retry." /SD IDCANCEL IDRETRY again
  SetErrorLevel 1
  Quit
  free:
FunctionEnd
!macroend
!insertmacro WaitForClippy ""
!insertmacro WaitForClippy "un."

Section "Install"
  ; Electron's Clippy, where it installed by default: this takes its place. Its history stays.
  IfFileExists "$INSTDIR\Uninstall Clippy.exe" 0 no_electron
  MessageBox MB_OKCANCEL|MB_ICONINFORMATION "An older Clippy is installed here. It will be replaced; your history and settings are kept.$\n$\nQuit it first if it's running." /SD IDOK IDOK replace
  SetErrorLevel 1
  Quit
  replace:
  ExecWait '"$INSTDIR\Uninstall Clippy.exe" /S /currentuser _?=$INSTDIR'
  Delete "$INSTDIR\Uninstall Clippy.exe"
  no_electron:

  Call WaitForClippy
  SetOutPath "$INSTDIR"
  File "/oname=clippy.exe" "${EXE}"
  WriteUninstaller "$INSTDIR\Uninstall.exe"

  ; The shortcut carries the app's id, so Windows shows its notifications.
  CreateShortCut "$SMPROGRAMS\${NAME}.lnk" "$INSTDIR\clippy.exe"
  WinShell::SetLnkAUMI "$SMPROGRAMS\${NAME}.lnk" "${APP_ID}"
  CreateShortCut "$DESKTOP\${NAME}.lnk" "$INSTDIR\clippy.exe"
  WinShell::SetLnkAUMI "$DESKTOP\${NAME}.lnk" "${APP_ID}"

  WriteRegStr HKCU "${UNINSTALL}" "DisplayName" "${NAME}"
  WriteRegStr HKCU "${UNINSTALL}" "DisplayVersion" "${VERSION}"
  WriteRegStr HKCU "${UNINSTALL}" "DisplayIcon" "$INSTDIR\clippy.exe"
  WriteRegStr HKCU "${UNINSTALL}" "Publisher" "Clippy"
  WriteRegStr HKCU "${UNINSTALL}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "${UNINSTALL}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegStr HKCU "${UNINSTALL}" "QuietUninstallString" '"$INSTDIR\Uninstall.exe" /S'
  WriteRegDWORD HKCU "${UNINSTALL}" "NoModify" 1
  WriteRegDWORD HKCU "${UNINSTALL}" "NoRepair" 1
  ${GetSize} "$INSTDIR" "/S=0K" $0 $1 $2
  IntFmt $0 "0x%08X" $0
  WriteRegDWORD HKCU "${UNINSTALL}" "EstimatedSize" "$0"
SectionEnd

; The history, codes and settings stay.
Section "Uninstall"
  Call un.WaitForClippy
  WinShell::UninstAppUserModelId "${APP_ID}"
  Delete "$SMPROGRAMS\${NAME}.lnk"
  Delete "$DESKTOP\${NAME}.lnk"
  Delete "$INSTDIR\clippy.exe"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
  DeleteRegValue HKCU "${RUN}" "${RUN_VALUE}"
  DeleteRegKey HKCU "${TOAST}"
  DeleteRegKey HKCU "${UNINSTALL}"
SectionEnd
