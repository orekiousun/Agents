---
name: "super-grill-spec"
description: "Superpowers + OpenSpec + Grill-Me 融合工作流。触发词：/super-grill-spec、/sgs。用户输入带有 super-grill-spec 文案时自动触发。7 步闭环：explore(1a澄清+1b扫描) → brainstorm+grilling → propose → write-plan → TDD(两阶段review，Plan-Stage 含 grilling) → code-reviewer → archive。铁律：(1)先看代码再讨论 (2)plan只列场景描述 (3)高风险独立核验 (4)规范高于代码 (5)追问先于放行。偏离时提醒当前步骤。"
metadata: {"version":"1.0.0","user_invocable":true}
---

# Super-Grill-Spec 工作流

> 当你输入 `/super-grill-spec` 或 `/sgs` 时则自动激活此技能。
> 本工作流融合 Superpowers + OpenSpec + Grill-Me：在 brainstorm（步骤2）与 Plan-Stage Review（步骤5.0）嵌入无情追问，逼出隐藏假设与边界漏洞。

## 工作流概览

```
┌────────────────────────────────────────────────────────────────────────┐
│  阶段 0：环境就绪检查（OpenSpec CLI / 项目初始化 / OpenSpec Skills /    │
│           Superpowers / 🔥grill-me）                                    │
└──────────────────────────────────┬─────────────────────────────────────┘
                                   ▼
┌────────────────────────────────────────────────────────────────────────┐
│  步骤 1 (1a澄清+1b扫描)  步骤 2            步骤 3        步骤 4        │
│ explore                → brainstorm      → opsx-propose → write-plan → │
│                          + 🔥grilling                                    │
│                                                                        │
│  步骤 5                                  步骤 6         步骤 7           │
│ subagent-driven-dev                      → code-reviewer → archive      │
│  └─ 5.0 Plan-Stage Review (含 🔥grilling)                               │
│  └─ 5.1 TDD 内循环                                                       │
└────────────────────────────────────────────────────────────────────────┘
```

---

## 阶段 0：环境就绪检查 + 自动修复

进入步骤 1 前，按顺序检查以下条件，缺失则尝试自动修复：

| # | 检查项 | 检查方式 | 缺失时修复 |
|---|--------|----------|-----------|
| 1 | OpenSpec CLI 可用 | `which openspec` | 提示用户 `npm install -g openspec` |
| 2 | 项目已初始化 OpenSpec | 检查 `openspec/config.yaml` | 自动运行 `openspec init` |
| 3 | OpenSpec Skills 可用 | 检查 skill 列表中是否存在 `openspec-propose` 或 `opsx-propose` | 提示用户 `openspec skills install` |
| 4 | Superpowers 可用 | 检查 skill 列表中是否存在 `superpowers:brainstorming` | 提示用户安装 Superpowers 插件 |
| 5 | Grill-Me 可用 | 检查 skill 列表中是否存在 `grill-me`（或本地 `~/.codemaker/skills/grill-me.md`） | 提示用户安装 grill-me skill；缺失时 grilling 降级为主 agent 内置追问能力，但必须在 state.md 标注 "grilling fallback 模式" |

所有检查通过后，输出一行就绪确认，进入步骤 1。

---

## 概念对照表

| 文档类型 | 来源 | 作用 |
|----------|------|------|
| **proposal.md** | OpenSpec | 说清楚"为什么要做" |
| **design.md** | OpenSpec | 说清楚"做成什么样" |
| **specs/<capability>/spec.md** | OpenSpec | delta spec（新增/修改的能力规范，ADDED/MODIFIED/REMOVED） |
| **tasks.md** | OpenSpec | 高层任务清单（what） |
| **superpowers plan** | Superpowers | 细化到每一步怎么执行（how + 测试场景） |

---

## 铁律总表

| # | 铁律 | 内容 | 触发步骤 | 检测方式 | 违反后果 |
|---|------|------|----------|----------|----------|
| R0 | 技能必调 | 每步必须调用对应技能（步骤 1→openspec-explore、步骤 2→brainstorming、步骤 3→openspec-propose、步骤 4→writing-plans、步骤 5→subagent-driven-dev、步骤 6→code-reviewer、步骤 7→openspec-archive-change），禁止手动 echo/cat 拼凑输出文件。技能不可用时主动询问用户：安装 vs 手动输出 | 步骤 1-7 | 工具调用 trace | 手动拼凑→产出遗漏 |
| R1 | 事实先于讨论 | brainstorm 必须基于 explore 现状摘要 | 步骤 2 入口 | state.md 确认 explore 已标记 | 闭门造车→返工 |
| R2 | 场景先于代码 | plan 只列场景描述，subagent Red 阶段写测试代码 | 步骤 4/5.1 | plan 无完整测试代码 | plan 作者过载 |
| R3 | 核验先于信任 | 高风险 task 主 agent 独立核验 | 步骤 5.1 | 独立测试输出+diff+git status | 边界遗漏→事故 |
| R4 | 规范高于代码 | 代码与 spec 冲突不得静默迁就 | 步骤 5.1/7 | 文档同步 Gate 检查 | 规范漂移 |
| **R5** | **追问先于放行** | brainstorm 与 Plan-Stage Review 必须通过 grilling 才能进入下一步；grilling 未达退出条件不得放行 | 步骤 2 / 5.0 | grilling 退出条件检查清单全 ✓ | 模糊假设→返工/事故 |

---

## 🔥 Grilling 协议（无情追问规则）

> 本协议被步骤 2 与步骤 5.0 调用。grill-me 的核心：用 relentless interview 把方案/计划里所有"看起来理所当然"的地方全部拷问到露出破绽。

### G1. 一次一问，禁止连珠炮

每轮只抛 **1 个**问题。用户回答后，先评估回答是否触发 G2/G3，再决定下一问。禁止把 3 个问题塞进一条消息。

### G2. 禁止接受模糊词

回答中出现以下词必须追问"具体是什么/怎么衡量/边界在哪"：

| 模糊词 | 追问方向 |
|--------|----------|
| "一般来说 / 通常 / 大部分情况" | 反例是什么？反例发生时系统怎么办？ |
| "性能会好 / 应该够快" | 指标是多少？QPS？P99？怎么测？ |
| "差不多 / 大概 / 几个" | 精确数字或范围 |
| "后续可以优化 / 以后再说" | 现在不做的代价是什么？上线后会阻塞吗？ |
| "用户应该不会 / 一般不会" | 不会的依据？如果会，兜底是什么？ |
| "复用现有逻辑" | 现有逻辑的哪一段？文件:行号？它真的适用新场景吗？ |

### G3. 必须给出反例

每个关键设计点，grilling 必须至少构造 **1 个反例/边界场景** 让用户回答"这种情况怎么办"：
- 并发场景：两个请求同时命中同一资源
- 失败场景：下游超时 / DB 死锁 / 缓存击穿
- 数据边界：空集合 / 超长字符串 / 负数 / 跨日跨月
- 状态机边界：重复触发 / 乱序到达 / 终态后操作

### G4. 退出条件（全部满足才能结束 grilling）

- [ ] 所有模糊词已被逼出具体定义
- [ ] 每个关键决策点至少有 1 个反例被回答且答案自洽
- [ ] 用户对每个回答给出"可证伪"的依据（数据/代码引用/测试场景），而非"我觉得"
- [ ] 主 agent 复述 grilling 结论，用户确认"无遗漏"

未满足时：继续追问，**不得**进入下一步。用户主动喊停时，把未解决问题写入 state.md 的「grilling 悬留问题」段，并明确标注风险。

### G5. grilling 语气

- 直接、尖锐、不客套。不说"您说得对"，只说"这里有个洞"。
- 引用用户原话作为追问锚点：`你刚说"复用现有逻辑"，现有逻辑指哪一段？`
- 拒绝"我们假设 X 成立"——追问"X 不成立时怎么办"。

---

## 各步骤详解

### 步骤 1: explore（两阶段：1a 澄清 + 1b 扫描）

**Skill / Tool：** 优先使用项目可用的 explore 能力：
1. 若存在 `openspec-explore` skill 或 `/opsx-explore` 命令，使用它做 1b 扫描
2. 若不存在，主 agent 直接使用 `rg` / `ast-grep` / Read 工具完成扫描
3. 不因缺少 explore subagent 而卡死，但必须在产出"现状摘要"时声明 "使用了 fallback 直接扫描"

#### 1a. 范围澄清（≤3 个问题）

**做什么：** 在 explore 能动手之前，向用户问清楚扫描范围

**克制原则：**
- 只问 **WHAT/WHERE**（要做什么、改哪里），**不讨论 HOW**（方案设计是步骤 2 brainstorm 的事）
- 最多 3 个问题，问到 explore 能定位到具体文件/模块为止
- 如果用户已经在唤起时给了足够信息（"在 GHRead 里加 X 功能"），1a 可跳过

**典型问法：**
```
为了启动代码扫描，请确认：
1. 涉及哪个 Pod / 模块？（如 GHRead / GHList）
2. 是新增功能、修改现有逻辑、还是重构？
3. 有没有可以参考的相似功能？（可选）
```

#### 1b. 代码现状扫描

**做什么：** 基于 1a 的范围，扫描代码现状

**产出：** 一段简短的「现状摘要」（对话中给出，不落正式文档）
- 涉及哪些文件/模块
- 是否有可复用的相似实现
- 已存在的技术约束（依赖、数据结构、协议）

**何时完成：** 给出现状摘要，让用户基于事实开始讨论

---

### 步骤 2: brainstorm + 🔥grilling

**Skill:** `brainstorming`（实际可调用 skill 名；如环境无此 skill，用主 agent 内置对话能力代替，但必须输出「需求快照」做 trace）+ **Grilling 协议**

**做什么：** 基于步骤 1 的现状摘要与用户讨论需求，澄清模糊点、对齐方向；方向初步对齐后，**启动 grilling** 把所有"看起来想清楚了"的地方全部拷问一遍。

**执行顺序：**

```
2.1 自由讨论（基于现状摘要，对齐方向）
    ↓ 方向初步一致
2.2 🔥 grilling 启动
    ├─ 主 agent 列出本次需求的「关键决策点」（≥3 个）
    ├─ 对每个决策点逐个跑 Grilling 协议（G1-G5）
    └─ 全部退出条件 ✓ 后结束
    ↓
2.3 输出「需求快照」（含 grilling 逼出的边界与反例）
```

**关键决策点识别标准（至少识别 3 个）：**
- 涉及状态变更/数据写入的点
- 涉及并发/锁/事务的点
- 涉及外部依赖（DB/Redis/RPC/Kafka）的点
- 涉及性能/容量的点
- 涉及失败回滚/补偿的点

**产出：** 清晰的需求理解 + grilling 记录（对话中形成，暂不落文档；grilling 逼出的边界写入需求快照）

**何时完成：** grilling 退出条件全部满足 + 用户确认需求快照

**进入下一步前必须：**
- **[R1]** 事实先于讨论 — 基于 explore 现状摘要
- **[R5]** 追问先于放行 — grilling 退出条件全 ✓
- 输出「需求快照」（见 § 需求快照与文档同步），其中必须包含「grilling 逼出的边界场景」段，用户确认后才进入步骤 3

**需求快照模板（含 grilling 产出）：**
```
- 最终目标：
- 已废弃旧假设：
- 待确认问题：
- 🔥 grilling 逼出的边界场景：
    - 边界1：<场景描述> → 处理方案：<X>
    - 边界2：<场景描述> → 处理方案：<X>
    - 反例1：<反例> → 兜底：<X>
```

---

### 步骤 3: opsx-propose

**Skill / Command:** `openspec-propose` skill 或 `/opsx-propose` / `/openspec-propose` 命令 — ⚠️ 必须调用技能，禁止手动 echo/cat 拼凑文档

> **依赖检查：** 步骤 3 启动前确认上述任一入口存在。如全部缺失，立即报告用户并暂停。

**做什么：** 将讨论结果（含 grilling 逼出的边界）转化为正式的 OpenSpec 文档

**产出：**
- `openspec/changes/<change-id>/proposal.md` — 为什么要做
- `openspec/changes/<change-id>/design.md` — 做成什么样（必须包含步骤2 grilling 逼出的边界场景的处理方案）
- `openspec/changes/<change-id>/tasks.md` — 高层任务清单

**何时完成：** 用户确认 spec 文档后进入下一步

**进入下一步前必须：** 通过「文档同步 Gate」检查（见 § 需求快照与文档同步）

---

### 步骤 4: write-plan

**Skill:** `writing-plans`（实际可调用 skill 名）

**做什么：** 读取 OpenSpec 文档（tasks.md 等），细化为可执行的步骤级计划

**产出：** `docs/superpowers/plans/<change-id>.md`（命名与 OpenSpec change-id 一致，例：`add-user-auth.md`）

**关键要求：**

- **本步骤受以下铁律约束：**
  - **[R2]** 场景先于代码 — plan 列场景描述（prose），测试代码由 subagent Red 阶段写
- **任务粒度：**
  - 原则上每个任务 **5-15 分钟**可完成
  - **下限**：不要细化到"改一行代码 = 一个任务"的伪原子
  - **上限**：超过 **20 分钟**的任务必须强制拆分
  - **例外**：纯机械操作（如重命名 50 个 import）可以打包成一个任务
- 包含实际代码片段
- 包含验证命令
- **每个任务必须列出"测试场景描述"（不是测试代码）：**
  - 用 1-2 行 prose 描述测试意图，**不写完整代码**
  - 例：`"登录失败时应返回 401 + 错误信息 + 不增加失败计数"`
  - 实际测试代码由步骤 5 的 subagent 在 Red 阶段编写
- **必须把步骤2 grilling 逼出的边界场景对应到具体 task 的测试场景描述中**（可追溯）

**测试场景描述模板：**
```markdown
### Task N: <任务名>

**目标：** <一句话>

**预期测试场景：**
- [ ] 场景 1: <happy path 描述>
- [ ] 场景 2: <error case 描述>
- [ ] 场景 3: <边界条件描述>  ← 🔥 来自步骤2 grilling 逼出的边界

**实现要点：** <代码片段或思路>

**验证命令：** `xcodebuild test ... -only-testing:XxxTests`
```

**执行模式选择：** 如果 `writing-plans` 输出执行模式选项，选择 **Subagent-Driven**；如果没有交互选项，则在进入步骤 5 时直接按 `subagent-driven-development` skill 执行该 plan，不要等待一个不存在的选择点

**进入下一步前必须：** 通过「文档同步 Gate」检查

---

### 步骤 5: subagent-driven-development（TDD 内嵌 + 两阶段 review，Plan-Stage 含 🔥grilling）

**Skill:** `subagent-driven-development` + `test-driven-development`（均为实际可调用 skill 名，无 `/superpowers:` 前缀）

**做什么：** 使用 subagent 逐个执行计划中的任务，**每个任务遵循 Red-Green-Refactor**，并通过两阶段 review 把关；其中 Plan-Stage Review 嵌入 grilling

**本步骤受以下铁律约束：**
- **[R2]** 场景先于代码（Red 阶段）
- **[R3]** 核验先于信任（Task-Stage Review 高风险独立核验）
- **[R5]** 追问先于放行（Plan-Stage grilling）

#### 步骤 5 执行顺序

```
5.0 Plan-Stage Review + 🔥grilling  ← 步骤 5 的第一个动作，启动前必经
    ├─ 主 agent + 用户逐条核对 plan 覆盖 spec？
    ├─ 测试场景充分？任务粒度 5-15 分钟？
    └─ 🔥 对 plan 跑 Grilling 协议：
        - 关键 task 的测试场景是否覆盖步骤2 grilling 逼出的边界？
        - 任务顺序/依赖是否有隐藏死锁？
        - 高风险 task 的核验方式是否可证伪？
    ↓ grilling 退出条件 ✓
5.1 TDD 内循环（按顺序逐个 task 执行）
    ├─ Red:                场景描述 → 测试代码 → 确认失败
    ├─ Green:              写最少代码让测试通过
    ├─ Refactor:           测试保护下优化
    └─ Task-Stage Review:  主 agent 独立核验
    ↓ 全部 task 完成
5.2 进入步骤 6 (code-reviewer)
```

**两阶段 Review 检查清单：**

| 阶段 | 何时触发 | 谁来做 | 检查什么 | 失败处理 |
|------|----------|--------|----------|----------|
| 5.0 Plan-Stage（含🔥grilling） | TDD 循环启动前 | 主 agent + 用户 | plan 覆盖 spec？测试场景充分？任务粒度 5-15 分钟？**grilling 退出条件全 ✓？** | 退回步骤 4 重写 plan |
| 5.1 Task-Stage | 每个 task Refactor 后 | 主 agent（不是 subagent） | 测试真通过？符合 plan？无 scope creep？ | 退回当前 task 重做 |

**Plan-Stage grilling 重点追问方向：**
- 任务依赖图里有没有"先改 DB schema 再改读取代码"这种顺序倒置风险
- 高风险 task（见 § Subagent Self-Report 核验协议）的核验命令是否真能跑通
- 步骤2 grilling 逼出的每个边界，是否都能在 plan 里找到对应测试场景
- 是否有 task 暗含"假设上游已就绪"——上游没就绪怎么办

#### 用户中途追加意见的中断协议

用户在 5.1 TDD 循环中途追加意见时：
1. 立即停止启动新 subagent；当前 subagent 已完成则不再继续下一 task
2. 主 agent 执行 `git status` + diff 摘要，列出当前未提交改动
3. 询问用户三选一：
   - **A. 保留改动**：在步骤 4 基于现状修 plan
   - **B. 回滚改动**：`git checkout -- <files>` 后重写 plan
   - **C. 暂存改动**：`git stash` 备份后重写 plan
4. 未获用户选择前，**不得**自动删除或覆盖已有改动

#### TDD 内循环（每个 task 内部）

```
1. Red:      subagent 把 plan 的"测试场景描述"翻译成实际测试代码，
             运行测试确认失败（Red 状态证明测试有效）
2. Green:    写最少代码让测试通过
3. Refactor: 在测试保护下优化代码
4. Review:   触发 Task-Stage Review（主 agent 核验）
```

**何时完成：** 所有任务完成、所有测试通过、通过两阶段 review（含 Plan-Stage grilling）

**进入下一步前必须：** 通过「文档同步 Gate」检查（见 § 需求快照与文档同步）

---

### Subagent Self-Report 核验协议

**默认（所有 task）：subagent 汇报必须包含：**
- 修改的文件路径列表
- 测试运行命令 + exit code
- 关键 diff 摘要（≤30 行）

**高风险 task（满足任一）必须额外提供主 agent 可独立核验的 evidence：**

| 高风险触发条件 |
|---------------|
| ✅ 删除 / 重命名 / 大规模 refactor |
| ✅ 触及数据库 schema / 协议层 |
| ✅ 改动涉及 ≥5 个文件（按 `git diff --name-only` 计数；批量重命名等纯机械操作不计入） |
| ✅ 用户在 spec 里标注 `risk: high` |
| ✅ 涉及外部 API / 网络请求 |
| ✅ 改动启动流程 / 全局配置 |

**主 agent 的核验动作（高风险 task）：**
1. 独立运行 subagent 报告的测试命令，对比 exit code
2. 抽查 1-2 个修改文件的 diff，确认实际改动与汇报一致
3. 用 `git status` 确认没有未汇报的文件改动

**核验失败的处理：** 立即停止流程，退回当前 task 让 subagent 修正，并把核验失败信息记录到 plan 的"Task N 备注"中。

---

### 步骤 6: code-reviewer

**Skill:** `requesting-code-review`（实际可调用 skill 名；如项目另有约定的 code review skill，按项目约定）

**做什么：** 最终代码审查，检查质量、一致性、架构合理性、测试覆盖

**本步骤受以下铁律约束：**
- **[R4]** 规范高于代码 — 发现偏差不得静默迁就代码改 spec

**审查维度：**
- 代码质量（命名、抽象、可读性）
- 与现有代码的一致性（沿用步骤 1 explore 发现的约束）
- 测试覆盖是否完整（不只是通过数量）
- 是否有架构性问题（TDD 测不出来的那些）
- **design 决策落地核验**：逐条对照 `design.md` 的 Decisions / 技术方案，核查实现是否符合决策（例：design 说"用 CSS variables"，代码不能偷偷改成 Tailwind）
- **spec 需求覆盖核验**：逐条对照 change-local specs（如存在，`openspec/changes/<change-id>/specs/**`）的 Requirements / 验证场景；若不存在 change-local specs，则对照 `proposal.md` / `tasks.md` / plan 中的目标和测试场景，确保每条需求都有对应代码实现 + 测试覆盖
- **🔥 grilling 边界落地核验**：步骤2 grilling 逼出的每个边界场景，是否在代码里有对应处理 + 测试覆盖

**交叉模型审查（推荐）：**

为避免自我确认偏差，code-review 应使用与当前编码阶段不同厂商/不同系列的模型。

**执行方式：**
- 如果 AI coding 工具支持切换模型（如`/model` 命令），则在执行 code-review 前切换到不同模型
- 如果工具不支持切换模型，则跳过此约束，继续使用当前模型

**何时完成：** 通过代码审查 + 用户明确确认进入归档

**进入下一步前必须：**
1. 通过「文档同步 Gate」检查（见 § 需求快照与文档同步）
2. **归档确认 Gate：** code-review 通过后、archive 前，询问用户选择继续归档 / 自测 / 退回修改。

---

### 步骤 7: archive

**进入前提：** 用户已在步骤 6 的「归档确认 Gate」中选择 A（继续归档）。

**Skill / Command:** `openspec-archive-change` skill 或 `/opsx-archive` / `/openspec-archive-change` 命令

**做什么：** 归档变更，将 delta spec 同步到主 spec，更新项目规范知识库。之后，可以询问用户是否要提交 git，执行 `/push` 命令

**本步骤受以下铁律约束：**
- **[R4]** 规范高于代码 — archive 前 spec 与代码必须同步

**前置检查：**
- [ ] 所有测试通过
- [ ] 代码审查通过
- [ ] 没有本次新增且未解释的 TODO/FIXME
- [ ] 实现与 spec 一致
- [ ] 已通过最后一次「文档同步 Gate」（见 § 需求快照与文档同步）

**archive 成功后的后置动作：**

- [ ] 更新 `.super-openspec/state.md`：步骤 7 标记为 `[✓]`，更新 `**Last Updated:**` 字段
- [ ] **必须**询问用户是否生成技术总结文档：
  - 选 A：Read `references/summary-template.md`，按模板生成 `docs/superpowers/summaries/<change-id>.md`
  - 选 B：跳过
- [ ] 询问用户是否执行 `/push` 提交 git

---

## 流程偏离检测与提醒

如果用户在任何时候偏离了既定流程，更新 state.md 并提醒：

> 当前流程：步骤 X/7，你应该做的是 [当前步骤的 SKILL]，下一步是 [下一步骤的 SKILL]。

**常见偏离场景：** 主 agent 检测到偏离时，Read `references/deviation-table.md` 找到对应场景的提醒话术。

**grilling 偏离专项：**
- 用户在步骤2/5.0 试图跳过 grilling 直接进入下一步 → 提醒 R5，列出未满足的退出条件
- 主 agent 自己开始接受模糊词 → 自检 G2，重新追问
- grilling 演变成自由讨论 → 拉回，提醒"grilling 是拷问不是聊天"

---

## 项目文件结构

```
your-project/
├── .super-openspec/
│   └── state.md                  # 工作流状态持久化（含 grilling 悬留问题段）
├── openspec/
│   ├── specs/                    # 主规范（归档后合并到这里）
│   └── changes/
│       └── <change-id>/          # 每次变更的提案
│           ├── proposal.md
│           ├── design.md
│           ├── tasks.md
│           └── specs/               # delta spec（openspec-propose 技能自动生成）
│               └── <capability>/spec.md
└── docs/
    └── superpowers/
        ├── plans/
        │   └── <change-id>.md     # 细化执行步骤 + 预列测试场景描述
        └── summaries/
            └── <change-id>.md     # 技术开发总结（可选）
```

---

## 需求快照与文档同步

### 需求快照（含 grilling 产出）

brainstorm → proposal 前还没有正式文档，因此不做"文档同步"。此时只输出一段简短需求快照：

- 最终目标：
- 已废弃旧假设：
- 待确认问题：
- 🔥 grilling 逼出的边界场景：
    - 边界1：<场景描述> → 处理方案：<X>
    - 边界2：<场景描述> → 处理方案：<X>
    - 反例1：<反例> → 兜底：<X>

用户确认后，后续 proposal/design/specs/tasks/plan 都以该快照为准。

### 文档同步 Gate

从 `proposal.md` 创建完成后开始，每次阶段切换前检查正式文档是否一致。

**检查对象（按阶段区分）：**
- **archive 之前**：`openspec/changes/<change-id>/proposal.md` / `design.md` / `tasks.md` / `openspec/changes/<change-id>/specs/**`（必须存在且非空） / 以及 `docs/superpowers/plans/<change-id>.md`
- **archive 之后**：再检查 `openspec/specs/**` 主规范是否已吸收本次变更
- **如果 change-local specs 不存在或为空**，判定为 FAIL，提示 "缺失 delta spec，请检查 openspec-propose 是否正常执行，或手动补 spec"

**Gate 通过条件（强制可证伪输出）：** 主 agent 必须输出下表，**所有 FAIL 数为 0** 才算通过；不允许只写一句"已同步"。

| 检查项 | 证据位置（具体文件 + 章节/行） | 结果 | 处理 |
|--------|------------------------------|------|------|
| proposal/design 目标语义一致 | `proposal.md §目标` / `design.md §方案` | PASS / FAIL | 如 FAIL，先改文档再推进 |
| tasks 可追溯到 plan | `tasks.md Task N` ↔ `plan Task N` | PASS / FAIL | 不一致时同步任务编号 |
| 新代码事实已回写 | `<source path>:LN` ↔ `<doc path> §section` | PASS / FAIL / NA | 探索发现的约束未写入则 FAIL |
| 实现/review 偏差已回写 | review 笔记 ↔ design.md / plan.md | PASS / FAIL / NA | 偏差未回写则 FAIL |
| 🔥 grilling 边界已落地 | `需求快照 §grilling 边界` ↔ `design.md §边界处理` ↔ `plan Task 测试场景` ↔ `代码实现` | PASS / FAIL | 任一环节缺失则 FAIL |

不一致时，先更新文档，再进入下一阶段。

---

## 流程状态管理

**核心规则：** state.md 是工作流的唯一状态来源。每步开始前必须 read 确认位置，不能凭记忆。

### state.md 文件持久化

每次进入新步骤时，**先**更新 `.super-openspec/state.md`：

```markdown
# Super-Grill-Spec Workflow State

**Change ID:** <change-id>
**Started:** 2026-05-06 14:30
**Last Updated:** 2026-05-06 15:45

## Steps

- [✓] 1. explore (1a + 1b) — completed 14:35
- [●] 2. brainstorm + 🔥grilling — in progress (started 14:40, grilling 进行中)
- [ ] 3. opsx-propose
- [ ] 4. write-plan
- [ ] 5. subagent-driven-development (TDD + 两阶段 review，Plan-Stage 含🔥grilling)
- [ ] 6. code-reviewer
- [ ] 7. archive

## 🔥 Grilling 悬留问题
（grilling 未完全解决、用户主动喊停时记录于此，标注风险）
- [ ] <问题1> — 风险：<X>
```

**状态符号：**
- `[✓]` — 已完成
- `[●]` — 进行中（同一时间仅一个）
- `[ ]` — 待办

**Self-Check 强制规则：** 进入新步骤前，主 agent 必须先 read `state.md` 确认当前位置，再显式说出：
> "上一步是 X（state.md 已标记 ✓），本步是 Y（state.md 标记 ●），下一步是 Z" — 防止跳步或忘记位置

**输出时强制声明：** 每次输出状态信息时，必须包含一行 `📄 渲染自 .super-openspec/state.md (last_updated: <timestamp>)`，证明主 agent 真的读了文件而非凭记忆。

**⚠️ 区分工作流状态与实现任务：**
- **工作流状态**（上面的 7 步）→ 写入 `.super-openspec/state.md`
- **实现任务**（步骤 5 中 subagent 执行的具体 task）→ 使用 `todowrite` 工具跟踪

**输出节制：** 状态信息和「需求快照 / 文档同步 Gate」结果**默认合并**在一次输出里，避免分多次刷屏。但满足以下任一条件时**必须拆成两次**：
- 合并后总字数 **> 500 字**
- 合并后超过 **1 屏可见区域**（约 30 行）
- 文档同步 Gate 检测到 ≥1 处不一致，需要单独说明修正方案
- grilling 退出条件未满足，需要单独列出未解决问题

---

## 设计哲学

- **事实先于讨论**（explore 在 brainstorm 之前）
- **测试先于实现**（TDD 在 subagent 内）
- **行为正确 ≠ 架构合理**（TDD 与 code-reviewer 并存）
- **范围在方案之前**（1a 澄清不讨论 HOW）
- **场景在代码之前**（plan 列场景，subagent 写代码）
- **核验在信任之前**（高风险 task 主 agent 独立验证）
- **🔥 追问先于放行**（grilling 在 brainstorm 与 Plan-Stage Review 内，模糊假设不放行）
- **流程可回退**（用户是舵手，随时可以喊停重来）