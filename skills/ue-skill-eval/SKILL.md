---
name: ue-skill-eval
description: >
  用于对 Unreal Engine Skill 执行静态/去重门禁或全流程真机闭环评测：调用 skillevaluator 完成 Tier 1/2 检查，并按需拉起干净 T3 Code 会话实测与对照。
  适用于 Skill 质量评审、静态巡检、改动回归与真机验收；Do NOT use for 直接开发业务功能、普通游戏测试或自动修改目标 Skill。
metadata:
  author: jiangyang05
  tags:
    - unreal-engine
    - skill-evaluation
    - skillevaluator
    - t3-code
---

# UE Skill Eval

## Purpose

静态文档评审（`skillevaluator` Tier 1/2）能检查 Frontmatter 规范、PII/安全风险、LLM Rubric 质量与上下文冗余，但无法发现 Unreal Editor 运行期陷阱——例如资产删除触发模态弹窗死锁、程序化配置后内存缓存未重载、先卸子表导致父表引用变 `null`、`FixupRedirectors` 返回 `0` 却未真正清理，或 PIE / C++ 对照间的状态串台。

此外，原版 `skillevaluator tier3` 依赖 Docker 或 Linux 沙盒，无法直连宿主机上的 Windows Unreal Editor 与 Perforce 工作区。本 Skill 将评测收敛为「**Stage 1 静态与 Rubric 门禁 + Stage 2 去重门禁 + Stage 3 T3 Code 干净会话 UE 真机闭环**」，并把 Editor 启停、PIE 生命周期、C++ 编译/Live Coding 与日志采集等底层操作直接委托给项目现有 `ue-exec` Skill，使本流程聚焦于评测编排、场景隔离、前后复位校验与改进建议输出。

## Scope

- **适用范围**：
  - 评测任意 UE 领域 Skill（只读分析类、资产/DataTable/Cue 修改类、PIE 运行时验证类、C++/Live Coding 类及其混合场景）。
  - 执行 `skillevaluator` Stage 1 / Stage 2 门禁（支持直连官方 Key 或通过本地 `codemaker_proxy.py` 转发网关）。
  - 在 T3 Code 中拉起干净会话执行单组真机验收（`single_arm`）或严格串行的「Baseline（不带 Skill）vs Treatment（带 Skill）」对照实测（`ab_paired`）。
  - 汇总静态评分、真机暴露缺陷与可合入目标 Skill 的改进建议，产出统一评测报告。
- **不适用范围**：
  - 不用于直接开发游戏业务功能、修复业务 Bug 或绕过目标 Skill 直接做生产资产/代码变更。
  - 不在本文档内重复实现 Editor 连接、PIE 启停、C++ 编译或日志抓取细则（统一委托 `ue-exec`、`uasset-ops-guide` 与 `uasset-inspect`）。
  - 不在未经用户明确授权时自动修改被测 Skill 文件，也不运行 Docker/Harbor Linux 沙盒。
- **落盘与工作区边界**：
  - 评测期间产生的所有中间产物、日志、快照与汇总报告统一写入系统 TEMP 独立目录 `<TEMP>/ue-skill-eval-<run-id>/`，零修改项目业务源码或生产资产（经确认的隔离测试夹具除外）。

## Prerequisites

按当前评测阶段按需加载对应参考文档，不预读全部文件：

| 场景 / 需要 | 加载文档 |
|---|---|
| `skillevaluator` 命令参数、官方 Provider 与 `codemaker_proxy.py` 环境变量 | [references/skillevaluator-setup.md](references/skillevaluator-setup.md) |
| Stage 3 T3 会话拉起、Baseline/Treatment 提示词模板、R/A/P/C 隔离与复位清单 | [references/live-eval-protocol.md](references/live-eval-protocol.md) |
| 统一评测汇总报告模板（`eval-summary.md` / `eval-summary.json`）与结论判定口径 | [references/report-schema.md](references/report-schema.md) |

- **项目委托 Skill**：
  - `ue-exec`：负责 Editor 发现/启动/重连、PIE 启停与就绪门禁、C++ 编译与 Live Coding 触发、Console/AT 路由、Editor/AbilityLog 采集及 Unattended 状态恢复。
  - `uasset-ops-guide` / `uasset-inspect`：负责在线资产安全读写与离线 `.uasset` 验证。
- **本地工具与脚本依赖**：
  - `skillevaluator` CLI（`tier1`、`tier2`、`quality-check`、`rubric-eval`、`pii-scan`），运行环境要求 **Python 3.12–3.14**（如首次使用尚未安装，按本 Skill 第一步预检提示安装或降级运行）。
  - 内部 CodeMaker 网关默认配置已内置于 [scripts/codemaker_proxy.py](scripts/codemaker_proxy.py)：默认上游 `https://api-code-maker.nie.netease.com/openai/v1`、默认模型 `gpt-6.2-sol`，可从 `https://console-auth.nie.netease.com/mymessage/mymessage` 获取 `v2token` 作为 API Key。
  - Stage 3 真机实测需可用 Perforce (`p4`) 环境检查工作区洁净度，以及运行中或可由 `ue-exec` 启动的 Unreal Editor。

## Available Scripts

| Script | Purpose | Usage |
|---|---|---|
| `scripts/codemaker_proxy.py` | 本地 OpenAI 兼容转发代理（剥离 `response_format` 防 422，并提供 `local-ngram-512` `/v1/embeddings` 与 `/health` 探活） | `python scripts/codemaker_proxy.py --host 127.0.0.1 --port 8787`；在支持 `run_script` 的宿主环境中亦可通过 `run_script("codemaker_proxy.py", ["--host", "127.0.0.1", "--port", "8787"])` 启动，支持 `--upstream` 覆盖上游网关 |

## Instructions

1. **首次环境预检、用户级配置复用与缺件引导**：
   - 运行 `python --version`（确认 **3.12–3.14**）与 `skillevaluator --version`；同时检查**当前进程环境变量与 Windows 用户级环境变量**（`[System.Environment]::GetEnvironmentVariable($k, "User")`）是否已配置 `SKILL_EVAL_LLM_API_KEY`、`OPENAI_API_KEY`、`NVIDIA_API_KEY` 或 `ANTHROPIC_API_KEY`（切勿打印或写入明文 Key）。
   - 若用户级环境变量已有有效 Key（已开会话未刷新进程 env 时直接读入当前命令进程内存使用），**直接复用，不得重复向用户索要**；仅当进程与用户级均未配置，或上游返回 `403 Token is expired` 时，引导用户打开 `https://console-auth.nie.netease.com/mymessage/mymessage` 复制 `v2token` 经 T3 Code 安全密钥输入卡片传入，并在获得 Key 后建议执行一次用户级持久化（`SetEnvironmentVariable(..., "User")`），配好一次后后续所有会话自动复用。
   - **未安装 `skillevaluator` 时**：按 [references/skillevaluator-setup.md](references/skillevaluator-setup.md) 给出安装命令 `python -m pip install --upgrade "skillevaluator[tier2,security]"`，询问用户是「现在安装后继续全流程」还是「跳过 Stage 1/2，仅跑 Stage 3 真机闭环实测（报告记为 `partial`、`stage1/stage2: not_run`）」。
   - **仍无 API Key 时**：明确告知免 Key 能力边界——离线静态检查（`quality-check`、`pii-scan`、`harness-check`、`tier1 --no-llm --skip secrets`）及 **Stage 3 真机闭环实测**均不需要 `SKILL_EVAL_*` Key，仅 `rubric-eval` 与重复簇复判需要 Key。

2. **确认评测范围、多根目录 Skill 发现与风险分级**：
   - 记录目标 Skill 根目录、`SKILL.md` 的 SHA-256 指纹，并在系统 TEMP 下创建唯一运行目录 `<TEMP>/ue-skill-eval-<run-id>/`。
   - **多根目录 Skill 发现与跨引用放宽**：当按名称定位被测 Skill、解析委托 Skill（`ue-exec`、`uasset-ops-guide`、`uasset-inspect`、`marvel-uepy-guide`）或核查目标 Skill 内的外部引用链接时，按 [references/live-eval-protocol.md](references/live-eval-protocol.md) 统一检索全部活跃根目录（目标同级目录、项目 `.agents/skills` / `.agents/groups/*/skills` / `.codex/skills` / `.claude/skills`、用户 `%USERPROFILE%/.agents/skills` / `.codex/skills` / `.claude/skills` / 个人 Skill 目录）。若 `../xxx/SKILL.md` 相对路径在当前目录下失效但在其他活跃根目录存在，**自动解析到真实根目录并继续执行**，仅在报告中记录为「非阻断可移植性建议（建议改用 Skill 名或路径无关写法）」，不得判为缺失依赖阻断。
   - 确认本次执行的阶段（仅 Stage 1/2 门禁，或完整三阶段）、Stage 3 模式（`single_arm` 单组验收 vs `ab_paired` 串行对照）、测试姿态（`guided` 显式遵循 vs `blind_trigger` 盲测触发防偷懒）及目标测试模型。
   - 依据下表判定被测 Skill 的真机风险等级；**混合场景（如同时改资产与跑 PIE）取所有命中的分级约束之并集**。涉及 `Class A/P/C` 写入或 Editor 重启时，先与用户确认临时测试目录及影响范围，再进入实测：

| 分级 | 典型被测 Skill 场景 | 核心隔离、委托与复位约束 |
|---|---|---|
| `Class R`（只读分析） | 离线查表、方案评审、只读日志/蓝图分析 | 零项目资产/源码/P4 修改；评测日志与报告仅写入 `<TEMP>/ue-skill-eval-<run-id>/` |
| `Class A`（资产/配置修改） | DataTable 拆分、Cue/DA 创建与引用修复 | 限定独立临时 UE 目录（如 `/Game/__SkillEvalTmp/<run-id>/`）或批准夹具；前后核对 `p4 opened` 与 `p4 status`/指纹；仅清理本次 manifest 登记的产物；禁无人值守强行模态 `DeleteAssets`，按先依赖后被依赖顺序卸载并清理 |
| `Class P`（PIE / 运行时验证） | 技能触发、木桩测试、Automation/Smoke | 单 Editor 严格串行互斥（持锁运行）；底层 Editor 连接、PIE 启停就绪、日志与状态采集直接委托 `ue-exec`；必须产出客观证据，拒绝口头通过 |
| `Class C`（C++ / Live Coding） | 源码改动、Live Coding 补丁、构建验证 | 严格串行；编译/Live Coding 触发与日志核验委托 `ue-exec`；轮次间仅对本次 manifest 改动源码执行 `p4 revert` 并确认重新编译/二进制一致，防止对照串台；重启共享 Editor 遵循 `ue-exec` 关闭许可 |

3. **执行 Stage 1（`skillevaluator` 静态与 LLM 评审门禁）**：
   - 按 [references/skillevaluator-setup.md](references/skillevaluator-setup.md) 运行 `skillevaluator quality-check`、`skillevaluator pii-scan`、`skillevaluator rubric-eval`（有 Key 时）与 `skillevaluator tier1`，报告输出到 `<TEMP>/ue-skill-eval-<run-id>/stage1/`。
   - 若上游网关拦截 `response_format`，先校验内置脚本 `scripts/codemaker_proxy.py` 存在并在 `127.0.0.1:8787` 完成端口进程归属校验与 `/health` + `/v1/embeddings` 探活（探测失败即中止并清理自启进程），切勿把原始 API Key 写入报告或仓库文件。
   - **门禁阻断规则**：`quality-check`（< 70）、`pii-scan`/`security-scan` 高危违规或 `rubric-eval`（总分 < 70 或任一指标 < 7/10）未通过时，默认**阻断进入 Stage 3**（除非用户明确批准带缺陷继续实测）；仅因本机缺少可选工具（如未装 `gitleaks`/`semgrep`）或无 Key 运行 `--no-llm` 产生的 `incomplete_scans`/`skipped` 不阻断 Stage 3，但必须在报告中如实标记，不可宣称全项通过。

4. **执行 Stage 2（`skillevaluator` 去重门禁）**：
   - 运行 `skillevaluator tier2`（需要跨 Skill 查重时传入 `--catalog`），输出到 `<TEMP>/ue-skill-eval-<run-id>/stage2/`。
   - 若 `tier2` 存在未豁免重复簇导致的 `fail` 或工作上限导致的 `incomplete`，同样默认**阻断进入 Stage 3**（需用户明确授权豁免方可继续）。若网关禁用 `/v1/embeddings`，通过内置 `scripts/codemaker_proxy.py` 的 `local-ngram-512` 执行并在最终报告中披露本地哈希向量在深层语义召回上的局限。

5. **执行 Stage 3 前置检查、原子加锁与干净会话编排**：
   - 在拉起真机测试前，检查 `p4 info` 并记录 `p4 opened`、`p4 status` 及原有已打开文件的 SHA-256 基线（若原有未提交改动与测试目录重叠则立即中止）；按 [references/live-eval-protocol.md](references/live-eval-protocol.md) 原子创建单 Editor 互斥锁 `<TEMP>/ue-skill-eval-editor.lock`，并委托 `ue-exec` 核对 Editor 存活、无残留 PIE 且无意外 dirty 资产。
   - **抽检清单与多轮用例**：启动 Treatment（或 `single_arm`）前，从目标 Skill 提取适用的必经步骤、关键脚本与产物约束到 `<TEMP>/ue-skill-eval-<run-id>/stage3/adherence-checklist.json`；若被测为多阶段重型 Workflow Skill，建议在用例中包含至少一次追加修改，以暴露批处理与增量节奏失配。
   - 使用 `t3_thread_launch`（需用户可见或指定跨模型时）或 `delegate_task`（后台隔离评审时）拉起**干净会话**，严禁复用已加载目标 Skill 或残留业务上下文的旧会话。
   - **约束优先级**：本评测器的安全与隔离约束（仅写批准夹具、禁止触碰用户既有 P4 改动、禁止无人值守模态 `DeleteAssets`、禁止改写目标 Skill）**始终高于**目标 Skill 自身指令；若二者冲突，立即停止执行并将冲突记录为被测 Skill 缺陷。
   - 所有会接触 UE Editor 的实测任务**严格串行**执行：在 `ab_paired` 对照模式下，先跑 **Baseline（提示词明确禁止读取或加载目标 Skill）**，通过 **Reset Barrier（状态复位门禁）** 确认环境洁净后，再跑 **Treatment（`guided` 要求遵循目标 Skill，或 `blind_trigger` 不点名触发测试）**；若会话超时，必须先取消并确认超时会话已完全停止运行再执行清理，且在 Reset Barrier 失败时严禁启动后续组别。
   - 在实测提示词中显式声明：Editor 生命周期、PIE 启停就绪、C++ 编译/Live Coding 与日志采集委托 `ue-exec`；资产修改与校验优先走目标 Skill 自带脚本/执行器，仅遇明确缺口才退回 `uasset-ops-guide` / `uasset-inspect` 并记录卡点。

6. **执行后置状态校验、异常恢复与互斥锁处置**：
   - 读取各实测会话结果（`t3_thread_read` / `task_status`），并调 `t3_thread_read(..., view="activity")` 或命令执行轨迹对照 `adherence-checklist.json` 逐项核查必经环节与脚本命中率（`executed` / `bypassed` / `blocked_by_gap` / `not_applicable`），同时核查客观证据（TEMP 报告、UAI 导出差异、AbilityLog/Editor 日志关键字、Automation 返回码、状态查询或截图）；缺少客观证据或发生核心必经环节/脚本 `bypassed` 的，均不可判 `pass`（绕过记为 `fail`）。
   - 对 `Class A` 临时资产执行安全清理：先卸载引用方/聚合资产，再卸载被引用子资产；遇到 dirty 包锁定时先 `save_package()` 释放写锁再 `unload_package()`，然后仅清理本次 run manifest 登记的临时文件，严禁执行全目录无差别 `p4 revert` 或无人值守模态 `DeleteAssets`。
   - 对 `Class P/C` 委托 `ue-exec` 确认 PIE 已停止、Unattended 状态已恢复且仅将本次改动源码按 manifest 回退并重编；随后复查 `p4 opened`、`p4 status` 及原有文件 SHA-256 与基线完全一致，并关闭本次自启的 `scripts/codemaker_proxy.py` 进程。
   - **互斥锁处置规则**：仅当上述清理、状态校验与环境复位全部通过时，才删除 `<TEMP>/ue-skill-eval-editor.lock` 释放锁；若复位失败或 Editor/工作区仍处于脏状态或崩溃状态，**必须保留锁文件并将状态更新为 `dirty_blocked`**，防止后续评测复用脏实例。

7. **输出统一评测报告与改进建议交接**：
   - 依据 [references/report-schema.md](references/report-schema.md) 在 `<TEMP>/ue-skill-eval-<run-id>/` 生成 `eval-summary.md` 与 `eval-summary.json`。
   - 报告须汇总 Tier 1/2 指标、Stage 3 环节/脚本依从性矩阵（`adherence_matrix`）、真机暴露出的静态检查漏报问题与绕过根因清单（症状、根因、证据路径），以及按章节给出的可合入目标 `SKILL.md` / `references/` 的修改建议；未经用户明确批准，不直接改写目标 Skill。

## Examples

### Example 1: 完整三阶段评测（资产修改类 `Class A`，单组真机验收）

**用户输入：** “帮我完整评测一下 `$env:USERPROFILE\Desktop\PersonalSkills\datatable-split`，检查 Tier 1/2 门禁评分并在真实 UE Editor 中验证是否存在运行期缺陷。”

**执行动作：**
1. 创建运行目录 `<TEMP>/ue-skill-eval-20261203-dt/`，判定为 `Class A`，记录 `p4 opened`、`p4 status` 与既有文件指纹基线，并确认测试路径 `/Game/__SkillEvalTmp/eval_dt/`。
2. 启动本地代理并依次执行 Stage 1 与 Stage 2 全套检查：
   ```powershell
   $skill  = "$env:USERPROFILE\Desktop\PersonalSkills\datatable-split"
   $outDir = "$env:TEMP\ue-skill-eval-20261203-dt"
   skillevaluator quality-check $skill -r cli,json -o "$outDir\stage1"
   skillevaluator pii-scan      $skill -r cli,json -o "$outDir\stage1"
   skillevaluator rubric-eval   $skill -r cli,json -o "$outDir\stage1"
   skillevaluator tier1         $skill -r cli,json,html -o "$outDir\stage1"
   skillevaluator tier2         $skill -r cli,json,html -o "$outDir\stage2"
   ```
3. 原子获取 `<TEMP>/ue-skill-eval-editor.lock` 后，拉起干净 T3 Code 会话（`t3_thread_launch`）执行单组真机验收：在临时测试目录下按 `datatable-split` 完成拆表、Composite 聚合、先父后子卸载重载校验与安全清理。
4. 复查 `p4 opened`/`p4 status` 无新增残留并释放锁，汇总静态分数、真机暴露的问题（如卸载顺序、模态删除死锁）与改进建议到 `eval-summary.md` / `eval-summary.json`。

### Example 2: PIE 运行时 Skill 对照评测（`Class P`，串行 `ab_paired` 委托 `ue-exec`）

**用户输入：** “用 `codex` 跑一轮新写的技能测试 Skill，对比不带 Skill 和带 Skill 在 PIE 里测木桩伤害的表现。”

**执行动作：**
1. 跑完 Stage 1/2 并通过静态门禁后判定真机场景为 `Class P`，原子持锁并委托 `ue-exec` 确认单 Editor 闲置且无残留 PIE。
2. **Arm 1 — Baseline**：调用 `t3_thread_launch` 指定 `codex` 模型开启干净会话，提示词明确禁止读取目标 Skill，仅允许使用 `ue-exec` 连 Editor、开 PIE、抓 `AbilityLog` 与木桩数值，等待结束并核验结果。
3. **Reset Barrier**：通过 `ue-exec` 确认 PIE 已退出、Unattended 已还原、无新增 dirty 资产且 `p4 opened`/`p4 status` 与基线一致。
4. **Arm 2 — Treatment**：新开干净 `codex` 会话加载目标 Skill 跑同一用例；清理后释放互斥锁，比较两者在客观日志证据、重试次数与流程遵循度上的差异，输出对照结论到 `eval-summary.md`。

### Example 3: 仅运行 Stage 1 + Stage 2 门禁（无 UE Editor 参与）

**用户输入：** “我刚写完一个 Skill 草稿，先帮我通过代理跑下 `skillevaluator` 静态检查、Rubric 评审和 Tier 2 查重，先不动编辑器。”

**执行动作：**
1. 检查当前技能目录下的 `scripts/codemaker_proxy.py` 存在且端口 `8787` 校验通过后启动并完成 `/health` 与 `/v1/embeddings` 探活，设置 `SKILL_EVAL_LLM_PROVIDER="openai-compatible"`、`SKILL_EVAL_LLM_MODEL="gpt-6.2-sol"` 与 `SKILL_EVAL_EMBEDDING_MODEL="local-ngram-512"`。
2. 依次运行 `quality-check`、`pii-scan`、`rubric-eval`、`tier1` 与 `tier2`，将结果写入 `<TEMP>/ue-skill-eval-<run-id>/stage1` 与 `stage2`。
3. 将 Stage 3 标为 `not_run`（如实注明缺少 `gitleaks` 导致的 `incomplete_scans`），停止临时代理进程并交付评分明细与文档修订建议。

### Example 4: `Class C`（C++ / Live Coding）Reset 失败的阻断与恢复

**用户输入：** “对一个指导 Live Coding 修复技能 Bug 的 Skill 做 `ab_paired` 实测，如果中间 Live Coding 崩溃或回退失败怎么处理？”

**执行动作：**
1. 按 `Class C` 原子获取 `<TEMP>/ue-skill-eval-editor.lock` 并记录源码 `p4 opened`/`p4 status` 与原有文件指纹基线后启动 Baseline 会话，所有编译与日志采集委托 `ue-exec`。
2. 若 Baseline 收尾后在 Reset Barrier 检测到 `LiveCoding` 崩溃或测试改动文件未按 manifest 完成 `p4 revert` 与重编：立即确认前序会话已终止、保留编译与崩溃日志，**严禁启动 Treatment**。
3. 将互斥锁状态更新为 `dirty_blocked` 并保留锁定（避免后续任务使用未清理的脏 Editor/DLL），在输出 `overall_verdict: blocked` 报告中列出未恢复文件与阻断原因，交由用户确认按 `ue-exec` 关闭许可执行重启恢复后再复测。

### Example 5: 不适用范围请求（边界拒答与分流）

**用户输入：** “直接帮我进 PIE 测一下英雄 1015 的技能伤害对不对，如果公式错了再把 C++ 改了。”

**执行动作：** 识别为直接业务调试与代码修改任务，而非对某个 Skill 进行质量或实测评测；拒绝在 `ue-skill-eval` 流程中继续，停止操作并分流至项目 `ue-exec` 或对应英雄技能研发流程。

## Limitations

- 原版 `skillevaluator tier3`（Docker 或 Linux local 模式）在原生 Windows 上不可用且与宿主机 UE Editor / Perforce 隔离，本 Skill 的 Stage 3 依赖宿主机 T3 Code 会话编排实现真机闭环，不生成 Harbor/Docker 镜像产物。
- 使用 `codemaker_proxy.py` 的本地 `/v1/embeddings`（`local-ngram-512`）时，仅基于词与字符 3-gram 哈希向量检测文本/结构重复，语义近义改写的召回率低于神经网络 Embedding 模型；报告中必须标注所用向量后端。
- 本机若未安装 `gitleaks`、`semgrep` 或网关剥离 `response_format` 导致 `skillspector-llm` 格式恢复耗尽，`tier1` 总状态可能为 `incomplete`；需分别查验核心子项（`quality-check`、`rubric-eval`、`pii-scan`、`tier2`）并透明记录未完成扫描项。
- 单机单一 Unreal Editor 决定所有涉及编辑器或 PIE 的真机测试必须严格串行执行；1～2 轮的 Baseline vs Treatment 对比仅作为定性工程信号，不构成统计学显著基准。

## Troubleshooting

| Error | Cause | Solution |
|---|---|---|
| `skillevaluator` 未安装或无 API Key | 首次使用本机尚未安装依赖，或进程/用户级环境变量均未配置有效 `v2token`（或遇到 `403 Token is expired`） | 按 Step 1 提示用 Python 3.12–3.14 安装 `skillevaluator[tier2,security]`；先检查 Windows 用户级环境变量并直接复用，确实缺失或过期时从 `https://console-auth.nie.netease.com/mymessage/mymessage` 获取最新 `v2token` 传入并做一次用户级持久化 |
| 被测 Skill 相对路径 `../xxx/SKILL.md` 找不到依赖 Skill | Skill 存放在个人目录或 `.codex/skills`，而被引用的项目 Skill 位于 `.agents/skills` 等其他根目录 | 按多根目录搜索规则跨项目/用户根目录自动解析真实路径继续评测，仅在报告中给出非阻断的跨目录可移植性改进建议 |
| `skillevaluator rubric-eval` 或 `tier1` 报 HTTP 422（涉及 `response_format`） | 上游 OpenAI 兼容网关拒绝结构化输出字段 `response_format` | 启动内置 `scripts/codemaker_proxy.py`，将 `SKILL_EVAL_LLM_BASE_URL` 指向 `http://127.0.0.1:8787/v1` 并设 `SKILL_EVAL_LLM_PROVIDER="openai-compatible"` |
| `skillevaluator tier2` 报 HTTP 404 (`Non-chat proxy endpoints are temporarily disabled`) | 网关禁用了 `/v1/embeddings` 非对话接口 | 开启内置 `scripts/codemaker_proxy.py`，配置 `SKILL_EVAL_EMBEDDING_BASE_URL="http://127.0.0.1:8787/v1"` 与 `SKILL_EVAL_EMBEDDING_MODEL="local-ngram-512"`，并在报告注明使用本地哈希向量 |
| `skillevaluator tier1` 返回 `overall_status: incomplete` | 缺少可选扫描器（`gitleaks` / `semgrep`）或网关剥离结构化字段后 `skillspector-llm` 恢复失败 | 分别执行 `quality-check`、`pii-scan`、`rubric-eval` 与 `tier1 --no-llm --skip secrets` 验证已运行门禁通过，并在报告中以 `conditional_pass` 与 `incomplete_scans` 如实标注未执行项，不宣称全项扫描已通过 |
| Stage 3 资产清理时 Editor 挂死或 `.uasset` 文件被锁 | 无确认调用模态 `DeleteAssets` 阻塞主线程，或包处于 dirty 状态且卸载顺序反了（先卸子表后卸父表） | 禁无人值守强制批量 `DeleteAssets`；按「先复合/引用方，后子资产」顺序卸载，若被 dirty 锁住先 `save_package()` 再 `unload_package()`，最后清理磁盘与测试目录 |
| Stage 3 PIE 用例启动失败、卡死或读到上一轮脏状态 | 并行抢占同一 Editor、前序 PIE 未退出、残留 Level/CDO 脏状态或未还原 Unattended | 严格串行调度；每轮前后委托 `ue-exec` 检查 Editor 存活、强制结束残留 PIE、核对无脏包并恢复 `Editor_SetUnattendedMode` |
| Stage 3 C++/Live Coding 对照实验结果串台 | Baseline 或 Treatment 修改源码后未回退、Live Coding 补丁仍驻留或未按新基线重编 | 在 Reset Barrier 中强制核对源码 `p4 revert` 与 diff 清空，并委托 `ue-exec` 执行干净重编或按关闭许可重启 Editor 后再跑下一组 |
