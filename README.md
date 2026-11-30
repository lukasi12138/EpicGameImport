# Fortnite 本地安装恢复工具

让新版 Epic Games 启动器识别已有的 Fortnite 安装，并只登记 Battle Royale 的必需组件。适用于迁移硬盘或重装启动器后，磁盘上仍保留完整游戏和 `.egstore` 清单的情况。项目也收录了适用于旧版启动器的 Epic Games Library Importer 1.2 源码。

## 新版 Epic 启动器

在 Windows 上使用 PowerShell 7.4 或更高版本（`pwsh`）。从本项目目录运行以下命令，把示例路径换成包含 `.egstore`、`Engine` 和 `FortniteGame` 的目录。先在 Epic 游戏库中打开过一次 Fortnite 详情，让启动器取得对应版本的组件信息。

### 1. 检查基础文件

```powershell
pwsh -File .\Restore-Fortnite.ps1 -GamePath 'F:\Fortnite' -Mode Check
```

默认模式只读。脚本解压本地二进制清单，核对清单校验和，读取文件名、大小、SHA-1 和安装标签。再用启动器缓存中同一构建的必需组件选出基础文件，逐个读取磁盘内容并校验。大文件较多时需要几分钟。遇到文件缺失、内容不符、多个候选清单或不兼容的缓存时会停止。

### 2. 游戏尚未被识别时，准备扫描

已经导入、但出现大额安装任务的用户直接进行第 3 步。首次导入时，先从 Epic 左上角菜单选择“退出”，然后运行：

```powershell
pwsh -File .\Restore-Fortnite.ps1 -GamePath 'F:\Fortnite' -Mode PrepareImport
```

脚本根据本机清单新建此游戏的 `.item` 并将记录添加到兼容目录下的 `LauncherInstalled.dat`。打开 Epic，进入 **设置 → 库 → 扫描已安装的游戏 → 扫描**。游戏出现后退出 Epic，继续第 3 步。

### 3. 恢复基础版组件选择

如果有本次产生的全量安装任务，先在下载页**暂停**，然后从 Epic 菜单选择“退出”。游戏也需要关闭。

```powershell
pwsh -File .\Restore-Fortnite.ps1 -GamePath 'F:\Fortnite' -Mode RestoreCore
```

校验通过后，脚本在新版启动器的安装日志中写入本地基础版的标签，移除同一安装路径的 Fortnite 安装任务。当前登记的是必需组件，可选的高质量和极高质量资源包均不预装。重新打开 Epic，在游戏详情确认占用空间与“运行”按钮，再从库中启动游戏。首次联网、游戏内按需加载以及后续版本更新仍由游戏正常处理。

此流程针对 Windows 预览版启动器 `0.123.0` 使用的元数据格式。完整恢复的前提是本地清单、安装文件和组件缓存版本一致。此工具只恢复本机安装信息，游戏授权由 Epic 账号管理。

## EAC 报“游戏可执行文件路径无效”

若基础文件已通过校验、路径中的主程序确实存在，但启动时出现 EAC 错误 201，先点击错误窗口中的“退出”，再执行：

```powershell
pwsh -File .\Repair-EacService.ps1
```

脚本核实本机 Easy Anti-Cheat EOS 服务程序的 Authenticode 签名，调用其 `repair` 命令并等待退出码。Windows 会请求管理员权限。修复完成后从 Epic 库重试。可在 `%APPDATA%\EasyAntiCheat` 下查看最近一次 `anticheatlauncher.log`。服务修复成功与游戏实际启动是两个检查点。[Easy Anti-Cheat 官方支持](https://www.easy.ac/support/articles)

## 实机恢复记录

一次 Fortnite 43.11 的恢复中，首次导入只登记了路径和版本，缺少准确的组件选择。启动器因此排入了约 123.5 GB 的安装任务。按本地清单与 Epic 的组件表比对后，基础游戏共 746 个文件、39,782,278,162 字节，全部 SHA-1 一致。恢复基础组件记录后，启动器显示占用 37.1 GB。随后遇到 EAC 错误 201，官方服务修复返回 0。再次启动后，EAC 记录成功加载，游戏引擎完成初始化并载入 Frontend，下载队列为 0。上述数量只用于说明这次实测，脚本每次都从用户本机读取。

## 写入位置与回滚

| 操作 | 写入位置 |
| --- | --- |
| PrepareImport | `%LOCALAPPDATA%\Epic Games\Epic` 下的两个旧格式安装记录 |
| RestoreCore | `%LOCALAPPDATA%\com.epicgames.eglv2\installations.jsonl` 与该目录下的 `download\queue.json`（若有匹配任务） |
| 备份 | `%LOCALAPPDATA%\FortniteRecovery\backups\<本次操作编号>` |

每次写入前，脚本保存将要更改的原文件，并打印备份位置。立即回滚时，完全退出 Epic，打开该次备份的 `journal.json`。对 `previouslyExisted` 为 true 的条目，将 `backupFile` 指定的文件复制回 `path`。为 false 的条目是这次新建的文件，可移除该文件。若之后新增或更新了其他游戏，先比较差异，整份覆盖可能撤销后续变更。备份含本机路径，应保存在本机。

## 上游源码与编译

上游源码位于 `upstream/EpicGamesLibraryImporter-1.2/`，保留原 README、GPLv3 许可证与作者说明，省略上游提交的编译缓存。原作者为 FFouetil，Letoonik 维护了本项目收录的 1.2 分支版本。新增恢复脚本独立于 WPF 图形界面，使用同包 GPLv3 许可证。[上游 1.2 发布页](https://github.com/Letoonik/EpicGamesLibraryImporter/releases/tag/1.2) · [原始项目](https://github.com/FFouetil/EpicGamesImportTool)

旧版启动器用户可在上游工具中选择游戏父目录，点击 **Scan** 并选择对应游戏导入。Windows 上安装 .NET 8 SDK 后，可用以下命令编译其 WPF 项目。编译会通过 NuGet 获取项目引用的依赖。

```powershell
dotnet build .\upstream\EpicGamesLibraryImporter-1.2\EpicGamesImportTool.sln -c Release
```

## 验证与发布

运行 `pwsh -File .\tests\Smoke.ps1` 可在临时目录生成一个微型游戏清单，检验只读检查、兼容记录生成、同一路径的队列修复、其他游戏任务保留、重复运行和损坏文件拒绝。测试使用独立的模拟启动器数据。发布前，`Check` 也已在上述 746 个实际基础文件上通过。

上传到代码托管平台时，以本 README 所在目录作为仓库根目录。发布包仅包含源码、测试、文档和许可证。
