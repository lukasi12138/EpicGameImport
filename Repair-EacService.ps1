#requires -Version 7.4
# SPDX-License-Identifier: GPL-3.0-only
[CmdletBinding(SupportsShouldProcess)]
param()
$ErrorActionPreference = 'Stop'
$service = Join-Path ${env:ProgramFiles(x86)} 'EasyAntiCheat_EOS\EasyAntiCheat_EOS.exe'
if (Get-Process 'Fortnite*' -ErrorAction SilentlyContinue) {
    throw '请先退出游戏；若显示 EAC 启动错误，点击错误窗口里的“退出”。'
}
$signature = Get-AuthenticodeSignature -LiteralPath $service
if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch 'CN=(EasyAntiCheat Oy|Epic Games[ ,])') {
    throw '无法确认本机 EAC 服务程序的发布者。'
}
if ($PSCmdlet.ShouldProcess($service,'以管理员权限执行官方 repair 命令')) {
    $proc = Start-Process -FilePath $service -ArgumentList repair -Verb RunAs -Wait -PassThru -WindowStyle Hidden
    if ($proc.ExitCode -ne 0) { throw "服务修复返回 $($proc.ExitCode)" }
    Write-Host 'EAC 服务修复成功。请从 Epic 游戏库启动 Fortnite。'
}
