<#
.SYNOPSIS
    Windows 11 タスクバーの推奨設定を適用するスクリプト
.DESCRIPTION
    設定アプリ ＞ 個人用設定 ＞ タスクバー の各項目をレジストリ経由で変更します。
    配置・タスクバー項目の表示/非表示・ボタンの結合・自動的に隠す設定を扱います。
    設定後に explorer.exe を再起動して反映します。
#>

# 共通ライブラリの読み込み
. "$PSScriptRoot\ClassLibrary\Logger.ps1"
. "$PSScriptRoot\ClassLibrary\CommonUtil.ps1"

# レジストリパスの定義
$AdvancedPath    = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"
$SearchPath      = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Search"
$StuckRectsPath  = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StuckRects3"
$DshPolicyPath   = "HKLM:\SOFTWARE\Policies\Microsoft\Dsh"

# タスクバーを自動的に隠すかどうか (true:隠す / false:隠さない)
$AutoHide = $false

[Logger]::Info("===== タスクバーの設定を変更しています... =====")

# === タスクバーの動作: 配置 ===
# タスクバーの配置 (タスクバーの動作)
# 0:左寄せ, 1:中央揃え
[CommonUtil]::SetRegistryValue($AdvancedPath, "TaskbarAl", 0, "DWord")

# === タスクバー項目: 表示/非表示 ===
# 検索
# 0:非表示, 1:検索アイコンのみ, 2:検索ボックス, 3:検索アイコンとラベル
[CommonUtil]::SetRegistryValue($SearchPath, "SearchboxTaskbarMode", 0, "DWord")

# タスクビュー
# 0:非表示, 1:表示
[CommonUtil]::SetRegistryValue($AdvancedPath, "ShowTaskViewButton", 1, "DWord")

# ウィジェット
# 0:非表示, 1:表示
# ※ ニュースと関心事項がポリシー管理されている端末では、この値が OS により
#    ロックされ書き込みが拒否される場合があります (その場合はエラーを記録して継続)。
#    その環境で実際にウィジェットを消すには、後述の Dsh ポリシーで無効化します。
[CommonUtil]::SetRegistryValue($AdvancedPath, "TaskbarDa", 0, "DWord")

# チャット
# 0:非表示, 1:表示
[CommonUtil]::SetRegistryValue($AdvancedPath, "TaskbarMn", 0, "DWord")

# === ウィジェット (ニュースと関心事項) のポリシーによる無効化 ===
# ウィジェットがポリシー管理されている端末では、上記の TaskbarDa を直接書き込めず
# OS にロックされる。機能自体を無効化するにはポリシー本体を設定する。
# HKLM 配下のため管理者権限が必要なので、管理者のときのみ実行する。
# (会社の MDM/Intune 等が同ポリシーを強制している場合は上書きされる可能性あり)
if ([CommonUtil]::IsAdmin()) {
    # 0:ウィジェット(ニュースと関心事項)を無効化, 1:許可
    [CommonUtil]::SetRegistryValue($DshPolicyPath, "AllowNewsAndInterests", 0, "DWord")
    [Logger]::Write("ウィジェットをポリシーで無効化しました (AllowNewsAndInterests=0)")
} else {
    [Logger]::Warning("ウィジェットのポリシー無効化には管理者権限が必要です。スキップしました")
}

# === タスクバーの動作: ボタンの結合・デスクトップ表示 ===
# タスクバー ボタンの結合とラベルの表示 (メインのタスクバー)
# 0:常に結合してラベルを非表示, 1:タスクバーに入りきらない場合のみ結合, 2:結合しない
[CommonUtil]::SetRegistryValue($AdvancedPath, "TaskbarGlomLevel", 0, "DWord")

# タスクバー ボタンの結合とラベルの表示 (他のディスプレイ)
# 0:常に結合してラベルを非表示, 1:タスクバーに入りきらない場合のみ結合, 2:結合しない
[CommonUtil]::SetRegistryValue($AdvancedPath, "MMTaskbarGlomLevel", 0, "DWord")

# タスクバーの端にある [デスクトップを表示] ボタン
# 0:無効, 1:有効
[CommonUtil]::SetRegistryValue($AdvancedPath, "TaskbarSd", 1, "DWord")

# === タスクバーの動作: 自動的に隠す (StuckRects3 のバイナリ操作) ===
# Settings バイナリの 8 バイト目 (インデックス 8) の bit0 が自動非表示フラグ。
# 既存のバイト配列を読み取り、該当ビットのみ変更して書き戻す。
# 配列が取得できない場合はタスクバー破損を避けるためスキップする。
$stuck = [CommonUtil]::GetRegistryValue($StuckRectsPath, "Settings")
if ($null -ne $stuck -and $stuck.Length -gt 8) {
    if ($AutoHide) {
        # bit0 を立てる (自動的に隠す: 有効)
        $stuck[8] = $stuck[8] -bor 0x01
    } else {
        # bit0 を落とす (自動的に隠す: 無効)
        $stuck[8] = $stuck[8] -band 0xFE
    }
    Set-ItemProperty -Path $StuckRectsPath -Name "Settings" -Value $stuck -Type Binary -Force
    $state = if ($AutoHide) { "有効" } else { "無効" }
    [Logger]::Write("タスクバーを自動的に隠す設定: $state")
} else {
    [Logger]::Warning("StuckRects3 の設定値を取得できなかったため、自動非表示の設定をスキップしました")
}

[Logger]::Info("タスクバー設定の変更が完了しました。")

# --- 設定反映 (エクスプローラーの再起動) ---
[CommonUtil]::RestartExplorer()

Start-Sleep -Seconds 2
[Logger]::Success("===== タスクバー設定の適用処理が完了しました =====")
