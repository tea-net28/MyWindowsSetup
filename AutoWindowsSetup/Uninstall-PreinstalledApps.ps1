<#
.SYNOPSIS
    Windows にプリインストールされている不要なアプリをアンインストールするスクリプト

.DESCRIPTION
    Windows 11 に初期状態で入っているアプリ (いわゆるブロートウェア) のうち、
    不要なものをまとめてアンインストールします。

    削除は以下の 3 階層で行います (先頭の設定フラグで切り替え可能)。
      1. 現在のユーザー       : Remove-AppxPackage            (管理者権限は不要)
      2. 既存の全ユーザー     : Remove-AppxPackage -AllUsers  (管理者権限が必要)
      3. プロビジョニング解除 : Remove-AppxProvisionedPackage (管理者権限が必要)
         → 今後作成する新規ユーザーにもインストールされなくなります

    誤って必要なアプリを削除しないよう $ProtectedApps による保護リストを持ちます。
    1 件失敗しても処理は継続し、最後に成功/スキップ/失敗の件数を集計して表示します。
    未インストールのアプリはスキップするため、何度実行しても問題ありません。

.NOTES
    ファイル名: Uninstall-PreinstalledApps.ps1
    依存: ClassLibrary\Logger.ps1, ClassLibrary\CommonUtil.ps1
    対象: Windows PowerShell 5.1 (PowerShell 7 では Appx モジュールが既定で動作しません)

    削除したパッケージの一覧は %LOCALAPPDATA%\MyWindowsSetup\ に保存されます。

    ■ 元に戻したい場合
      - Microsoft Store から再インストールするのが最も確実です。
      - プロビジョニングを解除していない場合は、以下でユーザーへの再登録ができます。
          Get-AppxPackage -AllUsers <PackageName> | ForEach-Object {
              Add-AppxPackage -DisableDevelopmentMode -Register "$($_.InstallLocation)\AppXManifest.xml"
          }
#>

# 共通ライブラリの読み込み
. "$PSScriptRoot\ClassLibrary\Logger.ps1"
. "$PSScriptRoot\ClassLibrary\CommonUtil.ps1"

# =====================================================================
# 設定
# =====================================================================

# 既存の全ユーザーからも削除するか (true:全ユーザー / false:現在のユーザーのみ)
# ※ 管理者権限が必要。権限がない場合は自動的に false として動作します。
$RemoveForAllUsers = $true

# プロビジョニングを解除するか (true:今後の新規ユーザーにもインストールされない)
# ※ 管理者権限が必要。解除するとストアか ISO からでないと戻せないため注意。
$RemoveProvisioned = $true

# 実際には削除せず、対象の一覧表示のみ行うか (true:確認のみ)
$DryRun = $false

# 実行前に確認プロンプトを表示するか
$ConfirmBeforeRun = $true

# ---------------------------------------------------------------------
# 削除対象のアプリ
#   Name  : Get-AppxPackage の Name (ワイルドカード指定可)
#   Label : ログ表示用の名称
# 残したいアプリは行頭に # を付けてコメントアウトしてください。
# ---------------------------------------------------------------------
$TargetApps = @(
    # --- Bing 系 / スタートメニューの付属機能 ---
    @{ Name = "Microsoft.BingNews";                     Label = "ニュース" }
    @{ Name = "Microsoft.BingWeather";                  Label = "天気" }
    @{ Name = "Microsoft.BingSearch";                   Label = "スタートメニューの Web 検索" }
    @{ Name = "Microsoft.StartExperiencesApp";          Label = "スタートメニューのおすすめ" }

    # --- Microsoft 365 / Office 系 ---
    @{ Name = "Microsoft.MicrosoftOfficeHub";           Label = "Copilot (Microsoft 365 Hub)" }
    @{ Name = "Microsoft.M365Companions";               Label = "Microsoft 365 コンパニオン (Calendar/Files/People)" }
    @{ Name = "aimgr";                                  Label = "Local AI Manager for Microsoft 365" }
    @{ Name = "Microsoft.Todos";                        Label = "Microsoft To Do" }
    @{ Name = "Microsoft.PowerAutomateDesktop";         Label = "Power Automate" }
    @{ Name = "MSTeams";                                Label = "Microsoft Teams" }
    @{ Name = "Microsoft.OutlookForWindows";            Label = "Outlook (新しい Outlook)" }

    # --- サポート / フィードバック系 ---
    @{ Name = "Microsoft.WindowsFeedbackHub";           Label = "フィードバック Hub" }
    @{ Name = "MicrosoftCorporationII.QuickAssist";     Label = "クイック アシスト" }

    # --- その他 ---
    @{ Name = "Microsoft.MicrosoftSolitaireCollection"; Label = "Solitaire & Casual Games" }
    @{ Name = "Microsoft.Windows.DevHome";              Label = "Dev Home" }
    @{ Name = "Clipchamp.Clipchamp";                    Label = "Microsoft Clipchamp" }
    @{ Name = "Microsoft.WindowsAlarms";                Label = "クロック" }
)

# ---------------------------------------------------------------------
# 保護リスト (絶対に削除しないパッケージ)
#   $TargetApps にワイルドカードを指定した際の誤爆を防ぐための安全装置。
#   ここに一致したパッケージは、対象に含まれていてもスキップされます。
# ---------------------------------------------------------------------
$ProtectedApps = @(
    # ストアと winget (消すと他アプリの再取得ができなくなる)
    "Microsoft.WindowsStore"
    "Microsoft.StorePurchaseApp"
    "Microsoft.DesktopAppInstaller"
    "Microsoft.Winget.Source"

    # セキュリティ / 設定 / シェルの構成要素
    "Microsoft.SecHealthUI"
    "Microsoft.Windows.ShellExperienceHost"
    "Microsoft.Windows.StartMenuExperienceHost"
    "Microsoft.Windows.CloudExperienceHost"
    "Microsoft.Windows.ContentDeliveryManager"
    "Microsoft.Windows.PeopleExperienceHost"
    "Microsoft.AAD.BrokerPlugin"
    "Microsoft.AccountsControl"
    "Microsoft.CredDialogHost"
    "Microsoft.BioEnrollment"
    "Microsoft.LockApp"
    "Microsoft.ECApp"
    "MicrosoftWindows.Client.*"
    "MicrosoftWindows.UndockedDevKit"
    "Windows.*"

    # 標準アクセサリ (残して使う)
    "Microsoft.Windows.Photos"
    "Microsoft.Paint"
    "Microsoft.WindowsNotepad"
    "Microsoft.ScreenSketch"
    "Microsoft.WindowsCalculator"
    "Microsoft.WindowsTerminal"

    # ランタイム / コーデック (他アプリが依存するため消すと動かなくなる)
    "Microsoft.VCLibs.*"
    "Microsoft.NET.Native.*"
    "Microsoft.UI.Xaml.*"
    "Microsoft.WindowsAppRuntime.*"
    "Microsoft.WinAppRuntime.*"
    "MicrosoftCorporationII.WinAppRuntime.*"
    "Microsoft.Services.Store.Engagement"
    "Microsoft.DirectXRuntime"
    "*VideoExtension*"
    "*VideoExtensions*"
    "*ImageExtension*"
    "Microsoft.WebMediaExtensions"
)

# =====================================================================
# 事前チェック
# =====================================================================

[Logger]::Info("===== プリインストールアプリのアンインストールを開始します =====")

# Appx モジュールは Windows PowerShell 5.1 でのみ既定で動作する
if ($PSVersionTable.PSVersion.Major -ge 6) {
    [Logger]::Error("このスクリプトは Windows PowerShell 5.1 で実行してください (現在: $($PSVersionTable.PSVersion))")
    return
}

$isAdmin = [CommonUtil]::IsAdmin()

if ($RemoveForAllUsers -and -not $isAdmin) {
    [Logger]::Warning("管理者権限がないため、全ユーザーからの削除は行わず現在のユーザーのみを対象にします")
    $RemoveForAllUsers = $false
}

if ($RemoveProvisioned -and -not $isAdmin) {
    [Logger]::Warning("管理者権限がないため、プロビジョニングの解除はスキップします")
    $RemoveProvisioned = $false
}

# =====================================================================
# 実行内容の確認
# =====================================================================

$scopeText = if ($RemoveForAllUsers) { "既存の全ユーザー" } else { "現在のユーザーのみ" }
$provText = if ($RemoveProvisioned) { "解除する (新規ユーザーにもインストールされない)" } else { "解除しない" }

[Logger]::Write("削除範囲         : $scopeText")
[Logger]::Write("プロビジョニング : $provText")
[Logger]::Write("対象アプリ数     : $($TargetApps.Count)")

if ($DryRun) {
    [Logger]::Warning("DryRun モードで実行します。実際の削除は行いません")
}
elseif ($ConfirmBeforeRun) {
    if (-not [CommonUtil]::Confirm("上記の設定でアンインストールを実行しますか?", $false)) {
        [Logger]::Warning("ユーザーの指示により中止しました")
        return
    }
}

# プロビジョニング済みパッケージの一覧は取得に時間がかかるため、最初に 1 回だけ取得する
$provisionedPackages = @()
if ($RemoveProvisioned) {
    try {
        $provisionedPackages = @(Get-AppxProvisionedPackage -Online -ErrorAction Stop)
    }
    catch {
        [Logger]::Error("プロビジョニング済みパッケージの一覧取得に失敗しました: $_")
        $RemoveProvisioned = $false
    }
}

# =====================================================================
# アンインストール処理
# =====================================================================

$removedApps = New-Object System.Collections.Generic.List[string]
$successCount = 0
$skipCount = 0
$failCount = 0

foreach ($app in $TargetApps) {
    $name = $app.Name
    $label = $app.Label

    [Logger]::Write("--- $label [$name] ---")

    # --- インストール済みパッケージの取得 ---
    $packages = @()
    try {
        if ($RemoveForAllUsers) {
            $packages = @(Get-AppxPackage -Name $name -AllUsers -ErrorAction Stop)
        }
        else {
            $packages = @(Get-AppxPackage -Name $name -ErrorAction Stop)
        }
    }
    catch {
        [Logger]::Warning("パッケージ情報の取得に失敗しました: $_")
    }

    # --- プロビジョニング済みパッケージの取得 ---
    $provTargets = @($provisionedPackages | Where-Object { $_.DisplayName -like $name })

    if ($packages.Count -eq 0 -and $provTargets.Count -eq 0) {
        [Logger]::Write("インストールされていないためスキップします")
        $skipCount++
        continue
    }

    # --- 保護リストとの突合 (ワイルドカード指定時の誤爆防止) ---
    $resolvedNames = @()
    $resolvedNames += $packages | ForEach-Object { $_.Name }
    $resolvedNames += $provTargets | ForEach-Object { $_.DisplayName }
    $resolvedNames = @($resolvedNames | Sort-Object -Unique)

    $protectedHit = $false
    foreach ($resolved in $resolvedNames) {
        foreach ($pattern in $ProtectedApps) {
            if ($resolved -like $pattern) {
                [Logger]::Error("保護リストに一致するためスキップします: $resolved (パターン: $pattern)")
                $protectedHit = $true
                break
            }
        }
        if ($protectedHit) { break }
    }

    if ($protectedHit) {
        $skipCount++
        continue
    }

    # --- DryRun: 対象の表示のみ行う ---
    if ($DryRun) {
        foreach ($resolved in $resolvedNames) {
            [Logger]::Warning("[DryRun] 削除対象: $resolved")
        }
        $successCount++
        continue
    }

    $appFailed = $false

    # --- プロビジョニングの解除 ---
    # ※ 必ずパッケージのアンインストールより先に行うこと。
    #    Remove-AppxPackage -AllUsers はステージされたパッケージの実体ごと削除するため、
    #    先にアンインストールしてしまうと解除対象が見つからず失敗する。
    foreach ($prov in $provTargets) {
        try {
            Remove-AppxProvisionedPackage -Online -PackageName $prov.PackageName -ErrorAction Stop | Out-Null
            [Logger]::Success("プロビジョニングを解除しました: $($prov.PackageName)")
            $removedApps.Add("[Provisioned] $($prov.PackageName)")
        }
        catch {
            # 0x80070002 (ファイルが見つからない) は、既に実体が削除済みで
            # プロビジョニング情報だけが残っていた場合などに発生する。
            if ("$_" -match "0x80070002") {
                [Logger]::Warning("プロビジョニング情報の実体が見つかりませんでした: $($prov.DisplayName)")
            }
            else {
                [Logger]::Error("プロビジョニングの解除に失敗しました: $($prov.DisplayName) - $_")
                $appFailed = $true
            }
        }
    }

    # --- パッケージのアンインストール ---
    foreach ($pkg in $packages) {
        try {
            if ($RemoveForAllUsers) {
                Remove-AppxPackage -Package $pkg.PackageFullName -AllUsers -ErrorAction Stop
            }
            else {
                Remove-AppxPackage -Package $pkg.PackageFullName -ErrorAction Stop
            }
            [Logger]::Success("アンインストールしました: $($pkg.PackageFullName)")
            $removedApps.Add($pkg.PackageFullName)
        }
        catch {
            # 0x80073CFA は OS がシステムアプリとして削除を禁止している場合のエラー。
            # 異常ではないため Warning として記録する。
            if ("$_" -match "0x80073CFA") {
                [Logger]::Warning("システムによって削除が禁止されています: $($pkg.Name)")
            }
            else {
                [Logger]::Error("アンインストールに失敗しました: $($pkg.Name) - $_")
                $appFailed = $true
            }
        }
    }

    if ($appFailed) { $failCount++ } else { $successCount++ }
}

# =====================================================================
# 結果の出力
# =====================================================================

[Logger]::Info("===== 処理結果 =====")

$successLabel = if ($DryRun) { "検出" } else { "成功" }
[Logger]::Success("$successLabel     : $successCount 件")
[Logger]::Write("スキップ : $skipCount 件 (未インストール / 保護リスト)")

if ($failCount -gt 0) {
    [Logger]::Error("失敗     : $failCount 件")
}
else {
    [Logger]::Write("失敗     : 0 件")
}

# --- 削除したパッケージの記録 (元に戻す際の手掛かり用) ---
if (-not $DryRun -and $removedApps.Count -gt 0) {
    $logFolder = "$env:LOCALAPPDATA\MyWindowsSetup"
    try {
        if (-not (Test-Path $logFolder)) {
            New-Item -Path $logFolder -ItemType Directory -Force | Out-Null
        }
        $logPath = "$logFolder\UninstalledApps_$(Get-Date -Format 'yyyyMMdd_HHmmss').txt"
        $removedApps | Out-File -FilePath $logPath -Encoding UTF8
        [Logger]::Write("削除したパッケージの一覧を保存しました: $logPath")
    }
    catch {
        [Logger]::Warning("ログの保存に失敗しました: $_")
    }
}

[Logger]::Success("===== プリインストールアプリのアンインストール処理が完了しました =====")
