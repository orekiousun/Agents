# `ue-skill-eval` 团队快速上手指南

本工具帮助研发同学以统一流程验收 Unreal Engine Skill：先对文档质量与上下文冗余做自动体检，再通过 T3 Code 拉起干净会话连接本机 Unreal Editor 跑真实闭环实测，最后汇总暴露问题与修订建议。

---

## 首次使用前准备（约 3 分钟）

1. **放到 Agent 可发现目录（仅需一次，任选其一且不要重复放多份）**
   - 将本 `ue-skill-eval` 文件夹复制或建立目录联接（Junction）到以下任一位置（推荐用户级通用目录，Codex / T3 Code 均会自动扫描）：
     - 用户通用目录（推荐）：`%USERPROFILE%\.agents\skills\ue-skill-eval`
     - 或 Codex 专用目录：`%USERPROFILE%\.codex\skills\ue-skill-eval`
     - 或当前仓库项目目录：`<repo>\.agents\skills\ue-skill-eval`
   ```powershell
   New-Item -ItemType Junction -Path "$env:USERPROFILE\.agents\skills\ue-skill-eval" -Target "<你的存放路径>\ue-skill-eval"
   ```
   > 只保留其中一处即可（重复放置会导致列表出现同名两条）；新建或链接后，在 Codex 下一轮对话或新开会话即可发现（也可用 `$ue-skill-eval` 显式调用）。

2. **确认 Python 版本（需 3.12 – 3.14）**
   ```powershell
   python --version
   ```
3. **安装评测 CLI**
   ```powershell
   python -m pip install --upgrade "skillevaluator[tier2,security]"
   skillevaluator --version
   ```
   > 若暂时不想安装该 CLI，也可以让 Agent 直接跳过静态评分，只拉起 T3 Code 会话做 UE 真机实测。

4. **一次性配置个人 API Key（仅 LLM 评分需要，配好一次长期复用）**
   - 浏览器打开 `https://console-auth.nie.netease.com/mymessage/mymessage`，登录个人账号后复制 **`v2token`**。
   - 按照 [环境与代理配置参考](references/skillevaluator-setup.md) 第 0.2 节的持久化命令写入当前 Windows 用户环境变量（或直接把 `v2token` 交给 Agent 帮你代为写入），配好一次后新旧会话均会自动读取，仅在过期报 `403` 时重新更新一次即可。
   - **免 Key 也能做什么**：不配置 Token 时，离线静态检查与连接本地 Unreal Editor 的真机闭环实测都能正常运行。

---

## 常用对话开场白示例

复制以下任意一句发给 Agent 即可启动：

- **首次体验 / 环境不齐时**  
  > “帮我用 `ue-skill-eval` 检查一下 `<我的 Skill 路径>`，我电脑不确定有没有装好工具，先做环境预检。”
- **仅检查文档规范与重复度（不开编辑器）**  
  > “用 `ue-skill-eval` 对 `<我的 Skill 路径>` 跑一轮静态评分和去重检查，不要连接 Unreal Editor。”
- **带真实 UE Editor 单组验收（例如配表/资产修改类）**  
  > “现在编辑器开着，用 `ue-skill-eval` 对 `<我的 Skill 路径>` 做完整三阶段验收，实测目录放在临时测试路径里。”
- **带 Skill vs 不带 Skill 对比（例如 PIE 技能或蓝图测试）**  
  > “请使用 `ue-skill-eval` 用 Baseline vs Treatment 串行对照测试 `<我的 Skill 路径>` 在 PIE 里的表现。”

---

## 使用注意事项

- **不改原文件**：评测过程不会直接修改你自己的 Skill，也不修改业务项目目录（除经你确认的隔离测试夹具外）。
- **报告位置**：每次结果统一生成在系统临时目录（`%TEMP%\ue-skill-eval-<run-id>\`）下的 `eval-summary.md` 和 `eval-summary.json`。
- **关于 `gitleaks` 提示**：如机器未装 `gitleaks`，密钥扫描子项会提示 `incomplete` 或 `skipped`，不影响静态打分、去重检查及真机验收结果。
- **单编辑器串行**：真机闭环测试会排队使用当前 Unreal Editor，请勿在测试过程中手动同时操作 PIE 或删改临时夹具。
