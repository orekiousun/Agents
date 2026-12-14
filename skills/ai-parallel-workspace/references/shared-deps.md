# 共享依赖与提权

## 这个目录是干什么的

UE 的 **Setup 依赖**（`.uedependencies` 里列出的约 10 万个文件，整棵树约 60 GB）不属于 p4 仓库：
每台机器自己下载一份。如果不共享，N 个工作区就有 N 份 60 GB。

`BatchFiles\ue_setup_helper.py` 把这些文件集中到一个 **deps 根目录**，工作区里只留链接：

| 对象 | 链接方式 | 需要提权 |
|---|---|---|
| 整个目录都是依赖 | junction | 否 |
| 单个文件，**与 deps 同卷** | 硬链接 | **否** |
| 单个文件，**跨卷** | 符号链接 | **是** |

所以 deps 根的卷选择直接决定要不要 UAC：

- deps 与工作区/克隆**同卷** → junction + 硬链接，**完全免提权**
- deps 在**别的卷** → 符号链接，每次都要 UAC；不是管理员就只能退化成"复制目标内容"（本机实测因符号链接实体化多占约 6.5 GB，具体取决于链接总数与依赖文件大小）

## 目录放哪儿由用户决定

不要替用户选。问清楚，并说明代价；选定后记录到
`%LOCALAPPDATA%\ai-parallel-workspace\config.json`（`{ "depsRoot": "X:\\ue_deps" }`，X 为实际盘符），以后不再问。
`-Reconfigure` 强制重问，`-DepsRoot` 单次覆盖。**不要在文档、脚本或对话里沿用其他机器的盘符与路径。**

## 版本号不用自己算

`ue_setup_helper.py` 内部读 `Engine/Build/Build.version` 并自己拼 `<deps>\<Major.Minor.Patch>`。
调用方只传**根目录**：

```
py -3 ue_setup_helper.py --root <UnrealEngine> --dest <DepsRoot> --op link
```

- 传成 `<DepsRoot>\<版本号>`（如 `X:\ue_deps\5.3.2`）会导致它去找 `<DepsRoot>\5.3.2\5.3.2\.uedependencies` 而失败；
  `Invoke-ProjectLinkHelper.ps1` 会直接拒绝这种参数（判定依据：目标目录里是否有 `.uedependencies`）
- 显示用的时候可以从 `.uedependencies` 的 3 段前缀里看到实际版本子目录，但**不要**据此拼参数

## 必须在 BatchFiles 目录下执行

官方文档写的是 `--root ..`，这个相对路径以 `BatchFiles` 为基准。
封装脚本因此会先 `Set-Location <helper 所在目录>` 再用**绝对路径**传 `--root`。

## 四种状态

`Test-CowDeps.ps1` 用"工作区里那 10 万条依赖路径能不能解析到真实文件"来判定（与版本无关）：

| 状态 | 判定 | 含义 | 修复 |
|---|---|---|---|
| `Ready` | 本地副本 ≤5% | 已共享且可达（含跨卷符号链接或同卷硬链接） | 无需处理 |
| `LocalOnly` | 本地副本 ≥90% | 每个工作区各存一份 | `Invoke-ProjectLinkHelper -Op create_and_link -MoveOp`（一次提权内完成 `--op create --move-op` + `--op link`） |
| `PartialShared` | 5% < 本地副本 < 90% | 大多是链接，少量被实体化成副本 | `Restore-WorkspaceLinks -Elevate -Approved` 换回链接 |
| `Dangling` | 有链接但目标不存在 | 共享目录丢了 | 先 `Setup.bat`，或从同版本机器拷 |
| `NotInstalled` | 无 `.uedependencies` 或文件均不存在 | 没装依赖 | 先 `Setup.bat` |

判定细节：
1. 一个依赖文件可能**本身是链接**，也可能**位于一个 junction 目录里**（此时叶子是普通文件），所以检查必须向上找最近的 reparse 祖先。
2. 当 `DepsRoot` 与工作区**同卷**时，`ue_setup_helper.py` 对单文件创建的是**硬链接（HardLink）**（无 `ReparsePoint` 属性），并把映射记入 `UnrealEngine\.link_dependencies`。`Test-CowDeps.ps1` 会结合 `LinkType -eq 'HardLink'` 与 `.link_dependencies` 识别同卷硬链接，避免误判为本地副本。
3. `ue_setup_helper.py` 的 `--op create --move-op` 只会把依赖文件和 `.uedependencies` 移出工作区到 `<DepsRoot>\<version>`，**不会**自动建回链接；必须紧接着跑 `--op link`（`Invoke-ProjectLinkHelper.ps1 -Op create_and_link` 已将两步串联）。

## `--op link` 不会覆盖已存在的文件

`_link_deps` 的 `on_access` 里对已存在路径直接 `return True` 跳过。因此：

- 它**只补缺失**的链接，幂等，可以反复跑
- 它**不会**把已经复制成实体文件的路径换回链接——那是 `Restore-WorkspaceLinks` 的职责

## 实测样例（某台开发机，2026-11-18，仅供估算量级）

| 场景 | 结果 |
|---|---|
| 无提权克隆 | 13,575 个文件符号链接退化为**复制**，克隆逻辑大小 213.64 GB（比源多 6.47 GB） |
| 提权后 `Initialize-CowDeps -Origin <源>` | 13,575 个复制品 → `SymlinkFile`，2,489 个 junction 保持不动；克隆逻辑大小 **207.17 GB**，文件数 556,081 → 542,506；`Test-CowDeps` 转为 `Ready` |
| 耗时 | 提权进程约 1–2 分钟（包含重新枚举源的 16,064 个重解析点） |

这些数字属于**那一台机器、那一个项目**（链接数、文件数、依赖大小都由具体工作区决定）。
换机器或换项目时，以 `Test-CowEnvironment.ps1` / `Test-CowDeps.ps1` 的实测输出为准，不要把这里的数字当成硬指标。

注意：卷剩余空间的读数在转换后**不一定立刻上升**（ReFS 的可用空间统计有粒度，机器上有编辑器/编译在写盘时噪声可达 ±20 GB）。
判断"是否真的省下来了"要看**克隆的逻辑大小与文件数**，或 `fsutil file queryExtentsAndRefCounts` 里的 LCN/RefCount。

## UAC 必须由用户批准

UAC 是模态弹窗，用户看到时并不知道它在做什么。所有提权入口都有硬门槛：

- `Invoke-Elevated.ps1` 没有 `-Approved` 时只打印**将要执行的完整命令**并返回 `1224`，不弹窗
- `Invoke-ProjectLinkHelper.ps1` / `Restore-WorkspaceLinks.ps1 -Elevate` / `Initialize-CowDeps.ps1`
  都透传 `-Approved`
- 正确流程：先向用户说明「要运行什么、为什么需要管理员、会动哪些文件」→ 得到同意 → 加 `-Approved`
- 用户点了 UAC 的「否」→ 返回 `1223`，**不要自动重试**，停下来问

### `--op create --move-op` 的影响

把工作区里已有的依赖文件**移动**到 deps 根，再把工作区改成链接。

- 同卷：基本是 rename，瞬间完成
- 跨卷：等于复制 + 删除，约 60 GB 真 I/O，需要目标卷有足够空间
- 只想复制不想移动：去掉 `--move-op`（更慢、需要双份空间）
