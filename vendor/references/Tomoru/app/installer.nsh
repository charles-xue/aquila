!include "nsDialogs.nsh"
!include "LogicLib.nsh"

Var RemoveData
Var RemoveDataBox

LangString TOMORU_UNINSTALL ${LANG_ENGLISH} "Uninstall Tomoru"
LangString TOMORU_UNINSTALL_CHOOSE ${LANG_ENGLISH} "Choose what else to delete."
LangString TOMORU_REMOVE_DATA ${LANG_ENGLISH} "Also delete settings, subtitle history and downloaded models"
LangString TOMORU_UNINSTALL ${LANG_JAPANESE} "Tomoru のアンインストール"
LangString TOMORU_UNINSTALL_CHOOSE ${LANG_JAPANESE} "ほかに削除するものを選んでください。"
LangString TOMORU_REMOVE_DATA ${LANG_JAPANESE} "設定、字幕の履歴、ダウンロードしたモデルも削除する"
LangString TOMORU_UNINSTALL ${LANG_KOREAN} "Tomoru 제거"
LangString TOMORU_UNINSTALL_CHOOSE ${LANG_KOREAN} "함께 삭제할 항목을 고르세요."
LangString TOMORU_REMOVE_DATA ${LANG_KOREAN} "설정, 자막 기록, 다운로드한 모델도 삭제"
LangString TOMORU_UNINSTALL ${LANG_SIMPCHINESE} "卸载 Tomoru"
LangString TOMORU_UNINSTALL_CHOOSE ${LANG_SIMPCHINESE} "选择还要删除的内容。"
LangString TOMORU_REMOVE_DATA ${LANG_SIMPCHINESE} "同时删除设置、字幕记录和已下载的模型"
LangString TOMORU_UNINSTALL ${LANG_TRADCHINESE} "解除安裝 Tomoru"
LangString TOMORU_UNINSTALL_CHOOSE ${LANG_TRADCHINESE} "選擇還要刪除的內容。"
LangString TOMORU_REMOVE_DATA ${LANG_TRADCHINESE} "同時刪除設定、字幕紀錄和已下載的模型"

!macro customUnPage
  !insertmacro MUI_HEADER_TEXT "$(TOMORU_UNINSTALL)" "$(TOMORU_UNINSTALL_CHOOSE)"
  nsDialogs::Create 1018
  Pop $0
  ${NSD_CreateCheckbox} 0 0 100% 12u "$(TOMORU_REMOVE_DATA)"
  Pop $RemoveDataBox
  ${If} $RemoveData != ${BST_UNCHECKED}
    ${NSD_Check} $RemoveDataBox
  ${EndIf}
  nsDialogs::Show
!macroend

!macro customUnPageLeave
  ${NSD_GetState} $RemoveDataBox $RemoveData
!macroend

!macro customUnInstall
  ${If} $RemoveData == ${BST_CHECKED}
    ExecWait '"$INSTDIR\Tomoru.exe" -remove-data'
  ${EndIf}
!macroend
