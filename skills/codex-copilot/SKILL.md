---
name: codex-copilot
description: >-
  Orchestrate external Codex CLI (`codex exec`) from a primary agent (e.g.
  Antigravity or Claude Code) for independent read-only code/PR review, blind
  parallel co-review and synthesis, architecture or convergence audit,
  adversarial plan review, bug reproduction, and strictly bounded
  implementation/fix delegation with worktree isolation, threat-model
  boundaries, and bounded review-fix loops. Do NOT activate when the current
  execution host itself is Codex CLI or when already running inside a delegated
  task (prevents recursive or ping-pong calls).
  当主 Agent 需要调度外部 codex cli 进行独立只读代码/PR审核、主 Agent 与 Codex
  联合背靠背审核汇总（co-review）、架构或收敛审计、方案对抗复审、问题复现或带严格边界的
  委托修改与审修闭环时使用；若当前宿主本身是 Codex CLI 或已处于受托任务中，禁止触发。
---

# Codex Copilot

仅在允许调用外部 Codex 且材料可交给该服务时使用。当前宿主是 Codex CLI 或当前任务已由其他 Agent 委托时停止，避免递归与双向转调。主 Agent 保留验收和交付权。

## 派发

1. 按 [快照核对](references/snapshot.md) 固定输入，写明目标范围、运行前提、生效规范和排除项。禁止给独立审核员透露自己的初步结论。
2. 按 [任务模板](references/prompt-templates.md) 准备提示词。选任务后按 [执行手册](references/cli-playbook.md) 调用 [run-codex.sh](scripts/run-codex.sh)。模型、推理档位和写权限分别处理。
3. 独立审查与联合盲审用 `review`。架构、根因或方案质疑用 `analysis`。复现和定向修改用 `implementation`，默认只读。仅在获准写入时对独立工作树使用 `--write`，事先约定路径、禁区、验证命令和停止条件。
4. 跨模型复核用 `cross-check`。传入首轮实际模型 ID，核对本次模型与首轮不同。脚本只能比较 ID 字符串。别名、默认模型或运行时选择无法核实时，明确说明未证实异构，不能算作跨模型验证。

## 联合审查与裁决

- 联合盲审时先启动外部审核，主 Agent 同时独立审查同一快照并记录草稿。各方完成后再交换结论。外部失败时区分已完成与缺失的审查。
- 逐条回查源码、契约和触发条件。共识提高置信度，P0–P3 按影响与触发条件定级。单方发现同样核验，结论冲突时优先用最小复现裁决；仍有取舍时列出依据和推荐。
- 合并重复问题，统一给出严重度、来源、证据、裁决、建议与未验证项。核对实际覆盖，空报告、仅有计划、权限阻塞或漏审目标均不能判定通过。
- 审修默认最多三轮。复审聚焦已确认的问题及新增风险。没有新证据时结束；连续两轮只增加假设和复杂度时停止打补丁，复盘根因与范围。

## 验收

主 Agent 对照派发前快照检查差异与新增文件，隔离越界变更，只移入确认过的修改。独立执行定向验证，区分本地测试、模拟回放和真实环境结果。提交、推送、发布仍需原任务授权。按快照手册清理本次临时工作树和报告。
