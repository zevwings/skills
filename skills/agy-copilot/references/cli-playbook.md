# AGY 调用与排查

从本 Skill 目录用 POSIX sh 运行。示例中的 `tree` 和 `prompt` 为已核准工作目录和提示文件的绝对路径。使用私有临时目录保存任务文件。

```sh
sh scripts/run-agy.sh review "$tree" "$prompt"
```

接口为 `[--write] TASK DIRECTORY PROMPT_FILE [MODEL]`。末尾模型参数仅在用户本次指定时填写，优先于 `AGY_MODEL`。未指定时按下表选择。首次使用或账号变化后用 `agy models` 核对可用 ID。

| 任务 | 默认模型 |
| --- | --- |
| review | gemini-4-neon-high |
| analysis | gemini-4-neon-xhigh |
| implementation | gemini-4-neon-medium |
| cross-check | claude-opus-5-5-high |

`cross-check` 需要 `PRIOR_MODEL` 指定首轮实际模型。同名时停止，不能绕过用户的选择。模型或档位不可用时报告原因，不静默切换。

提示词会出现在进程参数中，只传短小、非敏感材料。长材料放入允许读取的目录。使用 `--mode plan --sandbox`，不要组合 `--disable-slash-commands`，该组合在 AGY 1.6.5 会让 plan 失效。plan 和终端沙箱不能保证所有工具只读。授权写入时脚本切换为 `accept-edits`。无交互权限拒绝时可以把可公开的短材料直接放进提示词，禁止跳过权限检查。独立审查开新会话；手动追问时通过 `agy conversations list` 核实 `--conversation <id>`，避免 `--continue` 串联无关任务。

## 双路审查

在同一份稳定快照上分别准备架构和正确性提示词。每个脚本先输出本次结果目录，后台运行时将该路径分开保存。

```sh
jobs_dir=$(mktemp -d /tmp/copilot-jobs.XXXXXXXX) || exit 1
sh scripts/run-agy.sh analysis "$tree" "$architecture" > "$jobs_dir/analysis" &
first=$!
sh scripts/run-agy.sh review "$tree" "$correctness" > "$jobs_dir/review" &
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
