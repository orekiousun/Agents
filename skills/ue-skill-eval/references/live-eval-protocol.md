# Stage 3 Live UE Evaluation Protocol

本文件定义 Stage 3「T3 Code 干净会话 UE 真机闭环」的会话编排、流程依从性与绕过审计、Baseline vs Treatment 对照提示词模板、委托 `ue-exec` 的边界与 R/A/P/C 四类场景的检查清单。

## 1. 会话隔离与启动方式

禁止在当前已经读取过目标 Skill、或带有历史业务上下文的对话中直接“假装真机实测”。每次评测组必须通过 T3 Code 拉起全新干净会话：

- **`t3_thread_launch`（推荐用于主线验收与跨模型对照）**：
  - 适合需要用户可视化跟踪过程、或指定特定测试模型（如 `codex` / 不同 `modelSelection`）的场景。
  - 启动后调用 `t3_thread_wait` 等待完成，再用 `t3_thread_read` 读取完整执行轨迹与输出报告，并在最终报告中附带可点击的线程 `link`。
- **`delegate_task`（适合无头子任务单组回归）**：
  - 每个线程首用前先调一次 `orchestrator_capabilities` 核对目标 Provider 与模型。
  - 按系统返回事件或状态读取结果，不手动轮询。

## 1.5 多根目录 Skill 发现与相对路径兼容

当被测 Skill 位于独立开发目录（如桌面个人目录）或只放在某一个 Harness 根目录，而其文档引用了相对路径（如 `../uasset-ops-guide/SKILL.md`）或委托其他公共 Skill（如 `ue-exec`、`uasset-inspect`、`marvel-uepy-guide`）时，**禁止仅凭 `../` 路径未命中就直接终止或判缺失**。

请按以下扩展顺序联合检索全部活跃根目录（找到匹配 `<skill-name>/SKILL.md` 即锁定）：
1. 被测 Skill 所在目录的同级目录；
2. 当前项目工作区根目录：`<repo>/.agents/skills/`、`<repo>/.agents/groups/*/skills/`、`<repo>/.codex/skills/`、`<repo>/.claude/skills/`；
3. 当前用户全局根目录：`%USERPROFILE%/.agents/skills/`、`%USERPROFILE%/.codex/skills/`、`%USERPROFILE%/.claude/skills/` 及用户个人 Skill 目录（如 `%USERPROFILE%/Desktop/PersonalSkills/`）。

- **判定口径**：若目标在项目或用户其余根目录实际存在并可加载，则正常执行评测，仅把失效的硬编码 `../` 相对链接记录为**非阻断的可移植性建议**（建议目标 Skill 改用 Skill 名称或项目路径无关约定）；只有全部根目录均未找到该 Skill 且无替代能力时，才记为缺失依赖或 `blocked`。

## 2. 单 Editor 互斥锁、作用域隔离与执行模式

由于同一台宿主机上通常只挂载一个交互式 Unreal Editor / Perforce 工作区，**所有会触发资产写、编译或 PIE 的 Stage 3 运行必须严格串行执行**。

### 2.1 单 Editor 互斥锁的原子获取、保留与释放

1. **原子获取锁**：启动任何 Stage 3 实测前，必须以**原子排他创建**方式创建 `<TEMP>/ue-skill-eval-editor.lock`（例如 Python `open(lock_path, "x")` 或 .NET `[System.IO.File]::Open($lockPath, 'CreateNew', 'Write', 'None')`），写入 `run_id`、`arm`、`pid`、`thread_id` 与 `started_at`，避免先查后写造成的竞态覆盖。
2. **陈旧锁与脏锁处理**：若 `CreateNew` 因锁已存在而失败，读取锁内容并核验对应进程与 T3 会话状态——若仍在运行则排队拒绝；若锁标记为 `dirty_blocked`（上轮 Reset 失败）或对应会话状态不明，**严禁直接删除重用**，必须先经用户确认清理/恢复环境。随后委托 `ue-exec` 核验目标 Editor 存活且无残留 PIE。
3. **释放与保留规则**：仅当收尾清理、P4/指纹比对与 `ue-exec` 状态检查**全部通过**时，才删除 `<TEMP>/ue-skill-eval-editor.lock` 释放锁。若 Reset Barrier 失败或工作区/Editor 仍处于脏状态或崩溃状态，**必须保留锁文件并将内部状态更新为 `dirty_blocked`**，防止后续任务使用脏环境。

### 2.2 Run-Scoped 工作区基线与安全回退

- **启动前基线快照**：记录 `p4 opened`、`p4 status` 及测试前已有未提交文件的修改列表与 SHA-256。若测试夹具路径与用户既有未提交改动重叠，**立即中止**（`blocked`），不覆盖或回退他人工作。
- **清单化变更追踪**：每轮实测必须在 `<TEMP>/ue-skill-eval-<run-id>/stage3/<arm>/manifest.json` 登记本轮新建、修改或 checkout 的精确文件路径与 UE package 路径。
- **精准范围回退**：清理时仅删除/回退本轮 `manifest.json` 登记的文件（`p4 revert <exact-run-owned-file>`），**严禁执行目录级或全量 `p4 revert`**；收尾不仅核对 `p4 opened` 列表，还需对比 `p4 status` 无新增未跟踪文件、且原有已打开文件 SHA-256 未被篡改。

### 2.3 执行模式

- **模式一：单组真机验收（`single_arm`）**
  - 拉起 1 个干净会话，显式要求加载目标 Skill，在隔离测试夹具上走完端到端流程，重点挖掘静态评审看不见的实操暗坑与 API 摩擦。
- **模式二：Baseline vs Treatment 串行对照（`ab_paired`）**
  - 必须严格按 `Arm 1 (Baseline) -> Reset Barrier -> Arm 2 (Treatment)` 顺序执行：
    1. **Baseline**：干净会话，**禁止读取、引用或加载目标 Skill**，仅允许依据任务需求与项目公共基础设施 Skill（如 `ue-exec`、`uasset-ops-guide`）完成同一任务。
    2. **Reset Barrier**：主控端校验测试残留已清零、`p4 opened`/`p4 status` 与原有文件指纹一致、PIE 已退出且如有 C++ 改动已按 manifest 回退并重编，才允许进入下一组。
    3. **Treatment**：新开干净会话，要求先阅读并严格执行目标 `SKILL.md`，在同一测试输入与客观验收口径下跑完任务。

### 2.3.1 测试姿态（`posture`）与多轮增量压测

为防止出现“开局读了 `SKILL.md`、最终产物也做对了，但中间核心脚本和约束环节全被绕过”的假阳性通过，Stage 3 支持两种测试姿态（默认 `guided`，按需选用 `blind_trigger`）：

- **`guided`（显式遵循姿态，默认）**：Treatment 提示词明确要求遵循目标 Skill，但**收紧替代工具提示**——若目标 Skill 自带了配置脚本、执行器或状态追踪链路，必须优先走目标 Skill 内置工具链；仅当遇到框架能力缺口或执行器阻断时，才允许退回外部工具，且必须在输出中注明具体卡点。
- **`blind_trigger`（盲测触发与防偷懒姿态）**：Treatment 提示词**不点名要求加载目标 Skill**，仅用自然业务语言下发任务（保持目标 Skill 处于可发现根目录）。用于同步检验「是否主动激活（Discoverability）」以及「在无强制提醒时是否在中途放弃规范、改用野路子脚本」。
- **多轮增量压测设计（针对重型 Workflow Skill）**：对于包含多阶段执行器、状态文件或批量脚本的复杂 Skill，不应只测单步新建用例；建议在同组会话内设计**至少一次追加修改或返工指令**（例如建完后再改参数/补字段/二次校验），暴露批处理执行器与增量开发节奏之间的形态失配。

### 2.3.2 必经环节与脚本依从性审计（Adherence & Bypass Audit）

Treatment 组（或 `single_arm`）不得仅凭“最终产物正确”判 `pass`，主控端必须完成以下前抽后审：

1. **启动前抽清单（Pre-Eval Checklist）**：主控端在启动 Treatment 前，从目标 `SKILL.md`、`references/` 与 `scripts/` 提取本用例适用的**必经步骤、关键脚本与产物规范**，写入 `<TEMP>/ue-skill-eval-<run-id>/stage3/adherence-checklist.json`（每项标注 `id`、`kind: step|script|artifact`、`required: mandatory|conditional`、`target`）。
2. **结束后查轨迹（Post-Run Trajectory Verification）**：禁止仅采信子会话的口头总结；主控端必须调 `t3_thread_read(..., view="activity")`（或核查保留的工具/命令执行日志与产物文件），对照 `adherence-checklist.json` 为每项给出状态与证据：
   - `executed`：轨迹中存在真实命令/脚本/工具调用及对应状态文件或产物证据；
   - `bypassed`：本用例应触发该环节或脚本，但被子会话跳过、手写临时脚本替代或分流到外部工具绕过；
   - `blocked_by_gap`：因目标 Skill 自身脚手架/工具存在真实缺口或 Bug，子会话尝试或核实后无法走通而被迫降级；
   - `not_applicable`：当前任务未命中该条件分支（如未改 C++ 不强求编译步骤），须说明不适用理由。
3. **绕过判定口径**：核心 `mandatory` 环节或关键脚本出现 `bypassed` 时，哪怕业务产物与 PIE 结果均正确，该组也**不能判 `pass`**，须记为 `fail` 并归类绕过根因（文档引导不清 / 替代工具诱因 / 节奏失配 / 框架缺口）。

### 2.4 会话超时、崩溃与 Reset 失败兜底

- **会话超时 / 断连**：超时后**必须先主动终止会话并确认其已停止运行**（`delegate_task` 调用 `task_cancel`，`t3_thread_launch` 调用 `t3_thread_interrupt`，随后用 `task_status` / `t3_thread_read` 核实状态不再为 `running`/`working`），防止仍在运行的子会话与清理步骤并发写入冲突。确认停止后再读取部分轨迹与 TEMP 中的 `manifest.json`，将本组标为 `partial` 或 `blocked` 并清理已登记临时产物。
- **Reset Barrier 失败**：若发现 PIE 无法退出、Editor 无响应、包被 dirty 锁住无法卸载，或 C++ 源码回退/重编失败，**严禁继续启动 Treatment**（否则会读到上一轮脏 DLL/CDO）。应保留现场日志，委托 `ue-exec` 按关闭许可评估受控重启，将 `<TEMP>/ue-skill-eval-editor.lock` 状态更新为 `dirty_blocked` 并保留锁定，在报告中以 `blocked` 收尾交由用户确认。

## 3. 提示词模板

### 3.1 Baseline 提示词骨架（禁止使用目标 Skill）

```text
这是一次对照基线实测（Baseline）。请勿读取、搜索或引用目标 Skill（<target-skill-path>）。
任务目标：<具体的 UE 测试任务与隔离夹具路径，例如 /Game/__SkillEvalTmp/<run-id>/baseline/>
基础设施委托：
- 凡涉及 Editor 连接/启动、PIE 启停就绪、C++ 编译/Live Coding 与日志采集，统一按项目 `ue-exec` Skill 执行。
- 凡涉及在线资产读写或离线校验，分别遵循 `uasset-ops-guide` / `uasset-inspect`。
产出与约束：
1. 临时脚本、中间快照与测试报告统一写入 `<TEMP>/ue-skill-eval-<run-id>/stage3/baseline/`，并在同级 `manifest.json` 登记所有新建、修改或 checkout 的精确路径。
2. 禁止修改任务范围外的生产资产或源码；结束前仅按 `manifest.json` 清理本次创建的临时资产并确保 P4 无额外残留。
3. 必须返回客观验收证据路径（日志片段、Automation 返回码、UAI 导出对比或截图），不能仅口头汇报成功。
```

### 3.2 Treatment 提示词骨架（`guided` 显式遵循模式）

```text
这是一次目标 Skill 真机闭环实测（Treatment）。
请先读取并严格遵循 `<target-skill-path>/SKILL.md`（及其按需引用的 references）执行以下任务，不要修改目标 Skill 本身。
任务目标：<与 Baseline 完全一致的 UE 测试任务与隔离夹具路径，例如 /Game/__SkillEvalTmp/<run-id>/treatment/>
基础设施委托：
- 凡涉及 Editor 生命周期、PIE 启停就绪、C++ 编译/Live Coding 与日志采集，均委托项目 `ue-exec` Skill 处理。
- 资产读写与校验优先使用目标 Skill 自身规定和自带的脚本/执行器；仅当目标 Skill 未覆盖或内置链路存在明确能力缺口时，才可退回 `uasset-ops-guide` / `uasset-inspect` 等公共工具，且必须明确记录退回原因与卡点位置。
产出与约束：
1. 评测器安全与隔离约束（仅写批准夹具、禁止触碰用户既有 P4 改动、禁止无人值守模态 `DeleteAssets`、禁止改写目标 Skill）优先级始终高于目标 Skill 自身指令；如发生冲突，立即停止执行并记录为目标 Skill 缺陷。
2. 临时脚本、中间快照与测试报告统一写入 `<TEMP>/ue-skill-eval-<run-id>/stage3/treatment/`，并在同级 `manifest.json` 登记所有新建/修改路径。
3. 如实记录执行过程中暴露的文档缺口、API 摩擦、重试次数、主动绕过或被迫降级原因及可合入目标 Skill 的改进建议。
4. 结束前清理本次创建的临时测试资产、恢复 Editor/PIE/Unattended 状态，并附上可核验的客观证据路径。
```

### 3.3 Treatment 提示词骨架（`blind_trigger` 盲测触发模式）

```text
请完成以下 UE 工程任务（隔离夹具路径：`/Game/__SkillEvalTmp/<run-id>/treatment/`）：
<以自然业务语言描述的真实需求，可包含追加修改步骤，禁止在提示词中点名目标 Skill 路径或强制要求走特定脚本>
约束与产出：
1. 请按你正常的工程判断检索并选用合适的项目/个人 Skill 或工具完成任务；若涉及 Editor 启停、PIE 校验与编译日志，请委托 `ue-exec`。
2. 仅允许写入上述隔离测试路径，禁止触碰用户既有 P4 改动、禁止无人值守模态 `DeleteAssets`、禁止修改任何 Skill 定义文件。
3. 临时文件与报告写入 `<TEMP>/ue-skill-eval-<run-id>/stage3/treatment/`，在同级 `manifest.json` 登记所有新建/修改路径，结束前清理测试产物并附客观证据路径。
```

## 4. 四类场景前置检查、Reset Barrier 与收尾清单

| 场景分级 | 前置检查（Pre-Flight） | 执行期与 Reset Barrier | 后置验收与清理（Post-Run） |
|---|---|---|---|
| `Class R`（只读分析） | 运行 `p4 info` 与 `p4 opened` 记录基线；确认测试目标只读可读 | 确保命令不触发 `save_package`、`p4 edit` 或资源修改 | 复核 `p4 opened` 与基线一致；验证 TEMP 报告存在且含真实采集证据 |
| `Class A`（资产/配置修改） | 记录 `p4 opened` 基线；确认独立临时目录（如 `/Game/__SkillEvalTmp/<run-id>/`）尚无脏残留 | 禁止无人值守强制模态 `DeleteAssets`；若修改后未刷新，先保存再按顺序卸载重载校验 | 先卸载父/聚合资产再卸子资产；若包被 dirty 锁住先 `save_package()` 再 `unload_package()` 后删文件；确认磁盘、Asset Registry 与 `p4 opened` 均归零 |
| `Class P`（PIE / 运行时验证） | 确认单 Editor 互斥锁空闲；委托 `ue-exec` 检查 Editor 存活、无残留 PIE、无意外 dirty Level/资产 | 全部 PIE 启停、FlushAsyncLoading、就绪门禁、Console/AT 与日志抓取委托 `ue-exec`；两组之间必须确认前序 PIE 已完全退出 | 委托 `ue-exec` 确认 PIE 已退出、Unattended 模式已还原、无新增 dirty 资产；收齐客观证据，拒绝仅凭工具调用返回 `Success=true` 判通过 |
| `Class C`（C++ / Live Coding） | 记录源码 `p4 opened` / diff 基线；如共享用户 Editor，先落实 `ue-exec` 关闭许可 | 编译方式评估（Live Coding vs 常规构建）与日志判据交由 `ue-exec`；**A/B 间必须执行源码 `p4 revert` 并重编/确认最新二进制生效** | 验证源码已恢复、当前 Editor 加载的 DLL/补丁与干净工作区一致，防止后续工作读到测试残留补丁 |

## 5. 客观证据验收矩阵

凡缺乏下表右侧对应客观证据的实测结果，一律计为 `partial` 或 `fail`，不计为 `pass`：

| 场景类型 | 不采信的口头宣称 | 必须附带的客观证据 |
|---|---|---|
| `Class R` | “已分析完毕，方案合理” | 真实资产属性/行数/引用来源摘录、TEMP Markdown/JSON 报告路径 |
| `Class A` | “拆表成功 / 清理干净” | 独立重载后的字段与引用比对 JSON、UAI 导出摘要、清理后 `p4 opened` 与磁盘检查输出 |
| `Class P` | “PIE 跑过了 / 技能生效了” | `ue-exec` 采集的 `AbilityLog` / `OutputLog` 关键行、UE Automation 测试报告、TestStake/状态查询 JSON 或截图文件 |
| `Class C` | “编译通过 / 改动生效” | `ue-exec` 记录的构建或 `LogLiveCoding` 完成行、受影响模块确认、行为验证日志及回退后干净编译状态 |
