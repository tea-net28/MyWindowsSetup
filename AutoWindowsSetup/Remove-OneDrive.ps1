<#
.SYNOPSIS
    OneDrive をアンインストールし、残骸を削除するスクリプト

.DESCRIPTION
    OneDrive 本体をアンインストールしたうえで、以下の残骸を削除します。

      - インストールフォルダ (%LOCALAPPDATA% / %PROGRAMDATA% / %SystemDrive%)
      - レジストリ設定 (HKCU:\Software\Microsoft\OneDrive)
      - スタートメニューのショートカット
      - OneDrive 関連のスケジュールタスク
      - エクスプローラー左ペイン (ナビゲーションウィンドウ) の OneDrive 項目
      - 新規ユーザー作成時に OneDrive をセットアップする Run フック

    OneDrive は per-machine / per-user のどちらでもインストールされうるため、
    アンインストーラーのパスはレジストリの UninstallString から取得します。

    1 件失敗しても処理は継続し、最後に成功/スキップ/失敗の件数を集計して表示します。

.NOTES
    ファイル名: Remove-OneDrive.ps1
    依存: ClassLibrary\Logger.ps1, ClassLibrary\CommonUtil.ps1
    対象: Windows PowerShell 5.1

    ■ ユーザーのファイルについて
      %OneDrive% フォルダ内のファイルは移動も削除もしません。
      アンインストール後もそのまま残るため、不要になったら手動で削除してください。

    ■ シェルフォルダーについて
      デスクトップやドキュメントなどの場所はこのスクリプトでは変更しません。
      OneDrive にリダイレクトされていた場合は Set-ShellFolders.ps1 で設定してください。

    ■ 管理者権限について
      以下の処理には管理者権限が必要です。権限がない場合はスキップして警告します。
        - %PROGRAMDATA% / %SystemDrive% 配下のフォルダ削除
        - スケジュールタスクの削除
        - エクスプローラー左ペインからの除去
        - 新規ユーザー向け Run フックの削除

    ■ 再インストール
      https://www.microsoft.com/microsoft-365/onedrive/download から行えます。
#>

# 共通ライブラリの読み込み
. "$PSScriptRoot\ClassLibrary\Logger.ps1"
. "$PSScriptRoot\ClassLibrary\CommonUtil.ps1"

# =====================================================================
# 設定
# =====================================================================

# 実際には削除せず、対象の一覧表示のみ行うか (true:確認のみ)
$DryRun = $false

# 実行前に確認プロンプトを表示するか
$ConfirmBeforeRun = $true

# インストールフォルダ・レジストリ・ショートカット・タスクを削除するか
$RemoveLeftovers = $true

# エクスプローラー左ペインから OneDrive を除去するか ※管理者権限が必要
$RemoveFromExplorerSidebar = $true

# 新規ユーザー作成時の OneDrive セットアップを無効化するか ※管理者権限が必要
$RemoveDefaultUserRunHook = $true

# 処理の完了後にエクスプローラーを再起動して設定を反映するか
$RestartExplorerAfter = $true

# エクスプローラー左ペインの OneDrive を表す CLSID
$OneDriveClsid = "{018D5C66-4533-4307-9B53-224DE2ED1FE6}"

# =====================================================================
# 事前チェック
# =====================================================================

[Logger]::Info("===== OneDrive のアンインストールを開始します =====")

$isAdmin = [CommonUtil]::IsAdmin()

if (-not $isAdmin) {
    [Logger]::Warning("管理者権限がありません。管理者権限が必要な処理はスキップします")
}

$oneDrivePath = $env:OneDrive

if ([string]::IsNullOrWhiteSpace($oneDrivePath)) {
    $oneDrivePath = "$env:USERPROFILE\OneDrive"
}

[Logger]::Write("OneDrive フォルダ : $oneDrivePath")
[Logger]::Warning("※ OneDrive フォルダ内のファイルは移動も削除もしません。不要であれば後で手動で削除してください")

if ($DryRun) {
    [Logger]::Warning("DryRun モードで実行します。実際の削除は行いません")
}
elseif ($ConfirmBeforeRun) {
    if (-not [CommonUtil]::Confirm("OneDrive をアンインストールしますか?", $false)) {
        [Logger]::Warning("ユーザーの指示により中止しました")
        return
    }
}

$successCount = 0
$skipCount = 0
$failCount = 0

# =====================================================================
# OneDrive のアンインストール
# =====================================================================

[Logger]::Write("--- OneDrive 本体のアンインストール ---")

# アンインストーラーのパスはバージョン番号を含むため固定値では指定できない。
# per-machine (HKLM) / per-user (HKCU) のどちらにも対応するため 3 箇所を探索する。
$uninstallKeys = @(
    "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*"
    "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*"
    "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*"
)

$uninstallCommands = @(
    $uninstallKeys | ForEach-Object {
        Get-ItemProperty -Path $_ -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName -like "Microsoft OneDrive*" -and $_.UninstallString }
    } | ForEach-Object { $_.UninstallString }
)

# 上記で見つからない場合は、Windows 同梱の OneDriveSetup.exe を直接使用する
if ($uninstallCommands.Count -eq 0) {
    foreach ($setupPath in @("$env:SystemRoot\SysWOW64\OneDriveSetup.exe", "$env:SystemRoot\System32\OneDriveSetup.exe")) {
        if (Test-Path $setupPath) {
            $uninstallCommands = @("""$setupPath"" /uninstall")
            break
        }
    }
}

if ($uninstallCommands.Count -eq 0) {
    [Logger]::Write("OneDrive はインストールされていないためスキップします")
    $skipCount++
}
elseif ($DryRun) {
    foreach ($command in $uninstallCommands) {
        [Logger]::Warning("[DryRun] 実行予定: $command")
    }
    $successCount++
}
else {
    # 実行中はアンインストーラーが失敗するため、先にプロセスを終了する
    Stop-Process -Name "OneDrive" -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2

    $uninstallFailed = $false

    foreach ($command in $uninstallCommands) {
        # UninstallString は "<exe のパス>" <引数> の形式なので分解する
        $exePath = ""
        $arguments = ""
        if ($command -match '^\s*"([^"]+)"\s*(.*)$') {
            $exePath = $Matches[1]
            $arguments = $Matches[2].Trim()
        }
        elseif ($command -match '^\s*(\S+\.exe)\s*(.*)$') {
            $exePath = $Matches[1]
            $arguments = $Matches[2].Trim()
        }

        if ([string]::IsNullOrWhiteSpace($exePath) -or -not (Test-Path $exePath)) {
            [Logger]::Error("アンインストーラーが見つかりません: $command")
            $uninstallFailed = $true
            continue
        }

        # 引数が取得できなかった場合に備えて /uninstall を既定値とする
        if ([string]::IsNullOrWhiteSpace($arguments)) {
            $arguments = "/uninstall"
        }

        try {
            $process = Start-Process -FilePath $exePath -ArgumentList $arguments -Wait -PassThru -ErrorAction Stop

            if ($process.ExitCode -eq 0) {
                [Logger]::Success("アンインストールしました: Microsoft OneDrive")
            }
            else {
                [Logger]::Error("アンインストーラーが異常終了しました (終了コード: $($process.ExitCode)): $exePath")
                $uninstallFailed = $true
            }
        }
        catch {
            [Logger]::Error("アンインストールに失敗しました: $_")
            $uninstallFailed = $true
        }
    }

    if ($uninstallFailed) { $failCount++ } else { $successCount++ }
}

# =====================================================================
# 残骸の削除
# =====================================================================

if ($RemoveLeftovers) {
    [Logger]::Write("--- 残骸の削除 ---")

    # --- インストールフォルダ ---
    $leftoverFolders = @(
        @{ Path = "$env:LOCALAPPDATA\Microsoft\OneDrive"; Label = "インストールフォルダ"; NeedsAdmin = $false }
        @{ Path = "$env:LOCALAPPDATA\OneDrive";           Label = "インストールフォルダ (旧形式)"; NeedsAdmin = $false }
        @{ Path = "$env:PROGRAMDATA\Microsoft OneDrive";  Label = "プログラムデータ"; NeedsAdmin = $true }
        @{ Path = "$env:SystemDrive\OneDriveTemp";        Label = "一時フォルダ"; NeedsAdmin = $true }
    )

    foreach ($folder in $leftoverFolders) {
        if (-not (Test-Path $folder.Path)) {
            $skipCount++
            continue
        }

        if ($folder.NeedsAdmin -and -not $isAdmin) {
            [Logger]::Warning("管理者権限が必要なためスキップします: $($folder.Path)")
            $skipCount++
            continue
        }

        if ($DryRun) {
            [Logger]::Warning("[DryRun] 削除対象: $($folder.Path)")
            $successCount++
            continue
        }

        try {
            Remove-Item -Path $folder.Path -Recurse -Force -ErrorAction Stop
            [Logger]::Success("削除しました ($($folder.Label)): $($folder.Path)")
            $successCount++
        }
        catch {
            [Logger]::Error("削除に失敗しました: $($folder.Path) - $_")
            $failCount++
        }
    }

    # --- レジストリ設定 ---
    $oneDriveRegPath = "HKCU:\Software\Microsoft\OneDrive"

    if (-not (Test-Path $oneDriveRegPath)) {
        $skipCount++
    }
    elseif ($DryRun) {
        [Logger]::Warning("[DryRun] 削除対象: $oneDriveRegPath")
        $successCount++
    }
    else {
        try {
            Remove-Item -Path $oneDriveRegPath -Recurse -Force -ErrorAction Stop
            [Logger]::Success("削除しました (レジストリ設定): $oneDriveRegPath")
            $successCount++
        }
        catch {
            [Logger]::Error("削除に失敗しました: $oneDriveRegPath - $_")
            $failCount++
        }
    }

    # --- スタートメニューのショートカット ---
    $shortcutPath = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\OneDrive.lnk"

    if (-not (Test-Path $shortcutPath)) {
        $skipCount++
    }
    elseif ($DryRun) {
        [Logger]::Warning("[DryRun] 削除対象: $shortcutPath")
        $successCount++
    }
    else {
        try {
            Remove-Item -Path $shortcutPath -Force -ErrorAction Stop
            [Logger]::Success("削除しました (スタートメニュー): $shortcutPath")
            $successCount++
        }
        catch {
            [Logger]::Error("削除に失敗しました: $shortcutPath - $_")
            $failCount++
        }
    }

    # --- スケジュールタスク ---
    $tasks = @(Get-ScheduledTask -TaskPath '\' -TaskName 'OneDrive*' -ErrorAction SilentlyContinue)

    if ($tasks.Count -eq 0) {
        $skipCount++
    }
    elseif (-not $isAdmin) {
        [Logger]::Warning("管理者権限が必要なため、スケジュールタスク $($tasks.Count) 件の削除をスキップします")
        $skipCount++
    }
    elseif ($DryRun) {
        foreach ($task in $tasks) {
            [Logger]::Warning("[DryRun] 削除対象 (スケジュールタスク): $($task.TaskName)")
        }
        $successCount++
    }
    else {
        $taskFailed = $false
        foreach ($task in $tasks) {
            try {
                Unregister-ScheduledTask -TaskName $task.TaskName -TaskPath $task.TaskPath -Confirm:$false -ErrorAction Stop
                [Logger]::Success("削除しました (スケジュールタスク): $($task.TaskName)")
            }
            catch {
                [Logger]::Error("スケジュールタスクの削除に失敗しました: $($task.TaskName) - $_")
                $taskFailed = $true
            }
        }
        if ($taskFailed) { $failCount++ } else { $successCount++ }
    }
}

# =====================================================================
# エクスプローラー左ペインからの除去
# =====================================================================

if ($RemoveFromExplorerSidebar) {
    [Logger]::Write("--- エクスプローラー左ペインからの除去 ---")

    # HKCR: は既定では PSDrive が作成されていないため、実体である
    # HKLM:\SOFTWARE\Classes を直接指定する。
    $clsidPaths = @(
        "HKLM:\SOFTWARE\Classes\CLSID\$OneDriveClsid"
        "HKLM:\SOFTWARE\Classes\WOW6432Node\CLSID\$OneDriveClsid"
    )

    foreach ($clsidPath in $clsidPaths) {
        if (-not (Test-Path $clsidPath)) {
            # アンインストール済みであればキー自体が存在しないため、これは正常
            [Logger]::Write("左ペインの登録は存在しないためスキップします: $clsidPath")
            $skipCount++
            continue
        }

        if (-not $isAdmin) {
            [Logger]::Warning("管理者権限が必要なためスキップします: $clsidPath")
            $skipCount++
            continue
        }

        if ($DryRun) {
            [Logger]::Warning("[DryRun] System.IsPinnedToNameSpaceTree を 0 に設定: $clsidPath")
            $successCount++
            continue
        }

        # 0:ナビゲーションウィンドウに表示しない, 1:表示する
        if ([CommonUtil]::SetRegistryValue($clsidPath, "System.IsPinnedToNameSpaceTree", 0, "DWord")) {
            [Logger]::Success("左ペインから除去しました: $clsidPath")
            $successCount++
        }
        else {
            $failCount++
        }
    }
}

# =====================================================================
# 新規ユーザー向け Run フックの削除
# =====================================================================

if ($RemoveDefaultUserRunHook) {
    [Logger]::Write("--- 新規ユーザー向け Run フックの削除 ---")

    $defaultHivePath = "$env:SystemDrive\Users\Default\NTUSER.DAT"
    # 既存のマウントと衝突しないよう、専用の名前でマウントする
    $hiveMountName = "HKU\OneDriveDefaultHive"

    if (-not (Test-Path $defaultHivePath)) {
        [Logger]::Warning("既定ユーザーのレジストリハイブが見つかりませんでした: $defaultHivePath")
        $skipCount++
    }
    elseif (-not $isAdmin) {
        [Logger]::Warning("管理者権限が必要なためスキップします")
        $skipCount++
    }
    elseif ($DryRun) {
        [Logger]::Warning("[DryRun] 既定ユーザーの Run から OneDriveSetup を削除: $defaultHivePath")
        $successCount++
    }
    else {
        $loadOutput = reg load "$hiveMountName" "$defaultHivePath" 2>&1

        if ($LASTEXITCODE -ne 0) {
            [Logger]::Error("レジストリハイブの読み込みに失敗しました: $loadOutput")
            $failCount++
        }
        else {
            try {
                $deleteOutput = reg delete "$hiveMountName\SOFTWARE\Microsoft\Windows\CurrentVersion\Run" /v "OneDriveSetup" /f 2>&1

                if ($LASTEXITCODE -eq 0) {
                    [Logger]::Success("既定ユーザーの Run フックを削除しました")
                    $successCount++
                }
                else {
                    # 値が存在しない場合も非 0 になるため、異常ではない
                    [Logger]::Write("既定ユーザーに OneDriveSetup の Run フックはありませんでした")
                    $skipCount++
                }
            }
            finally {
                # ハイブを掴んだままにしないよう、必ずアンロードする
                [GC]::Collect()
                $unloadOutput = reg unload "$hiveMountName" 2>&1

                if ($LASTEXITCODE -ne 0) {
                    [Logger]::Error("レジストリハイブのアンロードに失敗しました: $unloadOutput")
                }
            }
        }
    }
}

# =====================================================================
# 結果の出力
# =====================================================================

[Logger]::Info("===== 処理結果 =====")

$successLabel = if ($DryRun) { "検出" } else { "成功" }
[Logger]::Success("$successLabel     : $successCount 件")
[Logger]::Write("スキップ : $skipCount 件 (未インストール / 権限不足)")

if ($failCount -gt 0) {
    [Logger]::Error("失敗     : $failCount 件")
}
else {
    [Logger]::Write("失敗     : 0 件")
}

if (Test-Path $oneDrivePath) {
    [Logger]::Warning("$oneDrivePath は残っています。中のファイルを確認してから手動で削除してください")
}

# --- 設定反映 (エクスプローラーの再起動) ---
if ($RestartExplorerAfter -and -not $DryRun) {
    [CommonUtil]::RestartExplorer()
}

[Logger]::Success("===== OneDrive の削除処理が完了しました =====")
