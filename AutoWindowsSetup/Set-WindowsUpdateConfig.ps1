#Requires -RunAsAdministrator

<#
.SYNOPSIS
    Windows Update の設定を適用するスクリプト
.DESCRIPTION
    更新プログラムの延期、ドライバーの除外、インストール方法、アクティブ時間、
    配信の最適化などを、グループ ポリシーと同じレジストリ値で設定します。
.NOTES
    管理者権限が必要です。設定の反映には PC の再起動が必要です。
    Windows 11 Pro 以上が対象です (Home ではポリシーが効かない場合があります)。

    クリーンインストール後は、LAN や GPU などのドライバーを入れ終えてから実行してください。
    実行後は、Windows Update からドライバーが入らなくなります。
    ただし、セキュリティ更新や機能更新に含まれるドライバーは除外できません。

    ポリシーで設定した項目は、Windows の「設定」からは変更できなくなります。
    元に戻すには、このスクリプトで設定した値を各キーから削除して PC を再起動してください。
#>

# 共通ライブラリの読み込み
. "$PSScriptRoot\ClassLibrary\Logger.ps1"
. "$PSScriptRoot\ClassLibrary\CommonUtil.ps1"

# レジストリパスの定義
$WindowsUpdatePath        = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate"
$AutoUpdatePath           = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU"
$DeliveryOptimizationPath = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization"
$DeviceMetadataPath       = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Device Metadata"

[Logger]::Info("===== Windows Update の設定を変更しています... =====")

# 各設定の成否 (SetRegistryValue の戻り値) を集める
$results = @(
    # === 更新プログラムの延期 ===
    # 機能更新プログラム (年1回の大型更新) を延期する
    # 0:延期しない, 1:延期する / 日数: 0～365
    [CommonUtil]::SetRegistryValue($WindowsUpdatePath, "DeferFeatureUpdates", 1, "DWord")
    [CommonUtil]::SetRegistryValue($WindowsUpdatePath, "DeferFeatureUpdatesPeriodInDays", 365, "DWord")

    # 品質更新プログラム (毎月のセキュリティ更新など) を延期する
    # 0:延期しない, 1:延期する / 日数: 0～30
    [CommonUtil]::SetRegistryValue($WindowsUpdatePath, "DeferQualityUpdates", 1, "DWord")
    [CommonUtil]::SetRegistryValue($WindowsUpdatePath, "DeferQualityUpdatesPeriodInDays", 4, "DWord")

    # === 更新の対象 ===
    # Windows Update からドライバーを入れない
    # 0:ドライバーを含める, 1:除外する
    [CommonUtil]::SetRegistryValue($WindowsUpdatePath, "ExcludeWUDriversInQualityUpdate", 1, "DWord")

    # オプションの更新プログラム (プレビュー版など) を受け取る
    # 0:受け取らない, 1:受け取る (1 の場合は AllowOptionalContent で種類を指定する)
    [CommonUtil]::SetRegistryValue($WindowsUpdatePath, "SetAllowOptionalContent", 0, "DWord")

    # 他の Microsoft 製品 (MSI 版の PowerShell 7 など) も更新する
    # 0:更新しない, 1:更新する
    [CommonUtil]::SetRegistryValue($AutoUpdatePath, "AllowMUUpdateService", 1, "DWord")

    # 接続した機器に関連するメーカー製アプリの自動ダウンロードを防ぐ
    # 0:許可, 1:禁止
    [CommonUtil]::SetRegistryValue($DeviceMetadataPath, "PreventDeviceMetadataFromNetwork", 1, "DWord")

    # === インストールの方法 ===
    # 自動更新を止める (1 だと AUOptions が効かないため、0 を明示する)
    # 0:自動更新を使う, 1:止める
    [CommonUtil]::SetRegistryValue($AutoUpdatePath, "NoAutoUpdate", 0, "DWord")

    # 自動更新の動作
    # 2:ダウンロード前に通知, 3:自動でダウンロードしてインストール前に通知, 4:日時を指定して自動インストール
    [CommonUtil]::SetRegistryValue($AutoUpdatePath, "AUOptions", 3, "DWord")

    # === 再起動 ===
    # アクティブ時間 (この時間帯は更新による自動再起動をしない)
    # 0:ユーザーの設定に従う, 1:下の時刻に固定する / 時刻: 0～23 (最長 18 時間)
    # NoAutoRebootWithLoggedOnUsers を有効にすると、この設定は無効になるので注意
    [CommonUtil]::SetRegistryValue($WindowsUpdatePath, "SetActiveHours", 1, "DWord")
    [CommonUtil]::SetRegistryValue($WindowsUpdatePath, "ActiveHoursStart", 8, "DWord")
    [CommonUtil]::SetRegistryValue($WindowsUpdatePath, "ActiveHoursEnd", 2, "DWord")

    # === 配信の最適化 ===
    # 他のデバイスからのダウンロードを許可する
    # 0:許可しない (Microsoft からのみ), 1:ローカル ネットワーク, 3:インターネット上のデバイスも含む
    [CommonUtil]::SetRegistryValue($DeliveryOptimizationPath, "DODownloadMode", 0, "DWord")
)

if ($results -contains $false) {
    [Logger]::Warning("===== 一部の Windows Update 設定を適用できませんでした。上のエラーを確認してください =====")
} else {
    [Logger]::Success("===== Windows Update の設定が完了しました =====")
    [Logger]::Warning("設定を反映するには PC を再起動してください")
}
