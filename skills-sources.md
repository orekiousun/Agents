# Skill 来源清单

下表中的 Skill 来自 [Cursor 的 pstack](https://github.com/cursor/plugins/tree/main/pstack)、[mattpocock/skills](https://github.com/mattpocock/skills)、[getpaseo/paseo](https://github.com/getpaseo/paseo) 和 [addyosmani/agent-skills](https://github.com/addyosmani/agent-skills)。链接指向上游 `main` 分支的 `SKILL.md`，可用于查看最新内容；本地文件不会因此自动更新。

| 阶段 | Skill | 来源 | 用途 |
|---|---|---|---|
| 需求澄清 | [in-your-own-words](https://github.com/cursor/plugins/blob/main/pstack/skills/in-your-own-words/SKILL.md) | pstack | 用自己的话复述需求，确认理解 |
| 需求澄清 | [reframe](https://github.com/cursor/plugins/blob/main/pstack/skills/reframe/SKILL.md) | pstack | 引入专业术语，重新组织需求 |
| 需求澄清 | [sharpen](https://github.com/cursor/plugins/blob/main/pstack/skills/sharpen/SKILL.md) | pstack | 深化和完善提示词 |
| 需求澄清 | [grilling](https://github.com/mattpocock/skills/blob/main/skills/productivity/grilling/SKILL.md) | mattpocock | 通过提问梳理设计和边界 |
| 需求澄清 | [ask-matt](https://github.com/mattpocock/skills/blob/main/skills/engineering/ask-matt/SKILL.md) | mattpocock | 根据当前任务推荐技能和使用顺序 |
| 需求澄清 | [grill-me](https://github.com/mattpocock/skills/blob/main/skills/productivity/grill-me/SKILL.md) | mattpocock | 主动发起需求访谈，调用 grilling 逐项澄清设计 |
| 需求澄清 | [grill-with-docs](https://github.com/mattpocock/skills/blob/main/skills/engineering/grill-with-docs/SKILL.md) | mattpocock | 通过追问澄清设计，同时更新术语表和架构决策记录 |
| 需求澄清 | [research](https://github.com/mattpocock/skills/blob/main/skills/engineering/research/SKILL.md) | mattpocock | 查阅一手资料，整理带引用的调研文档 |
| 需求澄清 | [prototype](https://github.com/mattpocock/skills/blob/main/skills/engineering/prototype/SKILL.md) | mattpocock | 制作一次性原型，验证交互或状态逻辑 |
| 规划拆解 | [to-spec](https://github.com/mattpocock/skills/blob/main/skills/engineering/to-spec/SKILL.md) | mattpocock | 将讨论整理成规格 |
| 规划拆解 | [to-tickets](https://github.com/mattpocock/skills/blob/main/skills/engineering/to-tickets/SKILL.md) | mattpocock | 将方案拆成任务 |
| 规划拆解 | [paseo-committee](https://github.com/getpaseo/paseo/blob/main/skills/paseo-committee/SKILL.md) | getpaseo/paseo | 组织两个代理独立分析问题并汇总方案 |
| 规划拆解 | [triage](https://github.com/mattpocock/skills/blob/main/skills/engineering/triage/SKILL.md) | mattpocock | 对工单和外部 PR 分类、核实并整理实施说明 |
| 规划拆解 | [wayfinder](https://github.com/mattpocock/skills/blob/main/skills/engineering/wayfinder/SKILL.md) | mattpocock | 将跨会话的大型任务拆成待决问题，逐项记录决策 |
| 编码验证 | [tdd](https://github.com/mattpocock/skills/blob/main/skills/engineering/tdd/SKILL.md) | mattpocock | 按红、绿、重构循环开发 |
| 编码验证 | [code-simplification](https://github.com/addyosmani/agent-skills/blob/main/skills/code-simplification/SKILL.md) | Addy Osmani | 在保持行为不变的前提下简化代码，减少嵌套，提高可读性 |
| 编码验证 | [create-verification-skill](https://github.com/cursor/plugins/blob/main/pstack/skills/create-verification-skill/SKILL.md) | pstack | 创建可重复使用的验证 Skill |
| 编码验证 | [implement](https://github.com/mattpocock/skills/blob/main/skills/engineering/implement/SKILL.md) | mattpocock | 根据规格或工单开发，结合测试驱动开发和代码审查 |
| 编码验证 | [implement-spec](https://github.com/mattpocock/skills/blob/main/skills/engineering/implement-spec/SKILL.md) | mattpocock | 在同一集成分支上按依赖关系并行实施多个工单 |
| 编码验证 | [diagnosing-bugs](https://github.com/mattpocock/skills/blob/main/skills/engineering/diagnosing-bugs/SKILL.md) | mattpocock | 复现并缩小问题范围，验证故障或性能回退的根因，补充回归测试 |
| 编码验证 | [wizard](https://github.com/mattpocock/skills/blob/main/skills/engineering/wizard/SKILL.md) | mattpocock | 为需要人工完成的步骤生成交互式 Bash 向导 |
| 协作沟通 | [handoff](https://github.com/mattpocock/skills/blob/main/skills/productivity/handoff/SKILL.md) | mattpocock | 生成交接文档 |
| 协作沟通 | [bro](https://github.com/cursor/plugins/blob/main/pstack/skills/bro/SKILL.md) | pstack | 用更直白的语言解释 |
| 协作沟通 | [pr](https://github.com/mattpocock/skills/blob/main/skills/engineering/pr/SKILL.md) | mattpocock | 撰写 PR 说明，展示验证结果和合并风险 |
| 协作沟通 | [teach](https://github.com/mattpocock/skills/blob/main/skills/productivity/teach/SKILL.md) | mattpocock | 跨会话讲解概念或技能，记录学习进度 |
| 协作沟通 | [to-questionnaire](https://github.com/mattpocock/skills/blob/main/skills/productivity/to-questionnaire/SKILL.md) | mattpocock | 把需要他人回答的决策问题整理成问卷 |
| 协作沟通 | [wait-what](https://github.com/mattpocock/skills/blob/main/skills/productivity/wait-what/SKILL.md) | mattpocock | 补充缺失的背景，用通俗语言重新解释上一条回复 |
| 架构与复盘 | [improve-codebase-architecture](https://github.com/mattpocock/skills/blob/main/skills/engineering/improve-codebase-architecture/SKILL.md) | mattpocock | 查找代码架构的改进机会 |
| 架构与复盘 | [retro](https://github.com/mattpocock/skills/blob/main/skills/engineering/retro/SKILL.md) | mattpocock | 复盘开发过程和 Agent 环境 |
| 架构与复盘 | [correct](https://github.com/cursor/plugins/blob/main/pstack/skills/correct/SKILL.md) | pstack | 针对反复出现的错误建立约束 |
| 架构与复盘 | [no-prose](https://github.com/cursor/plugins/blob/main/pstack/skills/no-prose/SKILL.md) | pstack | 精简规则文档中的文字 |
| 开发中 | [claude-handoff](https://github.com/mattpocock/skills/blob/main/skills/in-progress/claude-handoff/SKILL.md) | mattpocock | 将当前对话交给新的后台代理继续处理 |
| 开发中 | [ea](https://github.com/mattpocock/skills/blob/main/skills/in-progress/ea/SKILL.md) | mattpocock | 作为个人助理处理任务，持续积累上下文 |
| 开发中 | [loop-me](https://github.com/mattpocock/skills/blob/main/skills/in-progress/loop-me/SKILL.md) | mattpocock | 通过访谈明确工作流的目标和规格 |
| 开发中 | [perfect-docs](https://github.com/mattpocock/skills/blob/main/skills/in-progress/perfect-docs/SKILL.md) | mattpocock | 组织、编写和审查软件库的文档站点 |
| 开发中 | [setup-ts-deep-modules](https://github.com/mattpocock/skills/blob/main/skills/in-progress/setup-ts-deep-modules/SKILL.md) | mattpocock | 用 dependency-cruiser 约束 TypeScript 模块的访问边界 |
| 开发中 | [software-factory](https://github.com/mattpocock/skills/blob/main/skills/in-progress/software-factory/SKILL.md) | mattpocock | 统一自动化软件交付中的任务和服务术语 |
| 开发中 | [writing-fragments](https://github.com/mattpocock/skills/blob/main/skills/in-progress/writing-fragments/SKILL.md) | mattpocock | 收集零散写作素材 |
| 开发中 | [writing-beats](https://github.com/mattpocock/skills/blob/main/skills/in-progress/writing-beats/SKILL.md) | mattpocock | 组织叙事顺序，逐步引入概念 |
| 开发中 | [writing-shape](https://github.com/mattpocock/skills/blob/main/skills/in-progress/writing-shape/SKILL.md) | mattpocock | 将素材按段落组织成文章 |
| 杂项 | [git-guardrails-claude-code](https://github.com/mattpocock/skills/blob/main/skills/misc/git-guardrails-claude-code/SKILL.md) | mattpocock | 为 Claude Code 配置拦截高风险 Git 命令的钩子 |
| 杂项 | [migrate-to-shoehorn](https://github.com/mattpocock/skills/blob/main/skills/misc/migrate-to-shoehorn/SKILL.md) | mattpocock | 将 TypeScript 测试中的类型断言迁移到 shoehorn |
| 杂项 | [scaffold-exercises](https://github.com/mattpocock/skills/blob/main/skills/misc/scaffold-exercises/SKILL.md) | mattpocock | 生成课程练习、答案和讲解的目录结构 |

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
