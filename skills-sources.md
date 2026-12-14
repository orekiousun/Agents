# Skill 来源清单

下表中的 Skill 来自 [Cursor 的 pstack](https://github.com/cursor/plugins/tree/main/pstack)、[mattpocock/skills](https://github.com/mattpocock/skills) 和 [getpaseo/paseo](https://github.com/getpaseo/paseo)。链接指向上游 `main` 分支的 `SKILL.md`，可用于查看最新内容；本地文件不会因此自动更新。

| 阶段 | Skill | 来源 | 用途 |
|---|---|---|---|
| 需求澄清 | [in-your-own-words](https://github.com/cursor/plugins/blob/main/pstack/skills/in-your-own-words/SKILL.md) | pstack | 用自己的话复述需求，确认理解 |
| 需求澄清 | [reframe](https://github.com/cursor/plugins/blob/main/pstack/skills/reframe/SKILL.md) | pstack | 引入专业术语，重新组织需求 |
| 需求澄清 | [sharpen](https://github.com/cursor/plugins/blob/main/pstack/skills/sharpen/SKILL.md) | pstack | 深化和完善提示词 |
| 需求澄清 | [grilling](https://github.com/mattpocock/skills/blob/main/skills/productivity/grilling/SKILL.md) | mattpocock | 通过提问梳理设计和边界 |
| 规划拆解 | [to-spec](https://github.com/mattpocock/skills/blob/main/skills/engineering/to-spec/SKILL.md) | mattpocock | 将讨论整理成规格 |
| 规划拆解 | [to-tickets](https://github.com/mattpocock/skills/blob/main/skills/engineering/to-tickets/SKILL.md) | mattpocock | 将方案拆成任务 |
| 规划拆解 | [paseo-committee](https://github.com/getpaseo/paseo/blob/main/skills/paseo-committee/SKILL.md) | getpaseo/paseo | 组织两个代理独立分析问题并汇总方案 |
| 编码验证 | [tdd](https://github.com/mattpocock/skills/blob/main/skills/engineering/tdd/SKILL.md) | mattpocock | 按红、绿、重构循环开发 |
| 编码验证 | [create-verification-skill](https://github.com/cursor/plugins/blob/main/pstack/skills/create-verification-skill/SKILL.md) | pstack | 创建可重复使用的验证 Skill |
| 协作沟通 | [handoff](https://github.com/mattpocock/skills/blob/main/skills/productivity/handoff/SKILL.md) | mattpocock | 生成交接文档 |
| 协作沟通 | [bro](https://github.com/cursor/plugins/blob/main/pstack/skills/bro/SKILL.md) | pstack | 用更直白的语言解释 |
| 架构与复盘 | [improve-codebase-architecture](https://github.com/mattpocock/skills/blob/main/skills/engineering/improve-codebase-architecture/SKILL.md) | mattpocock | 查找代码架构的改进机会 |
| 架构与复盘 | [retro](https://github.com/mattpocock/skills/blob/main/skills/engineering/retro/SKILL.md) | mattpocock | 复盘开发过程和 Agent 环境 |
| 架构与复盘 | [correct](https://github.com/cursor/plugins/blob/main/pstack/skills/correct/SKILL.md) | pstack | 针对反复出现的错误建立约束 |
| 架构与复盘 | [no-prose](https://github.com/cursor/plugins/blob/main/pstack/skills/no-prose/SKILL.md) | pstack | 精简规则文档中的文字 |

## 安装时一并获取的依赖

| 文件或 Skill | 上游链接 | 用途 |
|---|---|---|
| codebase-design | [SKILL.md](https://github.com/mattpocock/skills/blob/main/skills/engineering/codebase-design/SKILL.md) | 架构设计词汇与原则 |
| domain-modeling | [SKILL.md](https://github.com/mattpocock/skills/blob/main/skills/engineering/domain-modeling/SKILL.md) | 领域建模与术语整理 |
| setup-matt-pocock-skills | [SKILL.md](https://github.com/mattpocock/skills/blob/main/skills/engineering/setup-matt-pocock-skills/SKILL.md) | 配置任务追踪器等项目约定 |

更新时请同时检查每个 Skill 目录里的配套文档和文件，而不只更新 `SKILL.md`。

## 本次补齐的依赖

| 文件或 Skill | 上游链接 | 用途 |
|---|---|---|
| paseo | [SKILL.md](https://github.com/getpaseo/paseo/blob/main/skills/paseo/SKILL.md) | paseo-committee 的前置技能；实际使用还需 Paseo 工具和代理配置 |
| writing-for-agents | [SKILL.md](https://github.com/mattpocock/skills/blob/main/skills/productivity/writing-for-agents/SKILL.md) | retro 的代理指令风格指南 |
| principle-encode-lessons-in-structure | [SKILL.md](https://github.com/cursor/plugins/blob/main/pstack/skills/principle-encode-lessons-in-structure/SKILL.md) | no-prose 引用的结构化原则 |
| poteto-mode 评估文档 | [eval.md](https://github.com/cursor/plugins/blob/main/pstack/skills/poteto-mode/playbooks/eval.md) | no-prose 的评估流程；仅安装此文档，并非完整 Skill |
| code-review | [SKILL.md](https://github.com/mattpocock/skills/blob/main/skills/engineering/code-review/SKILL.md) | tdd 引用的审查阶段技能 |
| maintain-verification-skill | [SKILL.md](https://github.com/cursor/plugins/blob/main/pstack/skills/maintain-verification-skill/SKILL.md) | 维护验证技能 |
