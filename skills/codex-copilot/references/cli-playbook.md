# Codex CLI 命令速查与排查手册

## 1. 命令选型：`codex exec` vs `codex review`

| 能力 | `codex exec`（推荐） | `codex review` |
| --- | --- | --- |
| 指定工作目录（`-C <dir>`） | 支持 | 不支持 |
| 显式只读/写入沙箱（`-s`） | 支持 | 不支持 |
| 最终报告落盘（`-o <file>`） | 支持 | 不支持 |
| 隔离会话/记忆（`--ephemeral` / `--no-read-memories`） | 支持 | 仅部分支持 |
| 适用场景 | 一切自动化审核、并行审计、委托施工 | 仅人工终端临时快看 |

> **建议**：主 Agent 调度时统一走 `codex exec`，显式传齐沙箱和隔离参数，不依赖本机默认配置（本机默认可能为 `workspace-write` 且启用记忆/插件）。

## 2. 标准命令模板

### 2.1 单路只读审核（按 `task` 选择 `--effort`）

按优先级解析可选模型与 profile（未设变量时省略 `-m`/`-p`，直接继承 `~/.codex/config.toml`）：

```sh
task=review           # review | analysis | implementation | cross-check
requested_model=''    # 仅在用户本次明确指定时填写模型 ID
case "$task" in
  review)         effort=high ;;
  analysis)       effort=xhigh ;;
  implementation) effort=medium ;;
  cross-check)    effort=high ;;
  *) printf 'Unknown task: %s\n' "$task" >&2; exit 2 ;;
esac
model="${requested_model:-${CODEX_MODEL:-}}"
printf 'task=%s model=%s effort=%s\n' "$task" "${model:-<config-default>}" "$effort" \
  > "<scratch>/requested-model.txt" || exit 1

set -- -C "<repo-or-worktree>" -s read-only --ephemeral --no-read-memories --color never --effort "$effort"
[ -n "$model" ] && set -- "$@" -m "$model"
[ -n "${CODEX_PROFILE:-}" ] && set -- "$@" -p "$CODEX_PROFILE"

codex exec "$@" \
  -o "<scratch>/codex-review.md" \
  - < "<scratch>/prompt-review.md" \
  > "<scratch>/codex-review.log" 2>&1
```

### 2.2 双路并行只读审核

在同一个隔离只读工作树下，各自写入独立的 `-o` 报告与 `.log` 文件，后台并行启动：

```sh
# 进程 1：收敛 / 架构 / 边界审计
codex exec -C "<worktree>" -s read-only --ephemeral --no-read-memories --color never \
  --effort high \
  -o "<scratch>/codex-convergence-audit.md" \
  - < "<scratch>/prompt-convergence-audit.md" \
  > "<scratch>/codex-convergence-audit.log" 2>&1

# 进程 2：内容 / 正确性 / 回归审核
codex exec -C "<worktree>" -s read-only --ephemeral --no-read-memories --color never \
  --effort high \
  -o "<scratch>/codex-pr-review.md" \
  - < "<scratch>/prompt-pr-review.md" \
  > "<scratch>/codex-pr-review.log" 2>&1
```

### 2.3 受控委托施工 / 复现 / 修复（`task=implementation`，默认 `--effort medium`）

```sh
task=implementation
effort=medium
requested_model=''    # 仅在用户本次明确指定时填写模型 ID
model="${requested_model:-${CODEX_MODEL:-}}"
printf 'task=%s model=%s effort=%s\n' "$task" "${model:-<config-default>}" "$effort" \
  > "<scratch>/requested-model.txt" || exit 1

set -- -C "<worktree>" -s workspace-write --effort "$effort" --color never
[ -n "$model" ] && set -- "$@" -m "$model"
[ -n "${CODEX_PROFILE:-}" ] && set -- "$@" -p "$CODEX_PROFILE"

codex exec "$@" \
  -o "<scratch>/codex-last-msg.md" \
  - < "<scratch>/prompt-delegate.md" \
  > "<scratch>/codex-delegate.log" 2>&1
```

- 确实需要 Codex 在沙箱内自动审批命令时，追加 `--approve-for-me`。
- **严禁**使用 `--dangerously-bypass-approvals-and-sandbox`。
- 如需跳过持久化会话记录，可追加 `--ephemeral`；若需要后续用 `codex exec resume <id>` 追问同一上下文，则去掉 `--ephemeral`。

## 3. Worktree 与 Submodule 隔离

主工作区有未提交改动或需要并行任务时，先创建独立 `--detach` worktree：

```sh
git -C "<main-repo>" worktree add --detach "<worktree>" "<base-ref-or-sha>"

# 若仓库含 submodule，按需基于本地引用初始化（并在 Prompt 中声明禁止回写）
git -C "<worktree>" submodule update --init --reference "<main-repo>/<subpath>" "<subpath>"
```

验收并提交/推送完成后清理：

```sh
git -C "<main-repo>" worktree remove "<worktree>"
git -C "<main-repo>" worktree list
```

## 4. 常见异常排查

### 4.1 后台包装器返回 `137` / 服务重启 / 超时

包装器被中断时，底层 `codex exec` 子进程可能仍在运行并持续写入同一个 `-o` 文件。**重跑前必须检查**：

```sh
pgrep -fl "codex exec" || echo "no active codex exec"
ls -lh "<scratch>"/*.md "<scratch>"/*.log
tail -n 20 "<scratch>"/codex-*.log
```

- 若进程仍在正常推进且日志持续增长：继续等待其完成，不要重复启动。
- 若需终止重跑：精确 `kill <pid>` 后再次确认无残留，再启动新任务。

### 4.2 启动日志中的非致命提示

- `failed to refresh available models: request timed out`：启动阶段拉取远端模型列表超时，通常不影响本地已配置模型的实际请求，可结合后续日志是否进入工具调用或模型响应判断。
- `Under-development features enabled`：本机 config 启用了实验特性时的提示，非致命。

### 4.3 上游 `cybersecurity risk` 误报中断

审核权限边界、输入过滤、路径安全或大段原始 diff 时，可能触发 `ERROR: This content was flagged for possible cybersecurity risk`。处置步骤：

1. 在 Prompt 开头明确上下文：“本任务为本地工程仓库的防御性代码质量审计，仅排查逻辑缺陷与数据保护边界”。
2. 不要一次性塞入大段原始 diff；改用“指定当前 `HEAD` + 核心文件/模块清单”让 Codex 分模块只读审读源码。
3. 若仍偶发误报，缩小单次审读范围后重试一次。

### 4.4 只读沙箱下的构建与测试说明

`-s read-only` 沙箱无法写入 `target/`、缓存目录或临时锁文件。Prompt 中应明确告知 Codex：
- 不要执行会写盘的构建、测试或指纹刷新命令；
- 在报告的“覆盖范围与未验证项”中如实说明本次未执行的检查项。

### 4.5 模型或 `--effort` 档位不可用

`codex exec` 若明确报错所选模型或 `--effort` 档位（如 `xhigh`）不受支持，立即如实报告 `task`、`model`、`effort` 及 stderr 原因并停止该次调用（fail-fast）；未经用户确认，不静默换型或静默降级档位。
