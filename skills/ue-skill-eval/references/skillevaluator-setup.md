# SkillEvaluator Setup & Proxy Reference

本文件基于已实测验证的 `skillevaluator 1.3.1` 提供首次环境安装、免 Key 能力边界、内置代理 `scripts/codemaker_proxy.py` 与官方 Provider 的执行命令及判读方式。

## 0. 首次环境安装、API Key 获取与免 Key 降级矩阵

### 0.1 安装 `skillevaluator`（Python 3.12–3.14）

`skillevaluator 1.3.1` 要求 **Python >= 3.12 且 < 3.15**：

```powershell
python --version
python -m pip install --upgrade "skillevaluator[tier2,security]"
skillevaluator --version
skillevaluator doctor --tier all
```

- 如需连同仪表盘等全部可选组件一并安装，可改为 `python -m pip install --upgrade "skillevaluator[all]"`。
- `gitleaks` / `semgrep` 为可选安全扫描器；未安装时仅会导致对应子扫描标记为 `incomplete`，不影响核心门禁与 Stage 3 实测。

### 0.2 获取并一次性持久化 CodeMaker API Key（`v2token`）

团队同事使用内置 CodeMaker 网关时，**Base URL 与模型默认配置已内置于 `scripts/codemaker_proxy.py`**（上游 `https://api-code-maker.nie.netease.com/openai/v1`，推荐模型 `gpt-6.2-sol`）。只需**配置一次**写入 Windows 用户级环境变量，后续所有 Codex / T3 Code 会话都会自动继承或读取，无需每次重复输入：

1. 浏览器打开 `https://console-auth.nie.netease.com/mymessage/mymessage`，登录个人账号后复制 **`v2token`**。
2. 在本机 PowerShell 执行一次持久化配置（通过 `Read-Host -AsSecureString` 或安全传入，切勿将真实 Token 写入文件）：

```powershell
$sec = Read-Host "Paste CodeMaker v2token" -AsSecureString
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
try {
    $token = [Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr).Trim()
    [System.Environment]::SetEnvironmentVariable("SKILL_EVAL_LLM_API_KEY",        $token,                     "User")
    [System.Environment]::SetEnvironmentVariable("SKILL_EVAL_LLM_PROVIDER",       "openai-compatible",        "User")
    [System.Environment]::SetEnvironmentVariable("SKILL_EVAL_LLM_BASE_URL",       "http://127.0.0.1:8787/v1", "User")
    [System.Environment]::SetEnvironmentVariable("SKILL_EVAL_LLM_MODEL",          "gpt-6.2-sol",              "User")
    [System.Environment]::SetEnvironmentVariable("SKILL_EVAL_EMBEDDING_PROVIDER", "openai-compatible",        "User")
    [System.Environment]::SetEnvironmentVariable("SKILL_EVAL_EMBEDDING_BASE_URL", "http://127.0.0.1:8787/v1", "User")
    [System.Environment]::SetEnvironmentVariable("SKILL_EVAL_EMBEDDING_MODEL",    "local-ngram-512",          "User")
} finally {
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
    Remove-Variable token -ErrorAction SilentlyContinue
}
```

3. **在已打开会话中自动读取（免重启兜底）**：Agent 预检时应同时检查当前进程 env 与 Windows 用户级 env（如下命令），如用户级已设置则直接注入当前命令进程内存；只有用户级也为空、或网关返回 `403 Token is expired` 时才提示重新获取并覆盖一次 `SKILL_EVAL_LLM_API_KEY`：

```powershell
foreach ($k in @("SKILL_EVAL_LLM_API_KEY","SKILL_EVAL_LLM_PROVIDER","SKILL_EVAL_LLM_BASE_URL","SKILL_EVAL_LLM_MODEL","SKILL_EVAL_EMBEDDING_PROVIDER","SKILL_EVAL_EMBEDDING_BASE_URL","SKILL_EVAL_EMBEDDING_MODEL")) {
    if (-not [System.Environment]::GetEnvironmentVariable($k, "Process")) {
        $u = [System.Environment]::GetEnvironmentVariable($k, "User")
        if ($u) { [System.Environment]::SetEnvironmentVariable($k, $u, "Process") }
    }
}
```

> 说明：`skillevaluator` 在未单独设置 `SKILL_EVAL_EMBEDDING_API_KEY` 时会自动回退复用 `SKILL_EVAL_LLM_API_KEY`，因此只需维护一份 Key 即可。

### 0.3 缺件与无 Key 能力矩阵

| 本机当前状态 | 可立即执行的评测项 | 必须提示与降级处理 |
|---|---|---|
| 未安装 `skillevaluator` | 可选：直接跳到 **Stage 3（T3 Code 真机闭环）** | 先给出上方 `pip install` 命令询问是否安装；若用户暂不安装，`stage1`/`stage2` 记为 `not_run`，`overall_verdict` 记为 `partial` |
| 已安装，但**无 API Key** | 离线静态门禁（`quality-check`、`pii-scan`、`harness-check`、`tier1 --no-llm --skip secrets`）+ **Stage 3 真机闭环**；零聚类时可用占位 Key 连本地代理跑 `tier2` 向量去重 | 明确告知 `rubric-eval` 与重复簇 LLM 复判无法运行；若用户需要 Rubric 评分，再引导获取 `v2token` |
| 已安装 + 有 `v2token` 或官方 Key | 完整 **Stage 1 + Stage 2 + Stage 3** 全闭环 | 按第 2 节或第 3 节配置环境变量执行 |

## 1. 纯离线静态自检（无需 API Key）

适合先快速排查 Frontmatter、目录结构、行数限制、PII 路径泄露与脚本规范：

```powershell
$SkillDir = "$env:USERPROFILE\Desktop\PersonalSkills\<target-skill>"
$OutDir   = "$env:TEMP\ue-skill-eval-<run-id>\stage1"
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

skillevaluator quality-check $SkillDir -r cli,json -o $OutDir
skillevaluator pii-scan      $SkillDir -r cli,json -o $OutDir
skillevaluator harness-check $SkillDir
skillevaluator tier1 --no-llm --skip secrets $SkillDir -r cli,json -o $OutDir
```

> 说明：若本机未安装 `gitleaks`，`--skip secrets` 可避免环境缺件阻塞离线门禁，但最终报告仍需如实记录 `secrets` 为 `skipped` / `incomplete`，不可将其当成“全项检查通过”的证明。

## 2. 通过内置 `scripts/codemaker_proxy.py` 运行完整 Stage 1 & Stage 2

内置脚本 `scripts/codemaker_proxy.py` 是本地 OpenAI 兼容转发服务（默认监听 `http://127.0.0.1:8787/v1`，默认上游 `https://api-code-maker.nie.netease.com/openai/v1`，可通过 `--upstream` 参数或 `CODEMAKER_UPSTREAM_BASE` 环境变量覆盖）：
- `GET /health`：返回代理状态、版本标记与当前上游地址。
- `POST /v1/embeddings`：提供纯本地 512 维哈希向量（`local-ngram-512`，绕过上游禁用 `/v1/embeddings` 的 404）。
- `POST /v1/chat/completions`：剥离上游拦截的 `response_format` 字段（避免 HTTP 422）后转发至上游网关。

### 2.1 检查端口、验证监听进程并按需启动代理

检查监听端口时必须过滤 `-State Listen`（避免把上一轮残留的 `TimeWait` 连接误判为活跃服务）。若端口已有监听者，须结合进程命令行核验归属并探测 `/health` 与 `/v1/embeddings`；若端口被其他进程占用，应换用空闲端口（如 `--port 8788` 并同步修改 `BASE_URL`）。自启代理时若探活超时须在 `catch` 中立即停止子进程并中止：

```powershell
$SkillRoot   = "<skill-dir>"
$ProxyScript = Join-Path $SkillRoot "scripts/codemaker_proxy.py"
if (-not (Test-Path $ProxyScript)) { throw "Missing bundled proxy script: $ProxyScript" }

$PortInUse = Get-NetTCPConnection -LocalPort 8787 -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
$ProxyProc = $null

if ($PortInUse) {
    $cmdLine = (Get-CimInstance Win32_Process -Filter "ProcessId=$($PortInUse.OwningProcess)" -ErrorAction SilentlyContinue).CommandLine
    if ($cmdLine -notmatch "codemaker_proxy\.py") {
        throw "Port 8787 is occupied by another process (PID=$($PortInUse.OwningProcess)); switch to a free port via --port"
    }
    $health = Invoke-RestMethod -Uri "http://127.0.0.1:8787/health" -Method Get -TimeoutSec 3
    if ($health.service -ne "codemaker-proxy") {
        throw "Existing listener on 8787 failed /health identity check"
    }
} else {
    $ProxyProc = Start-Process -FilePath "python" -ArgumentList @($ProxyScript, "--host", "127.0.0.1", "--port", "8787") -PassThru -WindowStyle Hidden
    try {
        $ready = $false
        for ($i = 0; $i -lt 10; $i++) {
            try {
                $health = Invoke-RestMethod -Uri "http://127.0.0.1:8787/health" -Method Get -TimeoutSec 2
                $probe  = Invoke-RestMethod -Uri "http://127.0.0.1:8787/v1/embeddings" -Method Post -ContentType "application/json" -Body '{"input":"probe","model":"local-ngram-512"}' -TimeoutSec 2
                if ($health.service -eq "codemaker-proxy" -and $probe.data[0].embedding.Count -eq 512) { $ready = $true; break }
            } catch { }
            Start-Sleep -Milliseconds 500
        }
        if (-not $ready) { throw "scripts/codemaker_proxy.py failed /health or /v1/embeddings readiness probe on 127.0.0.1:8787" }
    } catch {
        if ($ProxyProc -and -not $ProxyProc.HasExited) { Stop-Process -Id $ProxyProc.Id -Force }
        throw
    }
}
```

### 2.2 配置环境变量并执行评测

在执行前通过环境变量或受保护输入设置 `$env:SKILL_EVAL_LLM_API_KEY`（严禁把真实 Key、JWT 或账号路径写入脚本、命令回显或报告文件中）：

```powershell
$env:SKILL_EVAL_LLM_PROVIDER       = "openai-compatible"
$env:SKILL_EVAL_LLM_BASE_URL       = "http://127.0.0.1:8787/v1"
$env:SKILL_EVAL_LLM_MODEL          = "gpt-6.2-sol"

$env:SKILL_EVAL_EMBEDDING_PROVIDER = "openai-compatible"
$env:SKILL_EVAL_EMBEDDING_BASE_URL = "http://127.0.0.1:8787/v1"
$env:SKILL_EVAL_EMBEDDING_API_KEY  = $env:SKILL_EVAL_LLM_API_KEY
$env:SKILL_EVAL_EMBEDDING_MODEL    = "local-ngram-512"

$Stage1Dir = "$env:TEMP\ue-skill-eval-<run-id>\stage1"
$Stage2Dir = "$env:TEMP\ue-skill-eval-<run-id>\stage2"
New-Item -ItemType Directory -Force -Path $Stage1Dir, $Stage2Dir | Out-Null

skillevaluator quality-check $SkillDir -r cli,json -o $Stage1Dir
skillevaluator pii-scan      $SkillDir -r cli,json -o $Stage1Dir
skillevaluator rubric-eval   $SkillDir -r cli,json -o $Stage1Dir
skillevaluator tier1         $SkillDir -r cli,json,html -o $Stage1Dir
skillevaluator tier2         $SkillDir -r cli,json,html -o $Stage2Dir
```

若需要做**跨 Skill 查重**，追加 `--catalog <catalog.json>` 参数运行 `skillevaluator tier2`。

### 2.3 清理临时代理进程

仅关闭本次评测自启的 `$ProxyProc`，不影响用户原有的后台服务：

```powershell
if ($ProxyProc -and -not $ProxyProc.HasExited) {
    Stop-Process -Id $ProxyProc.Id -Force
}
```

## 3. 直连官方 Provider 环境变量矩阵

当使用官方直连 Endpoint 时，无需启动 `codemaker_proxy.py`：

| Provider | Chat 环境变量 | Embedding 环境变量 | 说明 |
|---|---|---|---|
| OpenAI | `SKILL_EVAL_LLM_PROVIDER=openai`、`OPENAI_API_KEY` | 同左（默认 `text-embedding-3-small`） | 如改用自定义基址可设 `OPENAI_BASE_URL` |
| NVIDIA Build | `SKILL_EVAL_LLM_PROVIDER=nv_build`、`NVIDIA_API_KEY` | `SKILL_EVAL_EMBEDDING_PROVIDER=nv_build`、`NVIDIA_API_KEY` | 默认使用 NIM 托管模型 |
| Anthropic | `SKILL_EVAL_LLM_PROVIDER=anthropic`、`ANTHROPIC_API_KEY` | 需单独配置 `SKILL_EVAL_EMBEDDING_PROVIDER=openai` 或 `nv_build` | Anthropic 不提供 Embedding API |

## 4. 报告判读与门禁规则

- **`quality-check`**：总分 0–100，等级 A（>=90）、B（>=80）、C（>=70）。重点检查 `Deduction` 明细（如缺少推荐章节、Token 超 5,000 估算上限、嵌套参考链接、Windows 反斜杠路径或缺失示例）。
- **`pii-scan`**：必须零 HIGH/CRITICAL 发现（常见误触是文档中出现了个人主目录路径或真实域名邮箱，应改用 `$env:USERPROFILE` / `<TEMP>` 与占位符）。
- **`rubric-eval`**：共 9 项指标（满分 10）。CLI 默认 `--min-score 70`，要求**加权总分 >= 70/100 且 9 项指标单项均 >= 7/10** 才判 PASS（仅内部库函数默认常数为 60）。任一低分项的 `notes` 应转入最终报告的「改进建议」。
- **`tier1` 汇总**：关注 `overall_status` 与 `incomplete_scans`。若 `incomplete_scans` 仅包含本机缺失的 `gitleaks` / `semgrep` 或网关不支持 `response_format` 引起的 `skillspector-llm`，应在 `eval-summary` 中单列 `environmental_incomplete`，不能把存在 skipped/incomplete 的运行报告成“全部检查已通过”。
- **`tier2` 汇总与阻断阈值**：检查 `Found N cluster(s)` 与最终判定状态。CLI 默认门禁阈值为技能内去重 `0.80`（跨技能 `--catalog` 为 `0.75`）；若存在未豁免的高危重复簇导致 `fail` 或工作上限触发导致 `incomplete`，应阻断进入 Stage 3 或由用户显式审批豁免。若使用 `local-ngram-512`，必须在报告中注明该限制。注意 `tier2` 启动前会校验 `SKILL_EVAL_LLM_*` 是否已配置，即使聚类数为 0 也需保持 LLM 相关变量非空。
