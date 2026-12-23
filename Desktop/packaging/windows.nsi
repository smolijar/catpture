Target amd64-unicode
Unicode true
!include "MUI2.nsh"
!include "LogicLib.nsh"
!define app "Catpture"
!define uninstall "Software\Microsoft\Windows\CurrentVersion\Uninstall\Catpture"
Name "Catpture"
OutFile "${OUT}/assets/Catpture-windows-x64-setup.exe"
InstallDir "$LOCALAPPDATA\Programs\Catpture"
InstallDirRegKey HKCU "${uninstall}" "InstallLocation"
RequestExecutionLevel user
SetCompressor /SOLID lzma
VIProductVersion "${VERSION}.0"
VIAddVersionKey "ProductName" "Catpture"
VIAddVersionKey "FileDescription" "Catpture Setup"
VIAddVersionKey "FileVersion" "${VERSION}"
VIAddVersionKey "LegalCopyright" "Catpture contributors"
!define MUI_ABORTWARNING
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!define MUI_FINISHPAGE_RUN "$INSTDIR\Catpture.exe"
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"

!macro CheckClosed
  System::Call 'kernel32::OpenMutexW(i 0x100000, i 0, w "Local\Catpture.Desktop") p.r0'
  ${If} $0 != 0
    System::Call 'kernel32::CloseHandle(p r0)'
    MessageBox MB_OK|MB_ICONEXCLAMATION "Quit Catpture before continuing." /SD IDOK
    SetErrorLevel 1
    Abort
  ${EndIf}
!macroend

Section "Catpture"
  !insertmacro CheckClosed
  SetShellVarContext current
  SetOutPath "$INSTDIR"
  File "${OUT}/win/Catpture.exe"
  File "${OUT}/win/*.dll"
  File "${OUT}/win/*.txt"
  WriteUninstaller "$INSTDIR\Uninstall.exe"
  CreateShortcut "$SMPROGRAMS\Catpture.lnk" "$INSTDIR\Catpture.exe"
  WriteRegStr HKCU "${uninstall}" "DisplayName" "Catpture"
  WriteRegStr HKCU "${uninstall}" "DisplayIcon" "$INSTDIR\Catpture.exe"
  WriteRegStr HKCU "${uninstall}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "${uninstall}" "DisplayVersion" "${VERSION}"
  WriteRegStr HKCU "${uninstall}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegStr HKCU "${uninstall}" "QuietUninstallString" '"$INSTDIR\Uninstall.exe" /S'
  WriteRegDWORD HKCU "${uninstall}" "NoModify" 1
  WriteRegDWORD HKCU "${uninstall}" "NoRepair" 1
SectionEnd

Section "Uninstall"
  !insertmacro CheckClosed
  SetShellVarContext current
  Delete "$SMPROGRAMS\Catpture.lnk"
  DeleteRegKey HKCU "${uninstall}"
  ReadRegStr $0 HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "Catpture"
  ${If} $0 == '"$INSTDIR\Catpture.exe" --background'
    DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "Catpture"
  ${EndIf}
  Delete "$INSTDIR\Catpture.exe"
  Delete "$INSTDIR\wxbase32u_gcc1220_x64.dll"
  Delete "$INSTDIR\wxmsw32u_core_gcc1220_x64.dll"
  Delete "$INSTDIR\libgcc_s_seh-1.dll"
  Delete "$INSTDIR\libstdc++-6.dll"
  Delete "$INSTDIR\libwinpthread-1.dll"
  Delete "$INSTDIR\wxWidgets.txt"
  Delete "$INSTDIR\MinGW.txt"
  Delete "$INSTDIR\GCC.txt"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
SectionEnd
