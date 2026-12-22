#Requires -RunAsAdministrator

<#
.SYNOPSIS
    BSOD (ブルースクリーン) 発生時に詳細な情報を残すように設定するスクリプト
.DESCRIPTION
    停止コードの詳細表示、自動再起動の停止、メモリダンプの種類と保存数を
    レジストリ経由で設定します。
.NOTES
    管理者権限が必要です。設定の反映には PC の再起動が必要です。
    自動再起動を止めるため、BSOD の発生後は電源ボタンなどで手動で再起動してください。
    Windows 11 24H2 以降の新しい画面では、DisplayParameters を設定しても
    表示が変わらない場合があります。
#>

# 共通ライブラリの読み込み
. "$PSScriptRoot\ClassLibrary\Logger.ps1"
. "$PSScriptRoot\ClassLibrary\CommonUtil.ps1"

# レジストリパスの定義
$CrashControlPath = "HKLM:\SYSTEM\CurrentControlSet\Control\CrashControl"

[Logger]::Info("===== BSOD の設定を変更しています... =====")

# 各設定の成否 (SetRegistryValue の戻り値) を集める
$results = @(
    # === 画面の表示 ===
    # 停止コードのパラメーターを画面に表示する
    # 0:非表示, 1:表示
    [CommonUtil]::SetRegistryValue($CrashControlPath, "DisplayParameters", 1, "DWord")

    # BSOD の発生後に自動で再起動する
    # 0:再起動しない (画面を残す), 1:再起動する
    [CommonUtil]::SetRegistryValue($CrashControlPath, "AutoReboot", 0, "DWord")

    # === メモリダンプ ===
    # ダンプの種類 (保存先の既定: %SystemRoot%\MEMORY.DMP)
    # 0:なし, 1:完全, 2:カーネル, 3:最小, 7:自動
    [CommonUtil]::SetRegistryValue($CrashControlPath, "CrashDumpEnabled", 7, "DWord")

    # 残しておくミニダンプの数 (保存先の既定: %SystemRoot%\Minidump)
    # MEMORY.DMP は毎回上書きされるため、過去の BSOD と比較できるように多めに残す
    [CommonUtil]::SetRegistryValue($CrashControlPath, "MinidumpsCount", 50, "DWord")
)

if ($results -contains $false) {
    [Logger]::Warning("===== 一部の BSOD 設定を適用できませんでした。上のエラーを確認してください =====")
} else {
    [Logger]::Success("===== BSOD の設定が完了しました =====")
    [Logger]::Warning("設定を反映するには PC を再起動してください")
}
