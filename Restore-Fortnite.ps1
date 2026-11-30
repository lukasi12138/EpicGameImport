#requires -Version 7.4
# SPDX-License-Identifier: GPL-3.0-only
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$GamePath,
    [ValidateSet('Check','PrepareImport','RestoreCore')][string]$Mode = 'Check'
)
$ErrorActionPreference = 'Stop'
$game = (Get-Item -LiteralPath $GamePath).FullName.TrimEnd('\')
$data = Join-Path $env:LOCALAPPDATA 'com.epicgames.eglv2'
$itemId = '4fe75bbc5a674f4f9b356b5c90567da5'
$utf8 = [Text.UTF8Encoding]::new($false)
function Read-Json([string]$Path) {
    [IO.File]::ReadAllText($Path) | ConvertFrom-Json -AsHashtable
}
function Assert-Closed {
    if (Get-Process 'EpicGamesLauncher','Fortnite*' -ErrorAction SilentlyContinue) {
        throw '请先退出游戏，并从 Epic 菜单选择“退出”。'
    }
}
function Json($Object) { ConvertTo-Json -InputObject $Object -Depth 80 -Compress }

if ($Mode -ne 'Check') { Assert-Closed }
$manifests = @(Get-ChildItem -LiteralPath "$game\.egstore" -Filter '*.manifest' -File)
if ($manifests.Count -ne 1 -or $manifests[0].BaseName -notmatch '^[a-fA-F0-9]{32}$') {
    throw '需要一份以安装 GUID 命名的本地 .manifest 文件。'
}
$guid = $manifests[0].BaseName
if (-not ('LocalBuild' -as [type])) { Add-Type -Path "$PSScriptRoot\BuildManifest.cs" }
$build = [LocalBuild]::Read($manifests[0].FullName)
$cache = Read-Json "$data\cache\prod\sd-cache.json"
$entry = $cache.entries["fn:${itemId}:Fortnite"]
$core = @($entry.info.components | Where-Object isRequired)
if ($entry.buildVersion -cne $build.Version -or $entry.platform -ne 'Windows' -or $core.Count -ne 1) {
    throw '需要与本地版本一致的 Windows 必需组件缓存。打开 Epic 库中的 Fortnite 详情后再检查。'
}
$tags = @($core[0].tags)
$files = @($build.Files | Where-Object {
    !$_.Tags.Count -or @($_.Tags | Where-Object { $tags -ccontains $_ }).Count
})
$total = ($files | Measure-Object Size -Sum).Sum
if (!$files.Count -or $total -ne $core[0].installSize -or $files.Path -cnotcontains $build.Executable) {
    throw '清单内的启动文件或必需组件大小与 Epic 记录不一致。'
}
Write-Host "正在校验 $($files.Count) 个必需文件（$total 字节）……"
foreach ($file in $files) {
    $path = [IO.Path]::GetFullPath([IO.Path]::Combine($game,$file.Path))
    if (!$path.StartsWith("$game\",[StringComparison]::OrdinalIgnoreCase)) { throw '清单路径越界。' }
    if (![IO.File]::Exists($path) -or [IO.FileInfo]::new($path).Length -ne $file.Size -or
        (Get-FileHash -LiteralPath $path -Algorithm SHA1).Hash -ne [Convert]::ToHexString($file.Hash)) {
        throw "文件缺失或校验失败：$($file.Path)"
    }
}
Write-Host "基础文件校验通过：$($build.Version)"
if ($Mode -eq 'Check') { return }

function Update-Installation {
    # Plan all writes before replacing any live file. Keep originals outside the repository.
    $changes = [ordered]@{}
    $original = @{}
    function Snapshot([string]$Path) {
        $original[$Path] = if ([IO.File]::Exists($Path)) { [IO.File]::ReadAllText($Path) } else { $null }
    }
    if ($Mode -eq 'PrepareImport') {
        $legacy = Join-Path $env:LOCALAPPDATA 'Epic Games\Epic'
        $item = "$legacy\EpicGamesLauncher\Data\Manifests\$guid.item"
        $dat = "$legacy\UnrealEngineLauncher\LauncherInstalled.dat"
        Snapshot $item
        Snapshot $dat
        if ($null -ne $original[$item]) { throw '兼容清单已经存在，请先在 Epic 中扫描。' }
        $list = if ($null -eq $original[$dat]) { @{InstallationList=@()} } else {
            $original[$dat] | ConvertFrom-Json -AsHashtable
        }
        if ($list.InstallationList -isnot [array] -or @($list.InstallationList | Where-Object {
            $_.AppName -eq 'Fortnite' -or $_.InstallLocation -eq $game
        }).Count) { throw '存在冲突的旧安装记录。请先尝试启动器扫描。' }
        $list.InstallationList += @{InstallLocation=$game;NamespaceId='fn';ItemId=$itemId;ArtifactId='Fortnite';AppName='Fortnite';AppVersion=$build.Version}
        $changes[$item] = Json @{
            FormatVersion=0; bIsIncompleteInstall=$false; AppName='Fortnite'; AppVersionString=$build.Version
            BuildVersion=$build.Version; CatalogNamespace='fn'; CatalogItemId=$itemId; DisplayName='Fortnite'
            InstallLocation=$game; InstallationGuid=$guid; InstallSize=[long]$total; InstallTags=$tags
            LaunchExecutable=$build.Executable; LaunchCommand=$build.Arguments; ManifestLocation="$game\.egstore"
            StagingLocation="$game\.egstore\bps"; MainGameAppName='Fortnite'; MainGameCatalogNamespace='fn'
            MainGameCatalogItemId=$itemId; bIsApplication=$true; bIsExecutable=$true; bIsManaged=$true
        }
        $changes[$dat] = Json $list
    } else {
        $index = "$data\installations.jsonl"
        $queue = "$data\download\queue.json"
        Snapshot $index
        Snapshot $queue
        $lines = @($original[$index] -split '\r?\n' | Where-Object { $_.Trim() })
        if (!$lines.Count -or ($lines[0] | ConvertFrom-Json -AsHashtable).version -ne 1) { throw '需要已扫描的 v1 安装日志。' }
        $records = @($lines | ForEach-Object { $_ | ConvertFrom-Json -AsHashtable } | Where-Object { $_.installationId -eq $guid })
        $record = $records | Select-Object -Last 1
        if (!$record -or $record.dir -ne $game -or $record.version -cne $build.Version -or
            $record.itemId -ne $itemId -or $record.artifactId -ne 'Fortnite' -or
            ($record.pendingVersion -and $record.pendingVersion -cne $build.Version)) { throw '请先扫描导入，或检查是否有待更新的新版本。' }
        if ($null -ne $original[$queue]) {
            $q = $original[$queue] | ConvertFrom-Json -AsHashtable
            if ($q.version -ne 1 -or $q.operations -isnot [array]) { throw '无法识别队列格式。' }
            $keep = @(foreach ($op in $q.operations) {
                if ($op.dir -eq $game -or $op.app_id.appName -eq 'Fortnite') {
                    if ($op.dir -ne $game -or $op.app_id.itemId -ne $itemId -or $op.app_id.appName -ne 'Fortnite' -or $op.kind -ne 'Install') {
                        throw '检测到其他 Fortnite 任务，已停止。'
                    }
                } else { $op }
            })
            if ($keep.Count -ne $q.operations.Count) { $q.operations = $keep; $changes[$queue] = Json $q }
        }
        if (!$record.complete -or $record.pendingVersion -or $record.Contains('pendingTags') -or
            (Json $record.tags) -cne (Json $tags)) {
            $record.complete = $true
            $record.tags = $tags
            $record.Remove('pendingVersion')
            $record.Remove('pendingTags')
            $record.writtenAt = [DateTime]::UtcNow.ToString("yyyy-MM-ddTHH:mm:ssZ")
            $changes[$index] = $original[$index].TrimEnd() + "`n" + (Json $record) + "`n"
        }
    }
    if (!$changes.Count) { Write-Host '组件与队列已经正确。'; return }
    Assert-Closed
    $backup = Join-Path $env:LOCALAPPDATA ("FortniteRecovery\backups\" + [guid]::NewGuid())
    [IO.Directory]::CreateDirectory($backup) | Out-Null
    $journal = @(foreach ($dest in $changes.Keys) {
        $exists = [IO.File]::Exists($dest)
        if ($exists -ne ($null -ne $original[$dest]) -or ($exists -and [IO.File]::ReadAllText($dest) -cne $original[$dest])) {
            throw "记录在处理期间改变：$dest"
        }
        $name = [IO.Path]::GetFileName($dest)
        if ($exists) { [IO.File]::Copy($dest,(Join-Path $backup $name)) }
        @{path=$dest;previouslyExisted=$exists;backupFile=$name}
    })
    [IO.File]::WriteAllText("$backup\journal.json",(Json $journal),$utf8)
    Write-Host "备份目录：$backup"
    $done = @()
    try {
        foreach ($dest in $changes.Keys) {
            Assert-Closed
            [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest)) | Out-Null
            $tmp = "$dest.$([guid]::NewGuid()).tmp"
            try {
                [IO.File]::WriteAllText($tmp,$changes[$dest],$utf8)
                [IO.File]::Move($tmp,$dest,($null -ne $original[$dest]))
            } finally { if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) } }
            $done += $dest
        }
    } catch {
        foreach ($dest in $done) {
            if ($null -eq $original[$dest]) { [IO.File]::Delete($dest) }
            else { [IO.File]::Copy((Join-Path $backup ([IO.Path]::GetFileName($dest))),$dest,$true) }
        }
        throw
    }
    Write-Host "已完成 $Mode。请按 README 中的步骤，在 Epic 中确认结果。"
}

$lock = [Threading.Mutex]::new($false,'Local\EpicFortniteRecovery-InstallRecords')
$held = $false
try {
    try { $held = $lock.WaitOne(0) } catch [Threading.AbandonedMutexException] { $held = $true }
    if (!$held) { throw '另一个恢复进程正在写入记录。' }
    Update-Installation
} finally {
    if ($held) { $lock.ReleaseMutex() }
    $lock.Dispose()
}
