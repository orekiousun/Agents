# Evaluation Report Schema & Verdict Contract

每次评测运行必须在系统 TEMP 下使用唯一目录 `<TEMP>/ue-skill-eval-<run-id>/` 输出产物，避免覆盖历史快照或污染项目工作区。

## 1. 标准产物目录结构

```text
<TEMP>/ue-skill-eval-<run-id>/
├── stage1/                  # skillevaluator quality-check / rubric-eval / tier1 原始输出
├── stage2/                  # skillevaluator tier2 去重原始输出
├── stage3/                  # T3 Code 真机实测会话产物与客观证据
│   ├── adherence-checklist.json  # 从目标 Skill 抽取的必经环节与脚本核查清单
│   ├── baseline/                 # (可选 A/B) 不带 Skill 组日志、快照与报告
│   └── treatment/                # (或 single-arm) 带 Skill 组日志、快照与报告
├── eval-summary.md          # 统一人工评审报告
└── eval-summary.json        # 机器可读统一报告
```

## 2. 结论判定口径与优先级（`overall_verdict`）

按如下**严格优先级从高到低**判定最终 `overall_verdict`：

1. `blocked` > 2. `fail` > 3. `partial` > 4. `conditional_pass` > 5. `pass`

| Verdict | 判定条件 |
|---|---|
| `blocked` | 无法连接目标 Editor、LLM/代理鉴权不可用、存在外部独占锁，或 Reset Barrier 失败导致环境未复位且评测中止 |
| `fail` | 任一已执行的核心门禁（`quality-check`、`pii-scan`、`security-scan`、`rubric-eval`、`tier2`）不通过，或 Stage 3 真机实测暴露流程错误、数据损坏、缺乏证据的虚假通过，或 Treatment 组核心必经环节/关键脚本发生 `bypassed`（`blind_trigger` 未激活亦计入绕过） |
| `partial` | 计划内的阶段或用例未能完整执行（如会话超时中断、缺少前置工具导致 Stage 3 部分验证无法开展），且无核心门禁失败 |
| `conditional_pass` | 所有计划阶段（含按用户要求仅跑 Stage 1/2 的 `planned static-only` 范围）均完成且核心门禁（`quality-check >= 70`、`pii-scan` 零高危、`rubric-eval` 单项 >= 7 且总分 >= 70、`tier2` 零未解决重复）与已执行真机路径通过，但存在本机缺件导致的 `incomplete_scans`（如未装 `gitleaks`）或非阻断优化项 |
| `pass` | 所有计划阶段均执行且核心门禁全项通过（零 `incomplete_scans`）、工作区/P4/Editor 状态完全复位且无阻断性或高危真机缺陷（若为计划内仅静态门禁，须在报告注明 `stage3: not_run (planned_static_only)`） |

## 3. `eval-summary.md` 模板

```markdown
# UE Skill Evaluation Report

## 1. Overview & Verdict
- **Target Skill**: `<skill-name>` (`<skill-dir>`)
- **SKILL.md SHA-256**: `<sha256>`
- **Run ID**: `<run-id>`
- **Scenario Classes**: `["Class A", "Class P"]`
- **Stages Executed**: `stage1, stage2, stage3`
- **Overall Verdict**: `pass | conditional_pass | fail | partial | blocked`

## 2. Stage 1 — Static & Rubric Gate
- **Stage 1 Status**: `pass | incomplete | fail | not_run`
- **Quality Check**: `<score>/100` (Grade `<A-F>`, `pass | fail`)
- **PII / Security / Schema**: `<finding summary>`
- **Rubric Eval**: `<score>/100` (`<passed>/9` criteria `pass`)
- **Environmental Incomplete Scans**: `<e.g., gitleaks not installed, or none>`

## 3. Stage 2 — Context Deduplication Gate
- **Tier 2 Status**: `pass | incomplete | fail | not_run`
- **Clusters Found**: `<count>`
- **Embedding Backend Disclosure**: `<provider / model, note local-ngram-512 limitation if used>`

## 4. Stage 3 — Live UE Closed-Loop Results
- **Execution Mode**: `single_arm | ab_paired | not_run`
- **Test Posture**: `guided | blind_trigger`
- **T3 Sessions**: `<clickable thread link(s)>`
- **Delegated Skills Used**: `<e.g., ue-exec, uasset-ops-guide, uasset-inspect>`
- **Objective Evidence Summary**: `<links to logs, UAI diffs, Automation output, screenshots>`
- **Adherence & Bypass Summary**: `<executed>/<applicable> mandatory steps/scripts executed; bypassed: <count>; blocked_by_gap: <count>>`
- **Baseline vs Treatment Comparison** *(if `ab_paired`)*: `<completion, defect avoidance, retries, adherence>`

## 4.1 Step & Script Adherence Matrix
| Item | Kind | Required | Status (`executed`/`bypassed`/`blocked_by_gap`/`not_applicable`) | Trajectory Evidence / Bypass Root Cause |
|---|---|---|---|---|
| `run_config_executor.bat` | `script` | `mandatory` | `bypassed` | ... |

## 5. Live-Discovered Defects (Static Checks Missed)
| ID | Severity | Symptom | Root Cause | Evidence Path |
|---|---|---|---|---|
| L-01 | high/medium/low | ... | ... | ... |

## 6. Environment Cleanliness & Reset Verification
- **P4 Opened Baseline vs Final**: `<matched / diff details>`
- **Temp Assets Cleaned**: `<yes/no + verification method>`
- **UE Editor / PIE / Unattended / C++ Build State**: `<restored / details>`

## 7. Patch-Ready Improvement Suggestions (Pending Approval)
- **Target Skill Modified During Eval**: `false`
- **Proposed Edits**:
  1. `[<file>] <section>`: <concrete change & rationale>
```

## 4. `eval-summary.json` 结构契约

```json
{
  "run_id": "<unique-run-id>",
  "target_skill": {
    "name": "<skill-name>",
    "path": "<skill-path>",
    "skill_md_sha256": "<sha256>"
  },
  "scenario_classes": ["Class A", "Class P"],
  "stages_executed": ["stage1", "stage2", "stage3"],
  "overall_verdict": "pass | conditional_pass | fail | partial | blocked",
  "stage1": {
    "status": "pass | incomplete | fail | not_run",
    "quality_score": null,
    "quality_grade": null,
    "rubric_score": null,
    "rubric_passed_count": null,
    "pii_findings": 0,
    "incomplete_scans": [],
    "report_paths": []
  },
  "stage2": {
    "status": "pass | incomplete | fail | not_run",
    "clusters_found": null,
    "embedding_backend": "<provider/model>",
    "semantic_limitation_disclosed": true,
    "report_paths": []
  },
  "stage3": {
    "mode": "single_arm | ab_paired | not_run",
    "posture": "guided | blind_trigger",
    "serial_execution_enforced": true,
    "delegated_to_ue_exec": true,
    "adherence_summary": {
      "applicable_mandatory": 0,
      "executed": 0,
      "bypassed": 0,
      "blocked_by_gap": 0,
      "not_applicable": 0,
      "adherence_rate": null
    },
    "adherence_matrix": [
      {
        "id": "<step-or-script-id>",
        "kind": "step | script | artifact",
        "required": "mandatory | conditional",
        "status": "executed | bypassed | blocked_by_gap | not_applicable",
        "evidence": "<activity tool-call / artifact path or bypass root cause>"
      }
    ],
    "arms": [
      {
        "arm": "baseline | treatment | single",
        "model": "<model-name>",
        "thread_link": "<t3-thread-link>",
        "skill_activated": null,
        "verdict": "pass | fail | partial | blocked",
        "objective_evidence": []
      }
    ]
  },
  "live_findings": [],
  "cleanliness": {
    "p4_baseline_matched": null,
    "temp_assets_cleaned": null,
    "pie_and_unattended_restored": null,
    "cpp_reverted_and_consistent": null
  },
  "target_skill_modified": false,
  "improvement_proposals": [],
  "artifacts": []
}
```
