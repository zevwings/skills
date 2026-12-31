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

# Codex Copilot（外部 Codex CLI 协同护栏）

将外部 `codex` CLI 作为**独立只读审核员**或**受控施工助手**调度，避免裸跑审核陷入复杂度螺旋、越界修改污染工作区、孤儿进程互踩或误报中断浪费上下文。

## 0. 防递归与权责门禁（强制）

1. **禁止自调与双向嵌套**：若当前执行宿主本身就是 Codex CLI，或当前已处于外部受托任务中，**立即停止**，禁止触发或执行 `codex exec`（避免自调递归或 `agy ↔ codex` 乒乓循环）。
2. **权责边界**：Codex 只负责只读审核或指定边界内的复现与代码改动；默认禁止其执行 `git commit`、`git push`、合并 PR 或触碰范围外文件。最终验收、测试复核与 Git 交付权始终归主 Agent，且不替代项目既有 PR/发布门禁。
3. **复用固定命令形态**：直接按 [cli-playbook.md](./references/cli-playbook.md) 拼装命令，不要每次任务重复运行 `codex exec --help`；仅当实际参数报错时再按需查看。

## 1. 模式选择与核心流程

| 模式 | 适用场景 | 沙箱与档位默认值 |
| --- | --- | --- |
| `review` | 独立只读代码/PR 审核、收敛/架构审计 | `-s read-only --ephemeral --no-read-memories --effort high` |
| `co-review` | 主 Agent 与 Codex 背靠背并行独立审核并交叉汇总 | Codex 走 `review` 档位后台运行；主 Agent 趁等待窗口独立自审，双方完成后再对照汇总 |
| `delegate` | 问题复现、边界明确的定向修复或精修 | `-s workspace-write --effort medium`（按需加 `--approve-for-me`） |
| `loop` | 并行多角度审核、方案对抗复审、有界审修闭环 | 常规审核 `high`、架构/根因/对抗复审 `xhigh`；施工按需交主 Agent 或 `delegate`；默认 **3 轮熔断** |

### 选择模型与推理深度

每次调用按任务设置 `task`，与 `agy-copilot` 保持同一套 4 任务契约。选择模型不改变沙箱写入权限：

| `task` | 适用场景 | 默认 `--effort` | 说明 |
| --- | --- | --- | --- |
| `review` | 独立审查和联合盲审（`review` / `co-review`） | `high` | 常规代码与 PR 审查 |
| `analysis` | 架构设计、根因分析和方案对抗复审 | `xhigh` | 深层推理与边界复核 |
| `implementation` | 复现和定向修改（`delegate`） | `medium` | 兼顾速度与精度 |
| `cross-check` | 跨模型交叉验证 | `high` | 从 Antigravity / Claude 调 Codex 本身即异构；需指定专用复核模型时由用户或 `CODEX_MODEL` 传入 |

- **模型优先级**：**用户本次明确指定（`requested_model`）> 环境变量 `CODEX_MODEL` > 省略 `-m`（继承 `~/.codex/config.toml` 默认模型）**；若设置 `CODEX_PROFILE`，追加 `-p "$CODEX_PROFILE"`。
- **记录与 fail-fast**：执行前将本次实际使用的 `task` / `model` / `effort` 写入 `<scratch>/requested-model.txt`。模型或 `--effort` 档位不可用时，报告所选值与原因并停止该次调用，**不静默换型或静默降级**。

### 模式 A：`review`（独立只读审核）

- 统一走 `codex exec`，**不要裸跑无边界说明的 `codex review --uncommitted`**（缺乏 `-o` 落盘、`-C` 指定目录、`-s` 显式沙箱与威胁模型边界）。
- Prompt 必须使用 [prompt-templates.md](./references/prompt-templates.md) 的审核骨架，写清 5 项：
  1. **快照基准**：分支、`HEAD` / base ref、是否含未提交变更。
  2. **生效规范与排除项**：指定项目规则文档及明确不纳入本次审理的跨 PR/未来规划内容。
  3. **运行前提与威胁模型边界（核心防空转）**：说明脚本/服务的实际运行场景，明确排除非目标威胁（如不要求用户态维护脚本抵御极端微秒级内核竞态与同时 Ctrl+C）。
  4. **只读约束**：提醒只读沙箱无法写构建缓存目录，不执行会写盘的构建/测试，如实列出未验证项。
  5. **结构化输出**：要求输出 `Verdict (PASS | CHANGES_REQUESTED | BLOCK)`、`P0–P3` 分级发现（附精确文件路径、行号、证据、是否属当前变更范围）及覆盖边界。
- 完成后，主 Agent 必须对关键发现做一手源码核验，再决定采纳、驳回或延后。

### 模式 B：`co-review`（主 Agent + Codex 联合背靠背审核汇总）

- **背靠背盲审与零空等**：先在后台启动 `codex exec` 只读审核（提供范围、规范、威胁模型，**保留主 Agent 自己的初步根因猜测以防诱导**）；主 Agent 不空等，立刻利用 4–5 分钟等待窗口独立读源码完成自审并形成草稿；**双方均完成后再拆开对照**，防止锚定偏差。
- **三类交叉仲裁规则**：
  - **双方共识**：两边独立发现的同类问题 → 高置信度，直接纳入必改/高优清单（附源码行号证据）；
  - **单方报出**：仅主 Agent 或仅 Codex 提出 → 回到一手源码、生效规范与威胁模型逐条核验，明确裁定为「确认补漏（采纳）」或「误报/过度假设（驳回并给理由）」；
  - **观点冲突**：双方结论相反 → 列清各自源码依据与权衡；小分歧可补一轮聚焦争议点的对抗复审，涉及架构/范围取舍交用户拍板。
- **统一交付**：按 [prompt-templates.md](./references/prompt-templates.md) 的联合汇总模板向用户交付**一份去重后的总表**（标注来源 `主 Agent | Codex | 共识`、核验裁决与归属），不直接堆砌两份原始长报告。

### 模式 C：`delegate`（受控委托施工 / 复现 / 修复）

- **工作区隔离**：若主工作区有未提交改动，或需要并行执行多个任务，主 Agent 必须先创建独立 `git worktree add --detach <worktree> <base>`（有子模块时补初始化并声明禁止回写）。任务收尾验收推送后及时 `git worktree remove`。
- **派发前先定边界**：主 Agent 先查清相关引用范围，在 Prompt 中显式写明：
  - **允许修改的文件白名单**；
  - **禁止触碰的文件/目录清单**；
  - **禁止执行 `git commit`、`git push`、改写他人未提交改动**；
  - **必跑的定向验证命令**。
- **权限克制**：默认 `-s workspace-write`；仅在任务明确需要非交互自动审批命令时加 `--approve-for-me`；**严禁使用 `--dangerously-bypass-approvals-and-sandbox`**。
- **验收闭环**：Codex 完成后，主 Agent 必须独立检查 `git status`、`git diff`（核对无越界改动）与验证结果，再决定是否提交或推送。

### 模式 D：`loop`（并行审核、对抗复审与有界审修闭环）

- **大型改动推荐流程**：
  1. 并行启动两路只读 `codex exec`（例如：收敛/边界审计 + 正确性/回归审查），输出到不同 `-o` 文件。
  2. 主 Agent 一手源码核验两份报告，去重合并成修改方案。
  3. 再启动一次只读 `codex exec` 对**汇总修改方案**做对抗性复审（查正确性、必要性、遗漏连带项与误删测试风险）。
  4. 修正方案后再动手修改。
- **强制熔断规则（默认 3 轮）**：
  - 审修循环默认最多 **3 轮**。
  - 若达到 3 轮仍未 `PASS`，或**连续 2 轮**围绕同一模块冒出新理论假设、代码行数与状态机复杂度持续膨胀，**必须立即停手**，不要继续打小补丁追求“零评论”。
  - 停手后转向整体根因复盘：判断是否存在双真源/架构失衡（需要降维重构），或是否缺失威胁模型与非目标排除项。

## 2. 长耗时与异常处置护栏

- **异步执行 + 文件落盘**：`--effort high` 审核通常耗时 4–5 分钟，含编译测试的施工可达 9–14 分钟。务必后台运行，Prompt 走 stdin 文件重定向（`- < <prompt.md>`），标准输出写日志文件，最终结论通过 `-o <report.md>` 读取。
- **假退出 `137` 与孤儿进程**：遇到包装器返回 `137`、超时或宿主重启时，重跑前**必须先运行 `pgrep -fl "codex exec"`**。确认旧进程已退出或精准 `kill` 后再启动新任务，防止双进程互踩同一 `-o` 报告或工作树。
- **上游安全误报中断（`cybersecurity risk`）**：审查权限校验、凭证过滤或超大 diff 时若触发误报中断，先在 Prompt 开头声明“本地工程仓的防御性代码质量审计”，并把整包原始 diff 拆分为按模块/文件列表只读审读当前 `HEAD` 源码后重试。

## 参考资料

- 命令模板、Worktree/Submodule 准备与排查速查：[references/cli-playbook.md](./references/cli-playbook.md)
- 只读审核、对抗性方案复审与委托施工 Prompt 模板：[references/prompt-templates.md](./references/prompt-templates.md)
