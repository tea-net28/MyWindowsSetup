#Requires -RunAsAdministrator

<#
.SYNOPSIS
    高速スタートアップを無効にするスクリプト
.DESCRIPTION
    シャットダウン時にカーネルの状態を保存しないようにレジストリ経由で設定し、
    毎回完全にシャットダウンされるようにします。
    コントロール パネルの「高速スタートアップを有効にする」のチェックを外すのと同じ設定です。
.NOTES
    管理者権限が必要です。次回のシャットダウンから有効になります。
    休止状態とスリープの設定は変更しません (Disable-SleepAndHibernation.ps1 で設定します)。
    元に戻すには HiberbootEnabled を 1 に設定してください。
#>

# 共通ライブラリの読み込み
. "$PSScriptRoot\ClassLibrary\Logger.ps1"
. "$PSScriptRoot\ClassLibrary\CommonUtil.ps1"

# レジストリパスの定義
$PowerPath = "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power"

[Logger]::Info("===== 高速スタートアップの設定を変更しています... =====")

# 高速スタートアップ
# 0:無効, 1:有効
$result = [CommonUtil]::SetRegistryValue($PowerPath, "HiberbootEnabled", 0, "DWord")

if ($result) {
    [Logger]::Success("===== 高速スタートアップを無効にしました =====")
    [Logger]::Info("次回のシャットダウンから有効になります")
} else {
    [Logger]::Warning("===== 高速スタートアップを無効にできませんでした。上のエラーを確認してください =====")
}
