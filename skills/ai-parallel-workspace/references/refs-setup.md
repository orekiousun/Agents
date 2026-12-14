# ReFS / Dev Drive 池

## 为什么必须是 ReFS

Windows 上唯一"透明、零维护"的写时复制是 **ReFS block cloning**：

- 复制时只重映射簇（VCN→LCN），不读不写数据
- 之后任何写入（包括 truncate、mmap 写、原地覆盖）由文件系统按 **簇** 自动复制
- 对应用完全透明：不需要断链、不需要特殊 API、不怕编辑器原地保存

NTFS **不支持** block cloning（ReFS 独有的功能项），所以 NTFS 上只能真拷贝。
`CopyFile` 系列在 Windows 11 24H2 / Server 2025 起会自动使用 block cloning，但**仅限 ReFS/SMB 目标**。

| 机制 | 读 | 写 | 结论 |
|---|---|---|---|
| ReFS block clone | 共享簇 | 按簇复制 | ✅ 适合编译负载 |
| ProjFS / P4VFS | 读取即实体化 | 整文件水化 | ❌ 编译会把全量数据落盘 |
| WinFsp 用户态 FS | 可分层 | 可自研 CoW | ❌ 小 IO 与 mmap 性能不可接受 |
| 硬链接 | 共享数据 | **直接改到源文件** | ❌ 只适合完全只读 |

## 客户端 SKU 的限制

Windows 11 客户端**不能**把任意卷格式化成裸 ReFS；ReFS 只能通过 **Dev Drive** 路径创建：

```
Format-Volume -DriveLetter <X> -DevDrive -NewFileSystemLabel CoWPool -Confirm:$false
# 或者
Format <X>: /DevDrv /Q
```

- 卷**无法转换**，只能格式化（数据清空）；设备管理里也没有裸 ReFS 选项
- 最小 50 GB
- 不能是 C:、不能是动态磁盘、不能是热插拔/可移动盘
- `fsutil devdrv query` 显示 `Developer volumes are enabled` 才可用；企业组策略可能禁用

## 三条路线

| 路线 | 命令要点 | 优点 | 代价 |
|---|---|---|---|
| A 整盘格式化 | `Format-Volume -DriveLetter X -DevDrive` | 最快、无 VHD 层 | 清空该盘 |
| B 缩容 + 新分区 | `Resize-Partition -DriveLetter X -Size <保留大小>` → `New-Partition` → `Format-Volume -DevDrive` | 保留原有数据 | 缩容可能被不可移动文件挡住 |
| C VHDX | `New-VHD -Dynamic` → `Mount-VHD` → `Initialize-Disk` → `New-Partition` → `Format-Volume -DevDrive` | 不动分区、可迁移 | 多一层 VHD；`Mount-VHD` 不持久，需要登录计划任务 |

`Initialize-CowPool.ps1 -DriveLetter X` 会打印上述命令，不会执行。

## 簇大小

默认 4 KB，对克隆工作区是**正确选择**：

- 改 1 字节只复制 4 KB；64 KB 簇会放大 16 倍
- 4 KB 簇的唯一代价是大文件顺序 IO 的元数据略多
- 定好后不能改（要重建卷）。`Get-Volume -DriveLetter X | Select AllocationUnitSize` 可查

## 建好后

```powershell
fsutil devdrv query <X>:        # 需要提权；确认 trusted
fsutil fsinfo refsinfo <X>:     # 需要提权；看 ReFS 版本与簇大小
```

- 标记受信任后 Defender 进入 performance mode（异步扫描）
- **ReFS 不能 shrink**，一次给够
- 池最好放在**与源工作区不同的物理盘**上，并行编译时 IO 不打架

## 验证 block clone 真的生效

不要只看"卷类型是 ReFS"，要实测：写 64 MB 随机数据 → 记录剩余空间 → `Copy-Item` 复制 → 再记录。
复制这一步的消耗应接近 0（只有目录项和尾部簇）。若消耗 ≈ 64 MB，说明走的仍是真拷贝。

`Initialize-CowPool.ps1` 在卷已是 ReFS 时会自动跑这个探针。
