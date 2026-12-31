<#
.SYNOPSIS
    winget を使用してアプリをまとめてインストールするスクリプト

.DESCRIPTION
    クリーンインストール後の環境に、$TargetApps に指定したアプリを winget でインストールします。

    インストール済みのアプリはスキップするため、何度実行しても問題ありません (更新は行いません)。
    1 件失敗しても処理は継続し、最後に成功/スキップ/失敗の件数を集計して表示します。

.NOTES
    ファイル名: Install-WingetApps.ps1
    依存: ClassLibrary\Logger.ps1, ClassLibrary\CommonUtil.ps1
    対象: Windows PowerShell 5.1 / PowerShell 7

    ■ 管理者権限について
      管理者権限がなくても実行できますが、アプリごとに UAC の確認が表示される場合があります。

    ■ アプリを追加するには
      以下のコマンドで ID を確認し、$TargetApps に 1 行追加してください。
        winget search <アプリ名>

    ■ 手動でインストールするもの (このスクリプトの対象外)
      - NVIDIA App : ストア版は以下でインストール可能。ドライバーは公式インストーラーを使用する
          winget install --id XP8CLZL93F5Z4P --source msstore
      - Microsoft Office : winget の Microsoft.Office は企業向けの構成が既定になるため、
          Microsoft アカウントのポータルか、ja-jp を指定した ODT (Office 展開ツール) を使用する
      - winget にパッケージがないもの :
          HoYoPlay, 3DMark, sparkle (Parcoil), SQL Server LocalDB, IIS Express

    処理結果は %LOCALAPPDATA%\MyWindowsSetup\ に保存されます。
    winget 自体の詳細なログは「winget --logs」で開くフォルダーを参照してください。
#>

# 共通ライブラリの読み込み
. "$PSScriptRoot\ClassLibrary\Logger.ps1"
. "$PSScriptRoot\ClassLibrary\CommonUtil.ps1"

# =====================================================================
# 設定
# =====================================================================

# 実際にはインストールせず、対象と実行予定のコマンドの表示のみ行うか (true:確認のみ)
$DryRun = $false

# 実行前に確認プロンプトを表示するか
$ConfirmBeforeRun = $true

# ---------------------------------------------------------------------
# インストール対象のアプリ
#   Id        : winget のパッケージ ID (完全一致)       [必須]
#   Label     : ログ表示用の名称                        [必須]
#   ExtraArgs : winget install に追加する引数           [任意]
# インストールしないアプリは行頭に # を付けてコメントアウトしてください。
# ---------------------------------------------------------------------
$TargetApps = @(
    # --- 基本ツール ---
    @{ Id = "7zip.7zip";                          Label = "7-Zip" }
    @{ Id = "Google.Chrome";                      Label = "Google Chrome" }
    @{ Id = "Google.JapaneseIME";                 Label = "Google 日本語入力" }
    @{ Id = "Microsoft.PowerToys";                Label = "PowerToys" }
    @{ Id = "Logitech.OptionsPlus";               Label = "Logi Options+" }

    # --- 開発 ---
    @{ Id = "Microsoft.PowerShell";               Label = "PowerShell 7" }
    @{ Id = "Microsoft.WindowsTerminal";          Label = "Windows Terminal" }
    @{ Id = "Git.Git";                            Label = "Git" }
    @{ Id = "GitHub.GitHubDesktop";               Label = "GitHub Desktop" }
    # 全ユーザー向けの System Installer 版を使用する
    @{ Id = "Microsoft.VisualStudioCode";         Label = "Visual Studio Code"; ExtraArgs = @("--scope", "machine") }
    @{ Id = "Unity.UnityHub";                     Label = "Unity Hub" }

    # --- 3D プリント / CAD ---
    @{ Id = "bherbruck.SolidCraft";               Label = "SolidCraft" }
    @{ Id = "Bambulab.Bambustudio";               Label = "Bambu Studio" }

    # --- コミュニケーション / ノート / AI ---
    @{ Id = "Discord.Discord";                    Label = "Discord" }
    @{ Id = "Notion.Notion";                      Label = "Notion" }
    @{ Id = "Obsidian.Obsidian";                  Label = "Obsidian" }
    @{ Id = "Anthropic.Claude";                   Label = "Claude" }
    @{ Id = "OpenAI.ChatGPT";                     Label = "ChatGPT" }

    # --- メディア / ファイル共有 ---
    @{ Id = "shinchiro.mpv";                      Label = "mpv" }
    @{ Id = "LocalSend.LocalSend";                Label = "LocalSend" }
    @{ Id = "pCloudAG.pCloudDrive";               Label = "pCloud Drive" }

    # --- ネットワーク / リモート接続 ---
    @{ Id = "PuTTY.PuTTY";                        Label = "PuTTY" }
    @{ Id = "WireGuard.WireGuard";                Label = "WireGuard" }
    @{ Id = "Parsec.Parsec";                      Label = "Parsec" }
    @{ Id = "GlavSoft.TightVNC";                  Label = "TightVNC" }
    @{ Id = "Google.ChromeRemoteDesktopHost";     Label = "Chrome リモート デスクトップ ホスト" }

    # --- ゲーム / VR ---
    @{ Id = "EpicGames.EpicGamesLauncher";        Label = "Epic Games Launcher" }
    @{ Id = "Valve.Steam";                        Label = "Steam" }
    @{ Id = "PlayStation.PlayStationAccessories"; Label = "PlayStation Accessories" }
    @{ Id = "Meta.Oculus";                        Label = "Meta Horizon Link" }
    @{ Id = "VirtualDesktop.Streamer";            Label = "Virtual Desktop Streamer" }
)

# ---------------------------------------------------------------------
# winget の終了コード (「winget error <コード>」で意味を確認できます)
# ---------------------------------------------------------------------
$ExitNotInstalled = 0x8A150014                       # 一致するパッケージがない (winget list)
$ExitAlreadyInstalled = @(0x8A150061, 0x8A15010D)    # インストール済み
$ExitRebootToFinish = @(0x8A150109, 0x8A15010B)      # 成功したが、完了には再起動が必要
$ExitRebootBeforeInstall = 0x8A15010A                # 再起動してからでないとインストールできない
$ExitProhibitsElevation = 0x8A150056                 # 管理者権限では実行できないインストーラー

# =====================================================================
# 事前チェック
# =====================================================================

[Logger]::Info("===== winget によるアプリのインストールを開始します =====")

if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
    [Logger]::Error("winget が見つかりません。Microsoft Store で「アプリ インストーラー」を更新してから再実行してください")
    return
}

if (-not [CommonUtil]::IsAdmin()) {
    [Logger]::Warning("管理者権限がないため、アプリごとに UAC の確認が表示される場合があります")
}

# =====================================================================
# 実行内容の確認
# =====================================================================

[Logger]::Write("対象アプリ数 : $($TargetApps.Count)")

if ($DryRun) {
    [Logger]::Warning("DryRun モードで実行します。実際のインストールは行いません")
}
elseif ($ConfirmBeforeRun) {
    # winget install に同意オプションを付けるため、ここで使用許諾への同意も確認する
    [Logger]::Warning("実行すると、各アプリの使用許諾契約に同意したものとして扱われます")
    if (-not [CommonUtil]::Confirm("上記の設定でインストールを実行しますか?", $false)) {
        [Logger]::Warning("ユーザーの指示により中止しました")
        return
    }
}

# =====================================================================
# インストール処理
# =====================================================================

$results = New-Object System.Collections.Generic.List[string]
$failedIds = New-Object System.Collections.Generic.List[string]
$successCount = 0
$skipCount = 0
$rebootRequired = $false

foreach ($app in $TargetApps) {
    $id = $app.Id
    $label = $app.Label

    [Logger]::Write("--- $label [$id] ---")

    # --- インストール済みかどうかの確認 ---
    winget list --id $id --exact --source winget --accept-source-agreements --disable-interactivity | Out-Null
    $listExitCode = $LASTEXITCODE

    if ($listExitCode -eq 0) {
        [Logger]::Write("インストール済みのためスキップします")
        $results.Add("[Skipped] $id")
        $skipCount++
        continue
    }
    if ($listExitCode -ne $ExitNotInstalled) {
        # 確認できなくても、--no-upgrade により既存のアプリが更新されることはないため続行する
        [Logger]::Warning(("インストール状況を確認できませんでした (終了コード: 0x{0:X8})" -f $listExitCode))
    }

    $installArgs = @("install", "--id", $id, "--exact", "--source", "winget", "--no-upgrade")
    $installArgs += @($app.ExtraArgs | Where-Object { $_ })
    $installArgs += @("--accept-package-agreements", "--accept-source-agreements")

    # --- DryRun: 実行予定のコマンドの表示のみ行う ---
    if ($DryRun) {
        [Logger]::Warning("[DryRun] 実行予定 : winget $($installArgs -join ' ')")
        $successCount++
        continue
    }

    # 進捗表示が崩れるため、winget の出力はパイプやリダイレクトをせずそのまま表示する
    winget @installArgs
    $exitCode = $LASTEXITCODE
    $exitText = "0x{0:X8}" -f $exitCode

    # --- 結果の判定 ---
    if ($exitCode -eq 0) {
        [Logger]::Success("インストールしました: $label")
        $results.Add("[Installed] $id")
        $successCount++
    }
    elseif ($ExitRebootToFinish -contains $exitCode) {
        [Logger]::Warning("インストールしました (完了には再起動が必要です): $label")
        $results.Add("[Installed / Reboot required] $id ($exitText)")
        $successCount++
        $rebootRequired = $true
    }
    elseif ($ExitAlreadyInstalled -contains $exitCode) {
        [Logger]::Write("インストール済みのためスキップします")
        $results.Add("[Skipped] $id ($exitText)")
        $skipCount++
    }
    else {
        [Logger]::Error("インストールに失敗しました (終了コード: $exitText): $label")
        if ($exitCode -eq $ExitRebootBeforeInstall) {
            [Logger]::Warning("PC を再起動してから、このスクリプトを再実行してください")
            $rebootRequired = $true
        }
        elseif ($exitCode -eq $ExitProhibitsElevation) {
            [Logger]::Warning("管理者ではない通常の PowerShell から、このスクリプトを再実行してください")
        }
        $results.Add("[Failed] $id ($exitText)")
        $failedIds.Add($id)
    }
}

# =====================================================================
# 結果の出力
# =====================================================================

[Logger]::Info("===== 処理結果 =====")

$successLabel = if ($DryRun) { "対象" } else { "成功" }
[Logger]::Success("$successLabel     : $successCount 件")
[Logger]::Write("スキップ : $skipCount 件 (インストール済み)")

if ($failedIds.Count -gt 0) {
    [Logger]::Error("失敗     : $($failedIds.Count) 件")
    foreach ($failedId in $failedIds) {
        [Logger]::Error("  - $failedId")
    }
}
else {
    [Logger]::Write("失敗     : 0 件")
}

if ($rebootRequired) {
    [Logger]::Warning("再起動が必要なアプリがあります。PC を再起動してください")
}

# --- 処理結果の記録 ---
if (-not $DryRun -and $results.Count -gt 0) {
    $logFolder = "$env:LOCALAPPDATA\MyWindowsSetup"
    try {
        if (-not (Test-Path $logFolder)) {
            New-Item -Path $logFolder -ItemType Directory -Force -ErrorAction Stop | Out-Null
        }
        $logPath = "$logFolder\InstalledWingetApps_$(Get-Date -Format 'yyyyMMdd_HHmmss').txt"
        $results | Out-File -FilePath $logPath -Encoding UTF8 -ErrorAction Stop
        [Logger]::Write("処理結果を保存しました: $logPath")
    }
    catch {
        [Logger]::Warning("ログの保存に失敗しました: $_")
    }
}

[Logger]::Success("===== winget によるアプリのインストール処理が完了しました =====")
