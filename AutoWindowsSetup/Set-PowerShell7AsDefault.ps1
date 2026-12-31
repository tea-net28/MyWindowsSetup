<#
.SYNOPSIS
    PowerShell 7 を Windows Terminal の既定のプロファイルに設定するスクリプト

.DESCRIPTION
    PowerShell 7 (pwsh) の導入状況を確認し、未インストールであれば winget で導入したうえで、
    Windows Terminal の settings.json の defaultProfile を PowerShell 7 のプロファイルに変更します。

    Windows Terminal は PowerShell 7 用の動的プロファイルを「次回起動時」に生成するため、
    プロファイルが見つからない場合は wt.exe を一度起動して生成させ、再度読み込みます。

    settings.json は書き換え前にバックアップを作成し、defaultProfile の値のみを
    生テキスト上で置換します。そのためコメントやインデントなどの書式は保持されます。

.NOTES
    ファイル名: Set-PowerShell7AsDefault.ps1
    依存: ClassLibrary\Logger.ps1, ClassLibrary\CommonUtil.ps1
    対象: Windows PowerShell 5.1

    ※ Windows Terminal の設定はユーザーごとの %LOCALAPPDATA% 配下にあるため、
       このスクリプトは昇格せず通常のユーザーで実行してください。
       管理者に昇格すると、別ユーザーの設定を参照してしまう場合があります。

    ※ 設定の反映には Windows Terminal の再起動が必要です。
#>

# 共通ライブラリの読み込み
. "$PSScriptRoot\ClassLibrary\Logger.ps1"
. "$PSScriptRoot\ClassLibrary\CommonUtil.ps1"

# =====================================================================
# 設定
# =====================================================================

# PowerShell 7 が未インストールの場合に winget で導入するか
$InstallIfMissing = $true

# プロファイルが未生成の場合に Windows Terminal を一度起動して生成させるか
$LaunchTerminalToGenerateProfile = $true

# プロファイル生成を待つ際の再試行回数と待機秒数
$ProfileRetryCount = 5
$ProfileWaitSeconds = 3

# settings.json を書き換える前にバックアップを作成するか
$BackupSettings = $true

# =====================================================================
# 事前チェック
# =====================================================================

[Logger]::Info("===== PowerShell 7 を既定のプロファイルに設定します =====")

if ([CommonUtil]::IsAdmin()) {
    [Logger]::Warning("管理者権限で実行されています。意図したユーザーの Windows Terminal 設定が対象か確認してください")
}

# =====================================================================
# PowerShell 7 の確認とインストール
# =====================================================================

$ps7ExePath = "$env:ProgramFiles\PowerShell\7\pwsh.exe"
$ps7Installed = (Test-Path $ps7ExePath) -or ($null -ne (Get-Command pwsh -ErrorAction SilentlyContinue))

if ($ps7Installed) {
    [Logger]::Write("PowerShell 7 はインストール済みです")
}
elseif (-not $InstallIfMissing) {
    [Logger]::Error("PowerShell 7 がインストールされていません (`$InstallIfMissing が false のため中断します)")
    return
}
else {
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
        [Logger]::Error("winget が利用できないため PowerShell 7 をインストールできません")
        return
    }

    [Logger]::Write("PowerShell 7 をインストールしています...")
    winget install -e --id Microsoft.PowerShell --silent --accept-package-agreements --accept-source-agreements

    # winget が MSIX 版を導入した場合は Program Files に配置されないため、コマンドの有無も確認する
    if ((Test-Path $ps7ExePath) -or ($null -ne (Get-Command pwsh -ErrorAction SilentlyContinue))) {
        [Logger]::Success("PowerShell 7 のインストールが完了しました")
    }
    else {
        [Logger]::Error("PowerShell 7 のインストールに失敗しました")
        return
    }
}

# =====================================================================
# Windows Terminal の設定ファイルの特定
# =====================================================================

# Store 版 / Preview 版 / 非パッケージ版の順に探索する
$settingsCandidates = @(
    "$env:LOCALAPPDATA\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json"
    "$env:LOCALAPPDATA\Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState\settings.json"
    "$env:LOCALAPPDATA\Microsoft\Windows Terminal\settings.json"
)

$settingsPath = $settingsCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1

if (-not $settingsPath) {
    [Logger]::Error("Windows Terminal の settings.json が見つかりませんでした")
    [Logger]::Warning("Windows Terminal がインストールされているか確認してください")
    return
}

[Logger]::Write("設定ファイル: $settingsPath")

# =====================================================================
# PowerShell 7 プロファイルの検出
# =====================================================================

$ps7Profile = $null
$rawJson = ""
$settings = $null
$terminalLaunched = $false

for ($attempt = 1; $attempt -le $ProfileRetryCount; $attempt++) {
    $rawJson = [IO.File]::ReadAllText($settingsPath, [Text.Encoding]::UTF8)

    # Windows PowerShell 5.1 の ConvertFrom-Json は // コメントを解析できないため、
    # 解析用のテキストからのみ行コメントを除去する (元の $rawJson は保持する)。
    $parsableJson = [regex]::Replace($rawJson, '(?m)^\s*//.*$', '')

    try {
        $settings = $parsableJson | ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        [Logger]::Error("settings.json の解析に失敗しました: $_")
        return
    }

    $profileList = @($settings.profiles.list)

    # 動的プロファイルの source で照合するのが最も確実。
    # 見つからない場合は表示名、コマンドラインの順にフォールバックする。
    $ps7Profile = $profileList | Where-Object { $_.source -eq "Windows.Terminal.PowershellCore" } | Select-Object -First 1
    if (-not $ps7Profile) {
        $ps7Profile = $profileList | Where-Object { $_.name -eq "PowerShell" } | Select-Object -First 1
    }
    if (-not $ps7Profile) {
        $ps7Profile = $profileList | Where-Object { $_.commandLine -like "*pwsh.exe*" } | Select-Object -First 1
    }

    if ($ps7Profile) {
        break
    }

    # Windows Terminal は起動時に動的プロファイルを生成して settings.json へ書き戻す。
    # インストール直後はまだ生成されていないため、一度起動して生成させる。
    if ($LaunchTerminalToGenerateProfile -and -not $terminalLaunched) {
        if (Get-Command wt -ErrorAction SilentlyContinue) {
            [Logger]::Write("PowerShell 7 のプロファイルが未生成のため、Windows Terminal を起動して生成させます...")
            # コマンドが終了すると同時にタブが閉じるため、ウィンドウは一瞬だけ表示される
            Start-Process -FilePath "wt.exe" -ArgumentList "powershell -NoProfile -Command exit" -ErrorAction SilentlyContinue
            $terminalLaunched = $true
        }
        else {
            [Logger]::Warning("wt コマンドが見つからないため、プロファイルの自動生成はできません")
            break
        }
    }

    if (-not $terminalLaunched) {
        break
    }

    Start-Sleep -Seconds $ProfileWaitSeconds
}

if (-not $ps7Profile) {
    [Logger]::Error("PowerShell 7 のプロファイルが見つかりませんでした")
    [Logger]::Warning("Windows Terminal を手動で一度起動してから、このスクリプトを再実行してください")
    return
}

$ps7Guid = $ps7Profile.guid
[Logger]::Write("対象プロファイル: $($ps7Profile.name) [$ps7Guid]")

if ($settings.defaultProfile -eq $ps7Guid) {
    [Logger]::Success("既に PowerShell 7 が既定のプロファイルに設定されています")
    return
}

# =====================================================================
# settings.json のバックアップ
# =====================================================================

$backupPath = $null

if ($BackupSettings) {
    $backupPath = "$settingsPath.bak_$(Get-Date -Format 'yyyyMMdd_HHmmss')"
    try {
        Copy-Item -Path $settingsPath -Destination $backupPath -Force -ErrorAction Stop
        [Logger]::Write("設定ファイルをバックアップしました: $backupPath")
    }
    catch {
        [Logger]::Error("バックアップの作成に失敗したため中断します: $_")
        return
    }
}

# =====================================================================
# defaultProfile の更新
# =====================================================================

# ConvertTo-Json で全体を書き戻すとコメントや書式が失われるため、
# defaultProfile の値だけを生テキスト上で置換する。
$pattern = '("defaultProfile"\s*:\s*")[^"]*(")'
$regex = New-Object System.Text.RegularExpressions.Regex $pattern

if ($regex.IsMatch($rawJson)) {
    # ${1} / ${2} でキャプチャした前後の部分をそのまま維持する
    $newJson = $regex.Replace($rawJson, ('${1}' + $ps7Guid + '${2}'), 1)
}
else {
    # defaultProfile が存在しない場合はルート直下に追加する
    $insertRegex = New-Object System.Text.RegularExpressions.Regex '\{'
    $newJson = $insertRegex.Replace($rawJson, ('{' + [Environment]::NewLine + '    "defaultProfile": "' + $ps7Guid + '",'), 1)
}

# Set-Content の既定エンコーディング (Windows PowerShell 5.1 では ANSI) で書き込むと
# 日本語を含むプロファイル名が文字化けして設定が壊れるため、UTF-8 で明示的に書き込む。
# BOM の有無は元のファイルに合わせる。
$originalBytes = [IO.File]::ReadAllBytes($settingsPath)
$hasBom = ($originalBytes.Length -ge 3 -and $originalBytes[0] -eq 0xEF -and $originalBytes[1] -eq 0xBB -and $originalBytes[2] -eq 0xBF)

try {
    [IO.File]::WriteAllText($settingsPath, $newJson, (New-Object System.Text.UTF8Encoding $hasBom))
}
catch {
    [Logger]::Error("settings.json の書き込みに失敗しました: $_")
    return
}

# =====================================================================
# 書き込み結果の検証
# =====================================================================

try {
    $verifyRaw = [IO.File]::ReadAllText($settingsPath, [Text.Encoding]::UTF8)
    $verifyJson = [regex]::Replace($verifyRaw, '(?m)^\s*//.*$', '')
    $verify = $verifyJson | ConvertFrom-Json -ErrorAction Stop

    if ($verify.defaultProfile -eq $ps7Guid) {
        [Logger]::Success("既定のプロファイルを PowerShell 7 に設定しました")
    }
    else {
        throw "defaultProfile が更新されていません (現在値: $($verify.defaultProfile))"
    }
}
catch {
    [Logger]::Error("書き込み後の検証に失敗しました: $_")

    # 壊れた設定を残さないよう、バックアップがあれば復元する
    if ($backupPath -and (Test-Path $backupPath)) {
        Copy-Item -Path $backupPath -Destination $settingsPath -Force
        [Logger]::Warning("バックアップから復元しました: $backupPath")
    }
    return
}

[Logger]::Write("変更を反映するには Windows Terminal を再起動してください")
[Logger]::Success("===== PowerShell 7 の既定プロファイル設定が完了しました =====")
