---
name: ai-parallel-workspace
description: |-
  把整个 Perforce 工作区（p4 client 根目录）秒级克隆成可独立编译、独立 p4 submit 的并行工作区： 基于 ReFS / Dev Drive 写时复制（block clone）+ 同 stream 新 p4 client（p4 flush），免重新 sync，几乎不占额外磁盘。 当用户想再开一个工作区并行开发/编译/验证另一个 CL、多个 AI agent 抢同一工作区的文件锁或编译、 或需要盘点/查看现有克隆、检查环境（ReFS/Dev Drive、共享 ue_deps）、验收克隆完整性（have 条数、junction/ThirdParty 链接、写隔离）、 修复退化链接、安全删除克隆及清理残留 *_cow p4 client（严禁直接 rd/Remove-Item 删目录）时，务必使用本技能。 关键词：克隆/秒拷/复制工作区、并行工作区、第二个工作区、CoW/ReFS 工作区、workspace clone、cow clone、parallel workspace、清理 _cow client。 不适用：复制工作区内的单个目录/英雄/Content/资产、普通 robocopy 备份、新建空 client 全量 sync、改 View、p4 reconcile、Setup.bat 本身故障。

metadata:
  version: 1.0.3
---
# AI Parallel Workspace

克隆 = ReFS 同卷 block clone 的文件树 + 同 stream 的新 p4 client（`p4 flush` 记录 `#have`，不下载数据）。
每个克隆都是**独立可提交**的工作区：改动直接在克隆目录里 `p4 edit` / `p4 submit`，**不要**拷回源工作区。

所有脚本位于 `<SKILL_DIR>\scripts\`，需要 **pwsh 7+**。

## 安全红线（违反可能破坏源工作区或 GB 级共享依赖）

1. **禁止用 `Remove-Item -Recurse` / `rd /s` 删除克隆**：克隆内含 2,000+ 个指向共享依赖的 junction，误跟随会删空共享依赖。删除必须用 `Remove-WorkspaceClone.ps1`（内置源工作区防误删保护与不跟随链接删除）。
2. **UAC 提权必须先征得用户同意**：所有提权入口不带 `-Approved` 时只打印将执行的命令并返回退出码 `1224`（不弹窗）。先向用户说明「执行命令、提权原因、影响范围」，用户同意后再加 `-Approved` 重跑。返回 `1223` 表示用户在 UAC 弹窗点了拒绝，立即停下询问，**不要自动重试**。
3. **共享依赖目录（`-DepsRoot`）由用户决定**：需要配置时先向用户说明同卷（免提权）与跨卷（需 UAC）的区别，由用户选择路径，不要替用户拍板。
4. **禁止在克隆里跑全量 `p4 status` / `p4 reconcile -n` / 无路径 `p4 sync`**（50 万文件会耗费数十分钟或下载数十 GB）。
5. **不手改克隆根的 `.p4config`**：本机 `p4 set` 中必须启用 `P4CONFIG=.p4config`（`Test-CowEnvironment.ps1` 会自动检查），否则 `p4` 会忽略 `.p4config` 回落到源 client。
6. **绝不自动格式化磁盘**：`Initialize-CowPool.ps1` 只输出建卷命令供用户在管理员终端自行执行。

## 快速路由（按用户意图选择入口）

| 用户意图 | 直接执行的脚本 |
|---|---|
| **盘点/查看**现有克隆或残留 `*_cow` client | `Get-WorkspaceClones.ps1 [-PoolPath <池目录>] [-Source <源>]` |
| **新建**并行工作区克隆 | 按下方「标准克隆流程（1 → 2 → 3 → 4）」执行 |
| **验收**已有克隆（链接、写隔离、p4 have） | `Test-CloneIntegrity.ps1 -Destination <克隆路径> [-Source <源>]` |
| **修复**克隆中缺失或退化为 Copy 的链接 | `Restore-WorkspaceLinks.ps1 -Source <源> -Destination <克隆> [-Elevate -Approved]` |
| **删除**克隆（或清理已删目录残留的 p4 client） | `Remove-WorkspaceClone.ps1 -Destination <克隆路径> [-Force]` |
| **首次配置** ReFS 卷 / Dev Drive | `Initialize-CowPool.ps1 -DriveLetter <盘符>` |

---

## 标准克隆流程

### 1. 环境自检

```powershell
& "<SKILL_DIR>\scripts\Test-CowEnvironment.ps1" -Source <源工作区> [-Destination <克隆路径>]
```

- 省略 `-Destination` 时自动推导为 `<源盘>:\ai-parallel-ws\<源目录名>-<NN>`（只读检查，不创建目录）。
- 退出码 `0` 可继续（留意 `WARN`）；退出码 `1` 不可行：
  - **目标卷不是 ReFS** → 运行 `Initialize-CowPool.ps1 -DriveLetter <X>`，将输出的建卷方案交给用户（详见 [refs-setup.md](<references/refs-setup.md>)）。
  - **源与目标不同卷** → 改为与源同卷的 `-Destination`（ReFS block clone 仅在同卷内生效）。
  - **提示 `P4CONFIG not set`** → 运行 `p4 set P4CONFIG=.p4config`。
  - **提示跨卷符号链接需要提权** → 有三种处理方式：
    1. **免提权先克隆（推荐无人值守）**：直接跑第 3 步不加提权参数，跨卷单文件符号链接会自动退化为复制（功能完全正常，代价是这些依赖文件在克隆里各存一份，通常 5–10 GB）；事后随时可跑 `Restore-WorkspaceLinks.ps1 -Elevate -Approved` 转回符号链接。
    2. **克隆时一次提权**：征得用户同意后在第 3 步传 `-ElevateLinks -Approved`（或 `-UseProjectLinkHelper -Approved`）。
    3. **开启 Windows 开发者模式**（一次性，之后永久免提权）。

### 2. 共享依赖检查（首次或换机器时）

```powershell
& "<SKILL_DIR>\scripts\Test-CowDeps.ps1" -Workspace <工作区>
```

| 状态 | 含义与动作 |
|---|---|
| `Ready`（exit 0） | 依赖已共享且可达（含跨卷符号链接或同卷硬链接），直接进入第 3 步 |
| `LocalOnly`（exit 2） | 依赖全是本地独立副本 → 询问用户 `-DepsRoot` 后运行 `Initialize-CowDeps.ps1 -Workspace <ws> -DepsRoot <根目录> [-Approved]`（自动完成 `create` + `link`） |
| `PartialShared`（exit 3） | 少量文件链接退化为本地副本 → `Initialize-CowDeps.ps1 -Workspace <克隆> [-Origin <源>] -Approved` |
| `Dangling` / `NotInstalled`（exit 1） | 共享目录丢失或未跑过 `Setup.bat` → 让用户先跑 `Setup.bat` |

需要 `-DepsRoot` 而 `%LOCALAPPDATA%\ai-parallel-workspace\config.json` 中尚未记录时，向用户说明并让其选择（只传根目录，**不带**引擎版本号子目录）：
- **与工作区同卷**（如 `<工作区盘>:\ue_deps`，盘符随机器而定）：目录用 junction、单文件用硬链接，**全程免提权**（推荐）。
- **其他卷**（如 `D:\ue_deps`）：单文件需建跨卷符号链接，未开开发者模式时需 UAC 提权。
细节见 [shared-deps.md](<references/shared-deps.md>)。

### 3. 创建克隆

先用 `-DryRun` 预览推导路径与操作计划，再正式执行：

```powershell
& "<SKILL_DIR>\scripts\New-WorkspaceClone.ps1" -Source <源工作区> [-DryRun] `
    [-Destination <路径>] [-Branch <名>] [-Index <NN>] `
    [-ElevateLinks -Approved] [-UseProjectLinkHelper -Approved] `
    [-DepsRoot <根>] [-ExcludeDirs ...] [-Pending Clean|Skip] [-SkipP4] [-Force]
```

- **默认路径**：省略 `-Destination` 时生成 `<源盘>:\ai-parallel-ws\<源目录名>-<NN>`（自动递增序号）。
- **元数据与日志**：保存在同级 `_meta\` 下：
  - `<name>.robocopy.log`：复制汇总与错误日志（仅记录错误/重试与统计表，避免 32 线程锁争用）
  - `<name>.clone.json`：文件数、逻辑大小、物理增量、链接模式、P4 client 与异常信息（即使中途失败也会由 `finally` 落盘，便于排查与清理）
  - `<name>.links.json`：源工作区重解析点缓存清单（后续重跑 `Restore-WorkspaceLinks.ps1` 直接秒读缓存，免重扫 50 万文件）
- **默认排除目录**：`UnrealEngine\Marvel\Saved`、`UnrealEngine\.vs`、`UnrealEngine\.temp`；**显式传 `-ExcludeDirs` 会整体覆盖默认值**。
- **源端未提交改动（Pending）**：默认 `-Pending Clean` 会将源工作区 opened 的文件在克隆中用 `p4 sync -f <depot>#have` 还原为源快照版本（`add` 的文件移除）；若想把源的未提交修改带进克隆则传 `-Pending Skip`。
- **执行耗时与心跳**：按实测速率，46 万文件 / 211 GB 约 8–10 分钟，具体取决于文件数（约 2,000 文件/秒）与磁盘负载（`robocopy` 与 `p4 flush` 期间每 15 秒打印一次进度心跳）。**切勿重复启动或强杀 `p4 flush`**。
- **退出码**：`0` = `CLONE READY`；`2` = 带警告完成（查看 `problems` / `notes`）；`1224` = 请求提权但未传 `-Approved`（Pre-flight 阶段即快速拦截）。

### 4. 验收克隆

```powershell
& "<SKILL_DIR>\scripts\Test-CloneIntegrity.ps1" -Destination <克隆路径> [-Source <源工作区>]
```

省略 `-Source` 时自动从 `_meta\<name>.clone.json` 读取。输出 `INTEGRITY OK`（exit 0）即通过：验证条目数/逻辑大小（排除 `excludeDirs`）、全部重解析点目标一致、无任何链接指回源工作区、只读文件写隔离、以及源与克隆的 `p4 have` 数量和抽样版本一致。

### 5. 日常使用与回收

- **提交改动**：在克隆目录内正常执行 `p4 edit`、`p4 diff`、`p4 submit`（`.p4config` 完整继承源配置并仅替换 `P4CLIENT`）。
- **盘点克隆**：运行 `Get-WorkspaceClones.ps1` 查看所有克隆及是否有 `OrphanedClient`。
- **安全删除**：
  ```powershell
  & "<SKILL_DIR>\scripts\Remove-WorkspaceClone.ps1" -Destination <克隆路径> [-Force] [-KeepP4Client]
  ```
  有 opened 文件时默认拒绝删除（确认丢弃后再加 `-Force`）；若误传源工作区路径会被强制拦截。

## 排错速查

| 现象 | 原因与处理 |
|---|---|
| `robocopy` exit 9 / `RETRY LIMIT EXCEEDED` | 源工作区有编辑器/编译锁住文件 → 关闭占用进程后加 `-Force` 续跑，或先跑 `Remove-WorkspaceClone.ps1` 再重来 |
| `destination is not empty` | 仅在续跑半成品克隆时加 `-Force`，否则换 `-Destination` |
| `have count mismatch` / 克隆内大片文件显示 modified | `p4 flush` 曾被中断 → 用 `Remove-WorkspaceClone.ps1` 删掉重建，不要复用旧 client 名 |
| 链接退化为 `Copy`（依赖文件各存一份）或缺失 ThirdParty | `Restore-WorkspaceLinks.ps1 -Source <源> -Destination <克隆> -Elevate -Approved`（自动复用 `_meta\<name>.links.json` 缓存并透传 `excludeDirs`） |
| 克隆目录已被手动删掉，但 `p4 clients` 里还留着 `*_cow` | 运行 `Get-WorkspaceClones.ps1` 查出路径后，执行 `Remove-WorkspaceClone.ps1 -Destination <原克隆路径>` 自动清理孤儿 client 与 `_meta` |

## 参考文档（按需阅读）

- [refs-setup.md](<references/refs-setup.md>)：创建 ReFS / Dev Drive 卷与 block clone 探针验证
- [shared-deps.md](<references/shared-deps.md>)：共享依赖（`ue_deps`）、`create_and_link` 机制、同卷硬链接与跨卷提权
- [copy-and-reparse.md](<references/copy-and-reparse.md>)：复制语义、重解析点目标重写、不跟随链接删除与增量同步禁忌
- [p4-workspace.md](<references/p4-workspace.md>)：client spec 继承、`-d` 上下文、`p4 flush`、`-Pending Clean` (`#have`) 与删除
- [limits.md](<references/limits.md>)：硬性限制、物理空间占用模型与耗时模型