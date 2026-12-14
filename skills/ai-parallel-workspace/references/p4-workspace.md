# p4 侧：client / flush / pending / 删除

## 为什么要新建 client 而不是复用

一个 p4 client = 一份 have 列表 + 一个 root。两个工作区共用 client 会互相覆盖 root，
所以必须为克隆创建独立 client，且 **stream 相同**：这样两边提交进同一个 stream，走同一套
评审/CI 流程；冲突由 `p4 submit` 的 out-of-date 检查 + `p4 resolve` 处理，不需要任何自研合并。

## client spec 必须继承，不能手写

```powershell
p4 -c <源client> client -o     # 取模板
# 只改 Client: / Root: / Description:，清空 AltRoots
$spec | p4 client -i           # 注意：-i 从 stdin 读，不接受文件参数
```

必须原样继承的字段：

| 字段 | 为什么 |
|---|---|
| `Options` | `noallwrite ... nomodtime` 决定文件只读/时间戳语义，改了会产生假 diff |
| `SubmitOptions` | `submitunchanged` 决定提交时是否包含未修改文件 |
| `LineEnd` | `local` 与 `unix` 混用会让整个工作区文本文件显示为修改 |
| `Stream` | 决定站点的 stream |
| `View` 中的排除行 | 源 client 可能有 `-//depot/.../openspec/...` 这类排除；丢了会让被排除目录变成未跟踪文件 |

`p4 client -i` 的写法（PowerShell）：

```powershell
$lines = @(& p4 -c $src client -o)
$out = foreach ($line in $lines) {
    if     ($line -match '^Client:') { "Client:`t$newClient" }
    elseif ($line -match '^Root:')   { "Root:`t$newRoot" }
    else   { $line }
}
$OutputEncoding = [System.Text.UTF8Encoding]::new($false)
($out -join "`r`n") + "`r`n" | & p4 client -i
```

## 克隆的 `.p4config`：继承而不是重写

`New-WorkspaceClone.ps1` 写克隆根 `.p4config` 的规则：

- 读**源**的 `.p4config`，只把 `P4CLIENT` 换成新 client（`P4USER` 归一），**其余键原样保留**
  —— 这样 `P4PORT` / `P4IGNORE` / `P4CHARSET` 等行为与源完全一致
- 源没有 `.p4config` 时才退回写 `P4USER` + `P4CLIENT` 两行
- 写完把最终内容逐行打印，方便核对
- **源工作区的 `.p4config` 全程只读**，任何脚本都不会修改它
- 前提：本机 `p4 set` 里有 `P4CONFIG=.p4config`。否则 p4 会忽略克隆里的这份文件，
  回落到环境里的默认 client（很可能就是源 client），于是改动直接落到源工作区

## flush = 记录 have，不传数据

`p4 flush` 是 `p4 sync -k` 的同义词：把 file#rev 写进 client 的 have 列表，**不读也不写工作区文件**。
文件内容已经由 block clone 复制好了，这一步只是让 p4 相信"这些文件我已经有了"。

```powershell
p4 have  > have.txt          # 逐文件 rev：//depot/path#123 - <本地路径>
p4 -c <新client> -x have.args flush -q
```

要点：

- **必须逐文件带 rev**。`p4 flush //depot/.../...@<CL>` 的批量形式只在"工作区做过整视图同步"时
  才等价；只同步了部分视图的工作区（大项目里很常见，例如整视图 226 万文件而本工作区只有 46 万）
  会被标记成拥有一堆并不存在的文件，工作区直接废掉
- `p4 have` 不支持 `-m` / `-F`（本服务器版本），只能解析默认格式 `^(//[^#]+#\d+) - `
- `-x` 是 p4 全局选项，参数写在文件里，一行一个。**它按空白切分且不会剥掉引号**：
  给 `"//path with space#1"` 加引号后 p4 会把结尾的 `"` 算进 rev（报 `Invalid revision number '1"'`）。
  所以含空格的路径**不能**走 `-x`，必须作为真正的 argv 数组单独调用
- **一定要加 `-q` 并把 stdout 重定向到文件**。`p4 sync/flush` 默认每个文件打印一行，
  几十万行经过 PowerShell 管道会把整步从几分钟拖到十几分钟以上
- 实测吞吐：约 2,000 文件/秒（46 万文件 ≈ 4 分钟）；`-x` 不可用时退化为 150 条一批，会慢 5–10 倍

## pending（源工作区的未提交改动）

源 client 可能有 opened 文件。flush 只复制 have，不会复制"打开状态"，所以克隆里这些文件会
显示为"内容已改但未打开"。默认策略 `-Pending Clean`：

| 源端动作 | 处理 |
|---|---|
| `edit` / `delete` / `integrate` / `move/delete` | `p4 -d <克隆> -c <新client> sync -f "<depot>#have"` 恢复成源工作区快照对应的 `#have` 版本（避免拉取到 `#head` 新版本） |
| `add` / `branch` / `move/add` | 不在 depot 里，通过 `p4 where` 定位本地路径后直接从克隆删除本地文件 |

要保留源工作区的未提交内容就传 `-Pending Skip`，但要清楚克隆会带着这些"未打开但已修改"的文件。

## 删除

```powershell
p4 revert //...                    # 有 opened 时必须先 revert
p4 -c <client> client -d <client>  # 正常删除
p4 -c <client> client -d -f <client>  # 有 opened / 挂起变更时才需要 -f
```

注意：**`-d -f` 在部分服务器上被禁止**（报 `You don't have permission for this operation`），
所以脚本先试 `-d`，失败再试 `-f`。

删除顺序：先删 client（服务器记录），再删本地目录（不跟随链接），最后清 `_meta`。

## 不要在克隆里做的事

| 命令 | 后果 |
|---|---|
| `p4 status` / `p4 reconcile -n` | 逐文件算 digest，20 万文件 / 200 GB 级工作区要 20–40 分钟 |
| `p4 sync //...`（全量） | 会把没同步的文件全下载下来，几十 GB |
| 手工改 `.p4config` | 指向源 client，p4 命令会作用到源工作区 |
