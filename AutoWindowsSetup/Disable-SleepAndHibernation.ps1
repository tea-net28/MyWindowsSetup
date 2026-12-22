#Requires -RunAsAdministrator

<#
.SYNOPSIS
    スリープと休止状態を無効にするスクリプト
.DESCRIPTION
    休止状態を無効にして休止状態ファイル (hiberfil.sys) を削除します。
    あわせて自動スリープを止め、スリープ (S1～S3) をポリシーで禁止し、
    電源メニューからスリープと休止状態の項目を消します。
.NOTES
    管理者権限が必要です。設定の反映には PC の再起動が必要です。
    休止状態を無効にすると、高速スタートアップも使えなくなります。
    自動スリープの設定は、現在使用中の電源プランにだけ適用されます。
    モダン スタンバイ (S0) の PC では、手動のスリープを禁止できない場合があります。

    元に戻すには、管理者権限で次の操作を行って PC を再起動してください。
      1. powercfg /hibernate on を実行する
      2. $StandbyPolicyPath のキーから ACSettingIndex と DCSettingIndex を削除する
      3. $FlyoutMenuPath のキーから ShowSleepOption と ShowHibernateOption を削除する
      4. Windows の設定の「電源」で、スリープまでの時間を設定し直す
#>

# 共通ライブラリの読み込み
. "$PSScriptRoot\ClassLibrary\Logger.ps1"
. "$PSScriptRoot\ClassLibrary\CommonUtil.ps1"

# レジストリパスの定義
# ポリシー「スリープ状態 (S1～S3) を許可する」
$StandbyPolicyPath = "HKLM:\SOFTWARE\Policies\Microsoft\Power\PowerSettings\abfc2519-3608-4c2a-94ea-171b0ed546ab"
$FlyoutMenuPath    = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\FlyoutMenuSettings"

# powercfg を実行し、成否を返す
function Invoke-PowerCfg([string[]]$Arguments) {
    $output = & "$env:SystemRoot\System32\powercfg.exe" @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) {
        [Logger]::Error("powercfg $($Arguments -join ' ') に失敗しました: $output")
        return $false
    }
    return $true
}

[Logger]::Info("===== スリープと休止状態の設定を変更しています... =====")

# 各設定の成否を集める
$results = @(
    # === 休止状態 ===
    # 休止状態を無効にする (hiberfil.sys も削除される)
    Invoke-PowerCfg @("/hibernate", "off")

    # === 自動スリープ ===
    # スリープするまでの時間 (分)
    # 0:スリープしない (ac:電源接続時, dc:バッテリー駆動時)
    Invoke-PowerCfg @("/change", "standby-timeout-ac", "0")
    Invoke-PowerCfg @("/change", "standby-timeout-dc", "0")

    # === スリープの禁止 ===
    # スリープ (S1～S3) を許可する (AC:電源接続時, DC:バッテリー駆動時)
    # 0:禁止, 1:許可
    [CommonUtil]::SetRegistryValue($StandbyPolicyPath, "ACSettingIndex", 0, "DWord")
    [CommonUtil]::SetRegistryValue($StandbyPolicyPath, "DCSettingIndex", 0, "DWord")

    # === 電源メニュー ===
    # 電源メニューに項目を表示する
    # 0:非表示, 1:表示
    [CommonUtil]::SetRegistryValue($FlyoutMenuPath, "ShowSleepOption", 0, "DWord")
    [CommonUtil]::SetRegistryValue($FlyoutMenuPath, "ShowHibernateOption", 0, "DWord")
)

if ($results -contains $false) {
    [Logger]::Warning("===== 一部のスリープ・休止状態の設定を適用できませんでした。上のエラーを確認してください =====")
} else {
    [Logger]::Success("===== スリープと休止状態を無効にしました =====")
    [Logger]::Warning("設定を反映するには PC を再起動してください")
}
