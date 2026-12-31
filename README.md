# zevwings/skills

可复用的通用 Agent Skills 仓库，附带无外部依赖的 POSIX Shell 安装脚本，支持直接通过 `raw.githubusercontent.com` 一键安装到 `~/.agents/skills/`。

## 一键安装

安装全部 Skill 到 `~/.agents/skills/`（保留该目录下已有的其他 Skill，不清空目录）：

```sh
curl -fsSL https://raw.githubusercontent.com/zevwings/skills/main/install.sh | sh
```

查看仓库内可用 Skill：

```sh
curl -fsSL https://raw.githubusercontent.com/zevwings/skills/main/install.sh | sh -s -- --list
```

## 常用参数

通过 `sh -s -- <参数>` 传入选项：

| 参数 | 说明 |
| --- | --- |
| `--skill <name>` | 仅安装/更新指定 Skill（可重复传入） |
| `--ref <ref>` | 指定分支、Tag 或 Commit SHA（默认 `main`） |
| `--dest <dir>` | 自定义安装目录（默认 `$HOME/.agents/skills`） |
| `--link-claude` | 在 `$HOME/.claude/skills/<name>` 创建软链 |
| `--link-gemini` | 在 `$HOME/.gemini/config/skills/<name>` 创建软链 |
| `--uninstall <name>` | 卸载指定 Skill 并清理指向它的匹配软链（可重复传入） |
| `--local [dir]` | 从本地仓库检出目录安装，不下载 tarball |
| `--list` | 列出可用 Skill，不修改安装目录 |

示例：仅安装 `codex-copilot` 并同时软链给 Claude Code：

```sh
curl -fsSL https://raw.githubusercontent.com/zevwings/skills/main/install.sh | sh -s -- --skill codex-copilot --link-claude
```

本地测试安装：

```sh
./install.sh --local --dest /tmp/skills-test
```

## 已收录 Skills

| Skill | 说明 |
| --- | --- |
| [`codex-copilot`](./skills/codex-copilot/SKILL.md) | 外部 Codex CLI（`codex exec`）协同护栏：覆盖 4 类 `task` 路由（`review` / `analysis` / `implementation` / `cross-check`）、独立只读代码/PR 审核、主 Agent + Codex 联合背靠背审核汇总（`co-review`）、worktree 隔离委托施工、3 轮审修熔断、残留进程排查和结果核验。 |
| [`agy-copilot`](./skills/agy-copilot/SKILL.md) | 由 Codex 等宿主调用外部 Antigravity CLI（`agy`），覆盖 4 类 `task` 默认模型路由（`review` / `analysis` / `implementation` / `cross-check`）、独立复审、主 Agent + `agy` 联合背靠背审核汇总（`co-review`）、方案质疑及隔离工作树复现/修复，由主 Agent 核验结果。 |

### 模型与深度覆写（可选）

两份 copilot Skill 共用同一套 4 类 `task` 契约（`review` / `analysis` / `implementation` / `cross-check`）与 fail-fast 原则（不可用即报错停止，不静默换型或降级）：

- `agy-copilot`：本次显式模型参数 > `AGY_MODEL` > 场景默认模型；调用前可通过 `agy models` 核对可用 ID。
- `codex-copilot`：本次显式模型参数 > `CODEX_MODEL` > `~/.codex/config.toml` 默认模型（另可选 `CODEX_PROFILE`），按 4 类 `task` 自动匹配 `--effort`（`high` / `xhigh` / `medium` / `high`）。

两个 Skill 可独立安装。分别使用 [AGY 执行手册](skills/agy-copilot/references/cli-playbook.md) 和 [Codex 执行手册](skills/codex-copilot/references/cli-playbook.md) 中的脚本，各次调用独立保存结果。`implementation` 默认只读，授权修改还需要显式传入 `--write`。`cross-check` 需要首轮实际模型 `PRIOR_MODEL` 和不同的目标模型，Codex 侧须明确指定目标。共识影响置信度，严重度按实际后果和触发条件判定。

## 目录约定

```text
.
├── install.sh              # POSIX sh 安装/更新/卸载脚本（tarball 原子替换）
└── skills/
    └── <skill-name>/
        ├── SKILL.md        # 必填：Skill 入口与触发说明
        ├── scripts/        # 可选：CLI 执行脚本
        └── references/     # 可选：参考手册与 Prompt 模板
```

新增 Skill 时只需放在 `skills/<skill-name>/` 并提供 `SKILL.md`，`install.sh` 会自动发现并完整复制该目录。

## 隐私与安全约定

- 本仓库为 **Public**，仅存放通用、去敏的 Skill 与脚本，不包含任何私有项目名、内部模型/账号标识、密钥或本机绝对路径。
- `install.sh` 仅替换本次选中的 `~/.agents/skills/<name>` 子目录（通过同目录暂存 + 备份原子切换），不会修改或删除其他无关 Skill。
- 若使用私人 fork 仓库，可通过环境变量 `GITHUB_TOKEN` 传入访问令牌。
