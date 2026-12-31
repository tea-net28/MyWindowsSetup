#Requires -RunAsAdministrator

<#
.SYNOPSIS
    電源の設定を変更するスクリプト
.DESCRIPTION
    電源プランを「究極のパフォーマンス」に切り替え、画面オフの時間、
    自動スリープ、電源ボタンとスリープ ボタンの動作、USB の省電力を設定します。
    あわせて休止状態を無効にし、休止状態ファイル (hiberfil.sys) を削除します。
    自動ではスリープしなくなりますが、電源メニューからの手動のスリープは使えます。
.NOTES
    管理者権限が必要です。設定はすぐに反映されます。
    休止状態を無効にすると、高速スタートアップも使えなくなります。
    「究極のパフォーマンス」がない PC では、複製して追加します。

    元に戻すには、管理者権限で次の操作を行ってください。
      1. powercfg /setactive 381b4222-f694-41f0-9685-ff5bb260df2e を実行する (「バランス」に切り替え)
      2. powercfg /hibernate on を実行する
    ※ 「究極のパフォーマンス」の中で変更した値は残りますが、
       「バランス」を使っている間は影響しません。
#>

# 共通ライブラリの読み込み
. "$PSScriptRoot\ClassLibrary\Logger.ps1"

# 電源プランの GUID
$UltimatePlan     = "e59823e5-7161-4150-8cdb-361f8b6088ff"  # 究極のパフォーマンス (Windows 標準)
$UltimatePlanCopy = "b7d3f0a2-5c41-4e8e-9a76-2f1c8d6e4b90"  # 標準のプランがない場合に作る複製 (このスクリプト独自の値)

# USB 設定の GUID (powercfg に別名がないため直接指定する)
$UsbSubgroup         = "2a737441-1930-4402-8d77-b2bebba308a3"
$UsbSelectiveSuspend = "48e6b7a6-50f5-4782-a5d4-53bb8f07e226"

# powercfg を実行し、成否を返す
function Invoke-PowerCfg([string[]]$Arguments) {
    $output = & "$env:SystemRoot\System32\powercfg.exe" @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) {
        [Logger]::Error("powercfg $($Arguments -join ' ') に失敗しました: $output")
        return $false
    }
    return $true
}

# 使用する電源プランの GUID を返す。用意できない場合は $null を返す
function Get-UltimatePlan {
    # プラン名は表示言語によって変わるため、GUID で探す
    $plans = & "$env:SystemRoot\System32\powercfg.exe" /list | Out-String
    foreach ($guid in $UltimatePlan, $UltimatePlanCopy) {
        if ($plans -match $guid) {
            return $guid
        }
    }

    [Logger]::Info("「究極のパフォーマンス」が見つからないため、追加します")
    if (Invoke-PowerCfg @("/duplicatescheme", $UltimatePlan, $UltimatePlanCopy)) {
        return $UltimatePlanCopy
    }
    return $null
}

# 電源プランの値を、電源接続時 (AC) とバッテリー駆動時 (DC) の両方に設定し、それぞれの成否を返す
function Set-PlanValue([string]$Subgroup, [string]$Setting, [int]$Value) {
    Invoke-PowerCfg @("/setacvalueindex", $plan, $Subgroup, $Setting, "$Value")
    Invoke-PowerCfg @("/setdcvalueindex", $plan, $Subgroup, $Setting, "$Value")
}

[Logger]::Info("===== 電源の設定を変更しています... =====")

$plan = Get-UltimatePlan
if (-not $plan) {
    [Logger]::Error("===== 「究極のパフォーマンス」を用意できないため、電源の設定を中止しました =====")
    exit 1
}

# 各設定の成否を集める
$results = @(
    # === 休止状態 ===
    # 休止状態を無効にする (hiberfil.sys も削除される)
    Invoke-PowerCfg @("/hibernate", "off")

    # === 画面・スリープ ===
    # 画面をオフにするまでの時間 (秒)
    # 0:オフにしない
    Set-PlanValue "SUB_VIDEO" "VIDEOIDLE" (15 * 60)

    # スリープするまでの時間 (秒)
    # 0:スリープしない
    Set-PlanValue "SUB_SLEEP" "STANDBYIDLE" 0

    # 休止状態にするまでの時間 (秒)
    # 0:休止状態にしない
    Set-PlanValue "SUB_SLEEP" "HIBERNATEIDLE" 0

    # === ボタン ===
    # 電源ボタンを押したときの動作
    # 0:何もしない, 1:スリープ, 2:休止状態, 3:シャットダウン, 4:ディスプレイの電源を切る
    Set-PlanValue "SUB_BUTTONS" "PBUTTONACTION" 3

    # スリープ ボタンを押したときの動作 (値の意味は電源ボタンと同じ)
    Set-PlanValue "SUB_BUTTONS" "SBUTTONACTION" 0

    # === USB ===
    # USB のセレクティブ サスペンド (使っていない USB 機器の省電力)
    # 0:無効, 1:有効
    Set-PlanValue $UsbSubgroup $UsbSelectiveSuspend 0

    # === 電源プラン ===
    # プランを切り替えて、上の値を反映する
    Invoke-PowerCfg @("/setactive", $plan)
)

if ($results -contains $false) {
    [Logger]::Warning("===== 一部の電源の設定を適用できませんでした。上のエラーを確認してください =====")
} else {
    [Logger]::Success("===== 電源の設定を変更しました =====")
}
