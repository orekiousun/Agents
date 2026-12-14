# 复制语义与重解析点

## 复制这一步做什么

```powershell
robocopy <src> <dst> /E /COPY:DAT /DCOPY:T /MT:32 /R:1 /W:1 /XJ /NP /NJH /NFL /NDL /XD <绝对路径...> /XF <文件名...>
```

- `/E` 含空目录；`/COPY:DAT` 复制数据/属性/时间戳；`/DCOPY:T` 目录时间戳
- `/NFL /NDL` 省去数十万条逐文件成功日志输出，避免 32 线程争抢全局日志锁（错误、重试及末尾统计表仍会完整写入 `_meta\<name>.robocopy.log`）
- `/XJ` **跳过重解析点**（junction 与符号链接）。这是有意的：robocopy 无法重建链接，
  跟随它会把外部依赖内容真拷进来，跳过则事后再建
- `/XD` 必须给**绝对路径**；给 `UnrealEngine\.vs` 这种相对路径不会匹配
- 退出码 0–7 都是成功变体，≥8 才是失败

在 ReFS 同卷内，这一步的每个文件都是 block clone：不产生数据写入，只增加元数据
（实测 46–54 万文件、200 GB 级的工作区，物理增量约 2–4 GB，约 1–2%）。

## 重解析点的三类

| 类型 | 判定 | 重建方式 | 需要提权 |
|---|---|---|---|
| `Junction`（目录） | `LinkType = Junction` | `New-Item -ItemType Junction` | 否 |
| `SymlinkDir` | `LinkType = SymbolicLink` 且是目录 | `New-Item -ItemType SymbolicLink` | 是 |
| `SymlinkFile` | `LinkType = SymbolicLink` 且是文件 | 符号链接失败时依次退：同卷硬链接 → 复制目标内容 | 视情况 |

真实工作区里的典型构成（本机实测）：2,489 个 junction + 13,575 个文件符号链接，
**全部指向工作区之外**的共享依赖根（如 `X:\ue_deps\<引擎版本>`；p4 工作区用 junction 共享第三方依赖以省空间）。
数量随项目与引擎版本而变，参考时必须按实际盘点结果为准。

## 目标重写规则（最容易出错的地方）

```
记录的目标路径
├─ 落在 <源根> 之下      → 重写为 <克隆根>\<相对路径>     ← 必须！
├─ 其它绝对路径          → 原样保留                        ← 共享只读依赖
└─ 相对路径              → 保持相对
```

**为什么必须重写**：如果克隆里有一个链接仍然指向源工作区内部，通过它写文件会**静默修改源工作区**。
这类问题不会报错，只会在某一天发现源工作区的文件莫名其妙变了。
`Test-CloneIntegrity.ps1` 会把"没有链接指回源"作为硬断言。

外部目标（如共享依赖根 `X:\ue_deps`）**原样保留**才是正确行为：源工作区本来就是这么共享这份只读依赖的。

## 重建的两个细节

1. **先删占位**：不同版本的 robocopy 对 `/XJ` 下符号链接的处理不同（新版一并排除，老版会跟随复制
   内容）。重建脚本因此对已存在的目标位置先做"不跟随"删除，再建链接 —— 幂等，可反复运行。
2. **父目录**：`/XJ` 跳过的是整个条目，父目录可能不存在，创建链接前要 `New-Item -Force` 补齐。

## 删除克隆为什么危险

`Remove-Item -Recurse` / `rd /s` 在遇到 junction 时的行为因版本而异，历史上出现过跟随链接
递归删除的情况。克隆里有成千上万个 junction 指向工作区外的共享依赖根（一份完整的 UE 依赖树约 60 GB），
一旦跟随，会把**源工作区正在使用的共享依赖**一起删掉。

正确做法：遍历时先判断 reparse 属性，链接用 `Directory.Delete(path, $false)` 只删链接本身，
普通文件才删除。`Remove-TreeWithoutFollowingLinks` 就是干这个的。

另外 p4 工作区里的文件是**只读**的，删除前要清 `ReadOnly` 属性，否则 `File.Delete` 抛异常。

## 增量同步与注意事项

- **拉取 Perforce 新提交优先在克隆内局部 `p4 sync <路径>`**：直接更新文件同时保持服务器 `p4 have` 列表一致。
- 若确需用 `robocopy /MIR` 从源工作区镜像同步文件到克隆：
  1. **必须加 `/XF .p4config`**：否则会把克隆的 `.p4config` 覆盖成源工作区的 `P4CLIENT`，后续提交会落回源工作区！
  2. **必须加 `/XJ` 且保持相同的 `/XD <绝对排除路径>`**。
  3. 同步后必须重跑链接恢复（脚本默认从 `_meta\<name>.clone.json` 读取 `excludeDirs` 并从 `_meta\<name>.links.json` 读取缓存清单）：
     ```powershell
     & "<SKILL_DIR>\scripts\Restore-WorkspaceLinks.ps1" -Source <源> -Destination <克隆> [-Rescan]
     ```
  4. 若源工作区做过 `p4 sync`，镜像文件后还需对新版本执行 `p4 flush`，否则克隆的 `p4 have` 版本号仍停留在克隆创建时刻。
