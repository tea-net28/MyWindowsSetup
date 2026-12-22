<#
.SYNOPSIS
    Windows 11 の時計まわりの設定を適用するスクリプト
.DESCRIPTION
    時刻の24時間表記と、タスクバーの時計の秒表示をレジストリ経由で設定します。
    設定後に explorer.exe を再起動して反映します。
.NOTES
    起動中のアプリには、アプリを再起動するまで24時間表記が反映されない場合があります。
#>

# 共通ライブラリの読み込み
. "$PSScriptRoot\ClassLibrary\Logger.ps1"
. "$PSScriptRoot\ClassLibrary\CommonUtil.ps1"

# レジストリパスの定義
$InternationalPath = "HKCU:\Control Panel\International"
$AdvancedPath      = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"

[Logger]::Info("===== 時計の設定を変更しています... =====")

# 各設定の成否 (SetRegistryValue の戻り値) を集める
$results = @(
    # === 24時間表記 ===
    # 時刻の書式 (H:24時間, h:12時間 / 1文字:0埋めなし, 2文字:0埋めあり)
    # 短い形式 (例: 9:05)
    [CommonUtil]::SetRegistryValue($InternationalPath, "sShortTime", "H:mm", "String")

    # 長い形式 (例: 9:05:07)
    [CommonUtil]::SetRegistryValue($InternationalPath, "sTimeFormat", "H:mm:ss", "String")

    # 時刻の表記 (古いアプリ向けの互換用の値)
    # 0:12時間, 1:24時間
    [CommonUtil]::SetRegistryValue($InternationalPath, "iTime", "1", "String")

    # === 秒の表示 ===
    # タスクバーの時計に秒を表示する (Windows 11 22H2 以降の更新で対応)
    # 0:非表示, 1:表示
    [CommonUtil]::SetRegistryValue($AdvancedPath, "ShowSecondsInSystemClock", 1, "DWord")
)

# --- 設定反映 (エクスプローラーの再起動) ---
[CommonUtil]::RestartExplorer()

Start-Sleep -Seconds 2
if ($results -contains $false) {
    [Logger]::Warning("===== 一部の時計設定を適用できませんでした。上のエラーを確認してください =====")
} else {
    [Logger]::Success("===== 時計設定の適用処理が完了しました =====")
}
