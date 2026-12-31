<#
.SYNOPSIS
    Windows 11 スタートの推奨設定を適用するスクリプト
.DESCRIPTION
    設定アプリ ＞ 個人用設定 ＞ スタート の各項目をレジストリ経由で変更します。
    ピン留めの全削除・おすすめの非表示・電源ボタン横のフォルダー・
    モバイルデバイス欄・すべてのアプリの表示形式・Web 検索結果を扱います。
    設定後にスタートと explorer.exe を再起動して反映します。
.NOTES
    対象: Windows 11 25H2 / 26H2 以降の新しいスタート
    ポリシーキーへの書き込みがあるため、管理者権限が必要です。
#>

# 共通ライブラリの読み込み
. "$PSScriptRoot\ClassLibrary\Logger.ps1"
. "$PSScriptRoot\ClassLibrary\CommonUtil.ps1"

# レジストリパスの定義
$StartPath     = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Start"
$PhoneLinkPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Start\Companions\Microsoft.YourPhone_8wekyb3d8bbwe"
$AdvancedPath  = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"
$PolicyPath    = "HKCU:\Software\Policies\Microsoft\Windows\Explorer"

# ピン留めの保存先ファイル
$PinsFile = "$env:LOCALAPPDATA\Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState\start2.bin"

# 失敗した項目の数
$script:FailedCount = 0

# レジストリ値を設定し、失敗した場合は件数を数える
function Set-StartValue([string]$Path, [string]$Name, $Value, [string]$Type) {
    if (-not [CommonUtil]::SetRegistryValue($Path, $Name, $Value, $Type)) {
        $script:FailedCount++
    }
}

[CommonUtil]::RequireAdmin()

[Logger]::Info("===== スタートの設定を変更しています... =====")

# === ピン留め済みアプリをすべて削除 ===
# 空のピン留め一覧をポリシー [スタート ピンの構成] で適用する。
# applyOnce = true:1 回だけ適用 (その後に自分でピン留めしたものは残る) / false:サインインのたびに適用
$canClearPins = $true
if (Test-Path $PinsFile) {
    $backupFile = "$PinsFile.$(Get-Date -Format 'yyyyMMdd_HHmmss').bak"
    try {
        Copy-Item -Path $PinsFile -Destination $backupFile -ErrorAction Stop
        [Logger]::Write("現在のピン留めをバックアップしました: $backupFile")
    } catch {
        [Logger]::Error("ピン留めのバックアップに失敗したため、ピン留めの削除を中止します: $_")
        $canClearPins = $false
        $script:FailedCount++
    }
}
if ($canClearPins) {
    Set-StartValue $PolicyPath "ConfigureStartPinsJSON" '{"applyOnce":true,"pinnedList":[]}' "ExpandString"
    # 0:無効, 1:有効
    Set-StartValue $PolicyPath "ConfigureStartPins" 1 "DWord"
}

# === おすすめ (最近) ===
# [おすすめ] セクション (ポリシー)
# 0:表示, 1:非表示
Set-StartValue $PolicyPath "HideRecommendedSection" 1 "DWord"

# ヒント、ショートカット、新しいアプリなどのおすすめ
# 0:非表示, 1:表示
Set-StartValue $AdvancedPath "Start_IrisRecommendations" 0 "DWord"

# ※ Start_TrackDocs (最近使用したファイル) は変更しない。
#    0 にするとエクスプローラーの [最近使用したファイル] とジャンプ リストの履歴も止まり、
#    Set-ExplorerConfig.ps1 の ShowRecent = 1 と矛盾するため。

# === アプリの一覧 ===
# 最近追加したアプリ
# 0:非表示, 1:表示
# ※ [おすすめ] セクションを非表示にしているため、画面に出ない場合があります。
Set-StartValue $StartPath "ShowRecentList" 1 "DWord"

# 最も使用するアプリ
# 0:非表示, 1:表示
Set-StartValue $StartPath "ShowFrequentList" 0 "DWord"

# [すべて] の表示形式
# 0:カテゴリ, 1:グリッド, 2:リスト
Set-StartValue $StartPath "AllAppsViewMode" 2 "DWord"

# === 電源ボタンの横に表示するフォルダー ===
# 1 項目 = 16 バイト。複数表示する場合は続けて並べる。
# ここに書いた項目だけが表示される (既存の選択は置き換わる)。
[byte[]]$visiblePlaces = @(
    0x86, 0x08, 0x73, 0x52, 0xAA, 0x51, 0x43, 0x42, 0x9F, 0x7B, 0x27, 0x76, 0x58, 0x46, 0x59, 0xD4  # 設定
)
Set-StartValue $StartPath "VisiblePlaces" $visiblePlaces "Binary"

# === モバイルデバイス ===
# スタートの横に出るモバイルデバイス (スマートフォン連携) の欄
# 0:非表示, 1:表示
Set-StartValue $PhoneLinkPath "IsEnabled" 0 "DWord"

# === 通知・検索 ===
# アカウント関連の通知
# 0:非表示, 1:表示
Set-StartValue $AdvancedPath "Start_AccountNotifications" 0 "DWord"

# 検索の Web 候補
# 0:表示, 1:非表示
# ※ エクスプローラーの検索ボックスに出る過去の検索候補も表示されなくなります。
Set-StartValue $PolicyPath "DisableSearchBoxSuggestions" 1 "DWord"

[Logger]::Info("スタート設定の変更が完了しました。")

# --- 設定反映 (スタートとエクスプローラーの再起動) ---
# スタートのプロセスは、次にスタートを開いたときなどに自動で起動する
Stop-Process -Name StartMenuExperienceHost -Force -ErrorAction SilentlyContinue
[CommonUtil]::RestartExplorer()

Start-Sleep -Seconds 2
if ($script:FailedCount -eq 0) {
    [Logger]::Success("===== スタート設定の適用処理が完了しました =====")
} else {
    [Logger]::Warning("===== スタート設定の適用処理が終了しました (失敗: $($script:FailedCount) 件) =====")
}
[Logger]::Info("ピン留めが残っている場合は、サインインし直すと反映されることがあります。")
