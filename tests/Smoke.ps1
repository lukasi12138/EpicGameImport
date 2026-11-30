#requires -Version 7.4
# Offline fixture. Everything writable is under a new temporary directory.
$ErrorActionPreference = 'Stop'
$temp = [IO.Directory]::CreateTempSubdirectory('fortnite-test-').FullName
$old = $env:LOCALAPPDATA
$script = Join-Path $PSScriptRoot '..\Restore-Fortnite.ps1'
function Assert($ok,$message) { if (!$ok) { throw $message } }
function WriteString($writer,[string]$value) {
    $bytes = [Text.Encoding]::UTF8.GetBytes($value)
    $writer.Write([int]($bytes.Length+1))
    $writer.Write($bytes)
    $writer.Write([byte]0)
}
function Section($writer,[scriptblock]$body) {
    $start = $writer.BaseStream.Position
    $writer.Write([int]0)
    & $body
    $end = $writer.BaseStream.Position
    $writer.BaseStream.Position = $start
    $writer.Write([int]($end-$start))
    $writer.BaseStream.Position = $end
}
try {
    $env:LOCALAPPDATA = "$temp\data"
    $game = "$temp\game"
    $base = "$env:LOCALAPPDATA\com.epicgames.eglv2"
    $id = '4fe75bbc5a674f4f9b356b5c90567da5'
    $guid = '12345678123456781234567812345678'
    foreach ($dir in "$game\.egstore","$base\cache\prod","$base\download") {
        [IO.Directory]::CreateDirectory($dir) | Out-Null
    }
    # A running production launcher cannot access this isolated mock profile.
    function Get-Process { param($Name,$ErrorAction) }
    [byte[]]$content = 1,2,3
    [IO.File]::WriteAllBytes("$game\Core.exe",$content)
    $payload = [IO.MemoryStream]::new()
    $w = [IO.BinaryWriter]::new($payload)
    Section $w {
        $w.Write([byte[]]::new(10))
        foreach ($s in 'FortniteReleaseBuilds','fixture','Core.exe','') { WriteString $w $s }
    }
    Section $w {}
    Section $w {
        $w.Write([byte]0); $w.Write([int]2)
        foreach ($s in 'Core.exe','Optional.pak','','') { WriteString $w $s }
        foreach ($i in 1..2) { $w.Write([Security.Cryptography.SHA1]::HashData($content)) }
        $w.Write([byte[]]::new(2))
        foreach ($s in 'Core','Optional') { $w.Write([int]1); WriteString $w $s }
        foreach ($i in 1..2) {
            $w.Write([int]1)
            Section $w { $w.Write([byte[]]::new(20)); $w.Write([uint32]3) }
        }
    }
    $raw = $payload.ToArray()
    $packed = [IO.MemoryStream]::new()
    $z = [IO.Compression.ZLibStream]::new($packed,[IO.Compression.CompressionMode]::Compress,$true)
    $z.Write($raw); $z.Dispose()
    $h = [IO.BinaryWriter]::new([IO.File]::Create("$game\.egstore\$guid.manifest"))
    foreach ($n in 0x44BEC00C,41,$raw.Length,$packed.Length) { $h.Write([int]$n) }
    $h.Write([Security.Cryptography.SHA1]::HashData($raw))
    $h.Write([byte]1); $h.Write([int]21); $h.Write($packed.ToArray()); $h.Dispose()
    $core = @{isRequired=$true;installSize=3;tags=@('Core')}
    $entry = @{platform='Windows';buildVersion='fixture';info=@{components=@($core)}}
    @{entries=@{"fn:${id}:Fortnite"=$entry}} | ConvertTo-Json -Depth 10 | Set-Content "$base\cache\prod\sd-cache.json"
    & $script $game Check
    & $script $game PrepareImport
    $legacy = "$env:LOCALAPPDATA\Epic Games\Epic"
    Assert (Test-Path "$legacy\EpicGamesLauncher\Data\Manifests\$guid.item") 'Missing import record'
    $record = @{installationId=$guid;dir=$game;artifactId='Fortnite';itemId=$id;version='fixture';complete=$false;pendingVersion='fixture';tags=@('Core','Optional')}
    @('{"version":1,"entries":0}',($record|ConvertTo-Json -Compress)) | Set-Content "$base\installations.jsonl"
    $other = @{dir='elsewhere';kind='Install';app_id=@{appName='Other'}}
    $target = @{dir=$game;kind='Install';app_id=@{appName='Fortnite';itemId=$id}}
    @{version=1;operations=@($other,$target)} | ConvertTo-Json -Depth 5 | Set-Content "$base\download\queue.json"
    & $script $game RestoreCore
    $last = Get-Content "$base\installations.jsonl" -Tail 1 | ConvertFrom-Json
    Assert ($last.complete -and $last.tags.Count -eq 1 -and $last.tags[0] -eq 'Core') 'Incorrect selection'
    $queue = Get-Content "$base\download\queue.json" -Raw | ConvertFrom-Json
    Assert ($queue.operations.Count -eq 1 -and $queue.operations[0].app_id.appName -eq 'Other') 'Unrelated queue modified'
    $hash = (Get-FileHash "$base\installations.jsonl").Hash
    & $script $game RestoreCore
    Assert ($hash -eq (Get-FileHash "$base\installations.jsonl").Hash) 'Repeat run changed state'
    [IO.File]::WriteAllBytes("$game\Core.exe",[byte[]](3,2,1))
    $rejected = $false
    try { & $script $game RestoreCore } catch { $rejected = $_.Exception.Message.Contains('Core.exe') }
    Assert $rejected 'Corrupt file accepted'
    Write-Host 'PASS: check, import metadata, restore, queue preservation, repeat run, corrupt file rejection'
} finally {
    $env:LOCALAPPDATA = $old
    $resolved = (Resolve-Path -LiteralPath $temp).Path
    if ([IO.Path]::GetDirectoryName($resolved) -eq [IO.Path]::GetTempPath().TrimEnd('\') -and
        [IO.Path]::GetFileName($resolved).StartsWith('fortnite-test-')) {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
