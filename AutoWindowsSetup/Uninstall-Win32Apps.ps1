<#
.SYNOPSIS
    Win32 アプリ (デスクトップアプリ) をアンインストールするスクリプト

.DESCRIPTION
    「設定 > アプリ > インストールされているアプリ」に表示される Win32 アプリのうち、
    $TargetApps に指定したものをまとめてアンインストールします。
    Appx (ストアアプリ) は対象外です。そちらは Uninstall-PreinstalledApps.ps1 を使用してください。

    アンインストーラーの情報はレジストリの Uninstall キーから取得します。
      - HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall             (64bit / 全ユーザー)
      - HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall (32bit / 全ユーザー)
      - HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall             (現在のユーザーのみ)

    実行するコマンドは以下の優先順位で決定します。
      1. MSI インストーラー         : msiexec.exe /x {ProductCode} /qn /norestart
      2. SilentArgs の指定あり      : UninstallString + SilentArgs
      3. QuietUninstallString あり  : QuietUninstallString
      4. 上記以外                   : UninstallString (確認ダイアログが出る可能性あり)

    アンインストール後にレジストリを再確認し、エントリが消えていれば成功と判定します。
    1 件失敗しても処理は継続し、最後に成功/スキップ/失敗の件数を集計して表示します。
    未インストールのアプリはスキップするため、何度実行しても問題ありません。

.NOTES
    ファイル名: Uninstall-Win32Apps.ps1
    依存: ClassLibrary\Logger.ps1, ClassLibrary\CommonUtil.ps1
    対象: Windows PowerShell 5.1 / PowerShell 7

    ■ 管理者権限について
      HKLM に登録されている (全ユーザー向けの) アプリの削除には管理者権限が必要です。
      権限がない場合、それらはスキップして警告します。

    ■ アプリを追加するには
      $TargetApps に 1 行追加してください。DisplayName と SilentArgs は、
      以下のコマンドで UninstallString を確認してから決めると確実です。

        Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
                         "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*",
                         "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*" |
            Where-Object DisplayName -like "*<アプリ名>*" |
            Select-Object DisplayName, Publisher, UninstallString, QuietUninstallString

      サイレント引数の例 (インストーラーの種類ごとに異なります):
        - Chromium 系 (Edge / Copilot など) : --force-uninstall
        - NSIS                              : /S
        - Inno Setup                        : /VERYSILENT /SUPPRESSMSGBOXES /NORESTART
        - InstallShield                     : /s
        - MSI                               : 指定不要 (自動で /qn を付与)

    削除したアプリの一覧は %LOCALAPPDATA%\MyWindowsSetup\ に保存されます。
#>

# 共通ライブラリの読み込み
. "$PSScriptRoot\ClassLibrary\Logger.ps1"
. "$PSScriptRoot\ClassLibrary\CommonUtil.ps1"

# =====================================================================
# 設定
# =====================================================================

# 実際には削除せず、対象と実行予定のコマンドの表示のみ行うか (true:確認のみ)
$DryRun = $false

# 実行前に確認プロンプトを表示するか
$ConfirmBeforeRun = $true

# アンインストーラー 1 件あたりの最大待ち時間 (秒)
# これを超えた場合は失敗として扱い、次のアプリへ進みます。
$TimeoutSeconds = 300

# 成功とみなす終了コード (全アプリ共通)
#   0    : 正常終了
#   1641 : 正常終了 (再起動を開始した)
#   3010 : 正常終了 (再起動が必要)
$DefaultSuccessExitCodes = @(0, 1641, 3010)

# ---------------------------------------------------------------------
# 削除対象のアプリ
#   DisplayName      : Uninstall キーの DisplayName (ワイルドカード指定可) [必須]
#   Label            : ログ表示用の名称                                    [必須]
#   Publisher        : 発行元 (ワイルドカード可)。同名の別アプリの誤爆防止用 [任意]
#   SilentArgs       : UninstallString に追加する引数 (サイレント化など)      [任意]
#   ProcessNames     : アンインストール前に終了させるプロセス名 (.exe は不要)  [任意]
#   SuccessExitCodes : $DefaultSuccessExitCodes に加えて成功とみなす終了コード [任意]
# 残したいアプリは行頭に # を付けてコメントアウトしてください。
# ---------------------------------------------------------------------
$TargetApps = @(
    # Windows 11 の Copilot アプリ (Edge ベースの Win32 版)
    #   Chromium 系インストーラーは --force-uninstall で確認ダイアログを省略できる。
    #   成功時は終了コード 19 (UNINSTALL_SUCCESSFUL) を返す。
    @{
        DisplayName      = "Copilot"
        Label            = "Copilot"
        Publisher        = "Microsoft Corporation"
        SilentArgs       = "--force-uninstall"
        ProcessNames     = @("copilotapp", "copilotapp_proxy")
        SuccessExitCodes = @(19)
    }
)

# ---------------------------------------------------------------------
# 保護リスト (絶対に削除しないアプリの DisplayName)
#   $TargetApps にワイルドカードを指定した際の誤爆を防ぐための安全装置。
#   ここに一致したアプリは、対象に含まれていてもスキップされます。
# ---------------------------------------------------------------------
$ProtectedApps = @(
    # ブラウザ / Web 表示の基盤 (消すと多くのアプリが動かなくなる)
    "Microsoft Edge"
    "Microsoft Edge Update"
    "Microsoft Edge WebView2 Runtime"

    # ランタイム (他アプリが依存するため消すと動かなくなる)
    "Microsoft Visual C++*"
    "Microsoft .NET*"
    "Microsoft Windows Desktop Runtime*"
    "Microsoft ASP.NET Core*"
    "Windows SDK*"

    # ドライバ / OS 更新関連
    "Microsoft Update Health Tools"
    "Update for Windows*"
    "*Driver*"
)

# =====================================================================
# 関数
# =====================================================================

# Uninstall キーから DisplayName が一致するエントリを取得する
function Get-UninstallEntries {
    param(
        [string]$DisplayName,
        [string]$Publisher
    )

    $uninstallKeys = @(
        @{ Path = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*";             Scope = "Machine" }
        @{ Path = "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*"; Scope = "Machine" }
        @{ Path = "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*";             Scope = "User" }
    )

    foreach ($key in $uninstallKeys) {
        $entries = @(Get-ItemProperty -Path $key.Path -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName -and $_.DisplayName -like $DisplayName })

        if (-not [string]::IsNullOrWhiteSpace($Publisher)) {
            $entries = @($entries | Where-Object { $_.Publisher -like $Publisher })
        }

        foreach ($entry in $entries) {
            [PSCustomObject]@{
                DisplayName          = $entry.DisplayName
                DisplayVersion       = $entry.DisplayVersion
                Publisher            = $entry.Publisher
                UninstallString      = $entry.UninstallString
                QuietUninstallString = $entry.QuietUninstallString
                KeyName              = $entry.PSChildName
                RegistryPath         = $entry.PSPath
                Scope                = $key.Scope
            }
        }
    }
}

# コマンド文字列を実行ファイルのパスと引数に分解する
#   "C:\Program Files\App\uninst.exe" /S  → 引用符で囲まれた形式
#   C:\Program Files\App\uninst.exe /S    → 引用符なし (パスに空白を含む) 形式
function Split-CommandLine {
    param([string]$CommandLine)

    $expanded = [Environment]::ExpandEnvironmentVariables($CommandLine).Trim()

    if ($expanded -match '^"([^"]+)"\s*(.*)$') {
        return @{ FilePath = $Matches[1]; Arguments = $Matches[2].Trim() }
    }
    if ($expanded -match '^(.+?\.exe)\s*(.*)$') {
        return @{ FilePath = $Matches[1]; Arguments = $Matches[2].Trim() }
    }
    return @{ FilePath = $expanded; Arguments = "" }
}

# 実行するアンインストールコマンドを決定する (優先順位は .DESCRIPTION を参照)
function Resolve-UninstallCommand {
    param(
        $Entry,
        [string]$SilentArgs
    )

    # --- 1. MSI インストーラー ---
    #   UninstallString が "MsiExec.exe /I{GUID}" (修復/変更画面) になっていることが多いため、
    #   ProductCode を取り出して /x (削除) + /qn (UI なし) に組み替える。
    if ($Entry.UninstallString -match 'msiexec') {
        $productCode = $null
        if ($Entry.UninstallString -match '(\{[0-9A-Fa-f\-]{36}\})') {
            $productCode = $Matches[1]
        }
        elseif ($Entry.KeyName -match '^\{[0-9A-Fa-f\-]{36}\}$') {
            $productCode = $Entry.KeyName
        }

        if ($productCode) {
            return @{
                FilePath  = "$env:SystemRoot\System32\msiexec.exe"
                Arguments = "/x $productCode /qn /norestart"
            }
        }
    }

    # --- 2. SilentArgs の指定あり ---
    if (-not [string]::IsNullOrWhiteSpace($SilentArgs) -and $Entry.UninstallString) {
        $command = Split-CommandLine $Entry.UninstallString

        # 既に含まれている引数は重複して付けない
        $extraArgs = @($SilentArgs -split '\s+' | Where-Object {
                $_ -and ($command.Arguments -split '\s+') -notcontains $_
            })
        $command.Arguments = (@($command.Arguments) + $extraArgs | Where-Object { $_ }) -join " "
        return $command
    }

    # --- 3. QuietUninstallString あり ---
    if ($Entry.QuietUninstallString) {
        return Split-CommandLine $Entry.QuietUninstallString
    }

    # --- 4. UninstallString のみ ---
    if ($Entry.UninstallString) {
        return Split-CommandLine $Entry.UninstallString
    }

    return $null
}

# エントリがレジストリから消えるまで待つ (アンインストーラーの後処理が遅れる場合があるため)
function Wait-EntryRemoved {
    param(
        [string]$RegistryPath,
        [int]$WaitSeconds = 10
    )

    for ($i = 0; $i -lt $WaitSeconds; $i++) {
        if (-not (Test-Path $RegistryPath)) { return $true }
        Start-Sleep -Seconds 1
    }
    return -not (Test-Path $RegistryPath)
}

# =====================================================================
# 事前チェック
# =====================================================================

[Logger]::Info("===== Win32 アプリのアンインストールを開始します =====")

$isAdmin = [CommonUtil]::IsAdmin()

if (-not $isAdmin) {
    [Logger]::Warning("管理者権限がないため、全ユーザー向け (HKLM) のアプリはスキップします")
}

# =====================================================================
# 実行内容の確認
# =====================================================================

$scopeText = if ($isAdmin) { "全ユーザー向け + 現在のユーザー" } else { "現在のユーザーのみ" }

[Logger]::Write("削除範囲     : $scopeText")
[Logger]::Write("対象アプリ数 : $($TargetApps.Count)")

if ($DryRun) {
    [Logger]::Warning("DryRun モードで実行します。実際の削除は行いません")
}
elseif ($ConfirmBeforeRun) {
    if (-not [CommonUtil]::Confirm("上記の設定でアンインストールを実行しますか?", $false)) {
        [Logger]::Warning("ユーザーの指示により中止しました")
        return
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
    $label = $app.Label

    [Logger]::Write("--- $label [$($app.DisplayName)] ---")

    # --- レジストリからエントリを取得 ---
    $entries = @(Get-UninstallEntries -DisplayName $app.DisplayName -Publisher $app.Publisher)

    if ($entries.Count -eq 0) {
        [Logger]::Write("インストールされていないためスキップします")
        $skipCount++
        continue
    }

    # --- 保護リストとの突合 (ワイルドカード指定時の誤爆防止) ---
    $protectedHit = $false
    foreach ($entry in $entries) {
        foreach ($pattern in $ProtectedApps) {
            if ($entry.DisplayName -like $pattern) {
                [Logger]::Error("保護リストに一致するためスキップします: $($entry.DisplayName) (パターン: $pattern)")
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

    # --- 実行中のプロセスを終了 (起動中だとアンインストーラーが失敗するため) ---
    if (-not $DryRun -and $app.ProcessNames) {
        $running = @(Get-Process -Name $app.ProcessNames -ErrorAction SilentlyContinue)
        if ($running.Count -gt 0) {
            [Logger]::Write("実行中のプロセスを終了します: $(($running.Name | Sort-Object -Unique) -join ', ')")
            $running | Stop-Process -Force -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 2
        }
    }

    $successExitCodes = @($DefaultSuccessExitCodes) + @($app.SuccessExitCodes | Where-Object { $null -ne $_ })
    $appFailed = $false
    $appSkipped = $true

    foreach ($entry in $entries) {
        $entryText = "$($entry.DisplayName) $($entry.DisplayVersion) ($($entry.Scope))"

        if ($entry.Scope -eq "Machine" -and -not $isAdmin) {
            [Logger]::Warning("管理者権限がないためスキップします: $entryText")
            continue
        }

        $command = Resolve-UninstallCommand -Entry $entry -SilentArgs $app.SilentArgs

        if ($null -eq $command -or [string]::IsNullOrWhiteSpace($command.FilePath)) {
            [Logger]::Error("アンインストール方法が登録されていません: $entryText")
            $appFailed = $true
            continue
        }

        $appSkipped = $false

        # --- DryRun: 実行予定のコマンドの表示のみ行う ---
        if ($DryRun) {
            [Logger]::Warning("[DryRun] 削除対象 : $entryText")
            [Logger]::Warning("[DryRun] 実行予定 : `"$($command.FilePath)`" $($command.Arguments)")
            continue
        }

        if (-not (Test-Path $command.FilePath)) {
            [Logger]::Error("アンインストーラーが見つかりません: $($command.FilePath)")
            $appFailed = $true
            continue
        }

        [Logger]::Write("実行します: `"$($command.FilePath)`" $($command.Arguments)")

        try {
            $startParams = @{
                FilePath     = $command.FilePath
                PassThru     = $true
                ErrorAction  = "Stop"
            }
            if (-not [string]::IsNullOrWhiteSpace($command.Arguments)) {
                $startParams.ArgumentList = $command.Arguments
            }
            $process = Start-Process @startParams

            # PS 5.1 では Handle を一度参照しないと ExitCode が取得できない不具合があるため
            $null = $process.Handle

            if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
                [Logger]::Error("アンインストーラーが $TimeoutSeconds 秒以内に終了しませんでした: $entryText")
                $appFailed = $true
                continue
            }

            $exitCode = $process.ExitCode
        }
        catch {
            [Logger]::Error("アンインストーラーの起動に失敗しました: $entryText - $_")
            $appFailed = $true
            continue
        }

        # --- 結果の判定 ---
        #   終了コードはインストーラーごとに意味が異なるため、
        #   最終的にはレジストリからエントリが消えたかどうかで判定する。
        $removed = Wait-EntryRemoved -RegistryPath $entry.RegistryPath

        if ($removed) {
            [Logger]::Success("アンインストールしました: $entryText (終了コード: $exitCode)")
            $removedApps.Add($entryText)
        }
        elseif ($successExitCodes -contains $exitCode) {
            # 再起動後に削除が完了するタイプのインストーラー
            [Logger]::Warning("アンインストーラーは正常終了しましたが、エントリが残っています (再起動後に反映される可能性があります): $entryText")
            $removedApps.Add("[Pending] $entryText")
        }
        else {
            [Logger]::Error("アンインストールに失敗しました (終了コード: $exitCode): $entryText")
            $appFailed = $true
        }
    }

    if ($appFailed) { $failCount++ }
    elseif ($appSkipped) { $skipCount++ }
    else { $successCount++ }
}

# =====================================================================
# 結果の出力
# =====================================================================

[Logger]::Info("===== 処理結果 =====")

$successLabel = if ($DryRun) { "検出" } else { "成功" }
[Logger]::Success("$successLabel     : $successCount 件")
[Logger]::Write("スキップ : $skipCount 件 (未インストール / 保護リスト / 権限不足)")

if ($failCount -gt 0) {
    [Logger]::Error("失敗     : $failCount 件")
}
else {
    [Logger]::Write("失敗     : 0 件")
}

# --- 削除したアプリの記録 (元に戻す際の手掛かり用) ---
if (-not $DryRun -and $removedApps.Count -gt 0) {
    $logFolder = "$env:LOCALAPPDATA\MyWindowsSetup"
    try {
        if (-not (Test-Path $logFolder)) {
            New-Item -Path $logFolder -ItemType Directory -Force | Out-Null
        }
        $logPath = "$logFolder\UninstalledWin32Apps_$(Get-Date -Format 'yyyyMMdd_HHmmss').txt"
        $removedApps | Out-File -FilePath $logPath -Encoding UTF8
        [Logger]::Write("削除したアプリの一覧を保存しました: $logPath")
    }
    catch {
        [Logger]::Warning("ログの保存に失敗しました: $_")
    }
}

[Logger]::Success("===== Win32 アプリのアンインストール処理が完了しました =====")
