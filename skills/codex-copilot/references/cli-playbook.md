# Codex 调用与排查

从本 Skill 目录用 POSIX sh 运行。示例中的 `tree` 和 `prompt` 为已核准工作目录和提示文件的绝对路径。使用私有临时目录保存任务文件。

```sh
sh scripts/run-codex.sh review "$tree" "$prompt"
```

接口为 `[--write] TASK DIRECTORY PROMPT_FILE [MODEL]`。末尾模型参数仅在用户本次指定时填写，优先于 `CODEX_MODEL`。未指定时省略 `-m`，继承 CLI 配置。设置 `CODEX_PROFILE` 时同时传递 `-p`。

| 任务 | 推理深度 |
| --- | --- |
| review | high |
| analysis | xhigh |
| implementation | medium |
| cross-check | high |

`cross-check` 需要 `PRIOR_MODEL` 指定首轮实际模型，并通过参数或环境变量明确目标模型。同名时停止，不能绕过用户的选择。模型或档位不可用时报告原因，不静默切换。

只读使用 `--ephemeral --no-read-memories -s read-only`，授权写入才使用 `workspace-write`。脚本使用 `--no-subagents`，需要支持该参数的 CLI。不要绕过沙箱或审批。若工具阻止特定任务，先核对实际权限和任务范围，禁止以改写提示规避限制。

## 双路审查

在同一份稳定快照上分别准备架构和正确性提示词。每个脚本先输出本次结果目录，后台运行时将该路径分开保存。

```sh
jobs_dir=$(mktemp -d /tmp/copilot-jobs.XXXXXXXX) || exit 1
sh scripts/run-codex.sh analysis "$tree" "$architecture" > "$jobs_dir/analysis" &
first=$!
sh scripts/run-codex.sh review "$tree" "$correctness" > "$jobs_dir/review" &
second=$!
printf '%s\n' "$first" "$second" > "$jobs_dir/pids"
first_rc=0
second_rc=0
wait "$first" || first_rc=$?
wait "$second" || second_rc=$?
printf 'results=%s analysis=%s review=%s\n' "$jobs_dir" "$first_rc" "$second_rc"
[ "$first_rc" -eq 0 ] && [ "$second_rc" -eq 0 ]
```

## 判断结果

- 先看退出码，再读 `stderr.log`、`report.txt` 和 `requested-model.txt`。模型记录是请求值，核对可用的运行日志后再声明实际模型。退出码 0 只表示拿到了候选报告。检查覆盖、证据、阻塞和最终结论。
- 遇到超时、137 或宿主中断，按本次 PID、父子关系和工作目录核对残留进程，检查日志是否继续增长。确认旧任务结束后再重跑，不按名称批量终止。每次调用自动分配新目录。
- 日志和提示副本可能包含源码。保存必要证据后按材料敏感性清理本次目录。
