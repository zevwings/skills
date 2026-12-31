# 审查前核对快照

先确定目标文件、基线、是否含暂存区和未跟踪文件。记录原仓库的 HEAD、`git status --short --untracked-files=all` 和目标差异。只向允许使用的服务提供已授权材料。仅获准分享节选时，在独立目录提供去敏文本，避免暴露整仓和历史。

- PR 固定 base 和 head 的 SHA，按需求选择三点 diff（从合并基点）或两端比较。核对目标文件清单，避免把目标分支上的无关变动算入 PR。
- 本地只读审查可在内容稳定的原仓库进行。全部已跟踪改动用 `git diff HEAD`，仅暂存用 `git diff --cached`，仅未暂存用 `git diff`。未跟踪文件需另外列出并读取。
- 并行修改、授权写入或需要冻结输入时，每个写入任务用独立工作树。新工作树只含指定提交。下面示例从仓库根目录执行，复制指定路径的已跟踪最终内容，替换路径后用 sh 运行。

```sh
set -eu
base=$(git rev-parse --verify 'HEAD^{commit}')
run=$(mktemp -d /tmp/copilot-snapshot.XXXXXXXX)
printf '%s\n' "$run"
git diff --binary --no-ext-diff --no-textconv "$base" -- path/to/file > "$run/input.patch"
test -s "$run/input.patch" || exit 1
git worktree add --detach "$run/tree" "$base"
git -C "$run/tree" apply --index "$run/input.patch"
git -C "$run/tree" diff --binary --no-ext-diff --no-textconv HEAD > "$run/check.patch"
cmp "$run/input.patch" "$run/check.patch"
```

仅暂存时给导出命令加 `--cached`。此示例会把差异暂存，受托方应读取 `git diff HEAD`。只审未暂存部分时直接对原索引比较，不能假定补丁能应用到 HEAD。仅审未跟踪文件时跳过补丁步骤。另行逐个核对获准的新文件，保留相对路径复制并比对内容。子模块内的本地修改需单独取快照。

**预期有变更却看不到差异、范围不一致或输入在审查中变化时，停止验收。** 不给出 PASS。记录派发前的实际状态，验收时与其比较，区分原有变化和受托方新增修改。

工作树共享 Git 元数据，无法隔离凭证、网络及其他工具。需要强制只读时先落实环境限制。收尾前保存所需结果，检查主树、子模块内的改动和未跟踪文件。仅对本次创建且已确认无待保留内容的树运行 `git worktree remove "$run/tree"`。初始化过子模块时 Git 可能拒绝清理，保留现场并说明原因，不自动强删。
