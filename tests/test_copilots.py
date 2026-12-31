"""Exercise installed runners without network, credentials or model calls."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
FAKE = """#!/bin/sh
set -eu
case "${OUTCOME:-}" in
  error) exit 7 ;;
  denied) echo 'auto-denied' >&2 ;;
  conflict) echo 'warning: --mode plan has no effect' >&2 ;;
esac
pwd -P > "$CAPTURE/cwd"
if [ "$1" = exec ]; then
  while [ "$1" != -o ]; do printf '%s\\n' "$1"; shift; done > "$CAPTURE/args"
  cat > "$CAPTURE/input"
  [ "${OUTCOME:-}" != missing ] || exit 0
  exec > "$2"
else
  while [ "$1" != -p ]; do printf '%s\\n' "$1"; shift; done > "$CAPTURE/args"
  printf '%s' "$2" > "$CAPTURE/input"
fi
case "${OUTCOME:-}" in
  empty) exit 0 ;;
  whitespace) printf '  ' ;;
  *) echo done ;;
esac
"""


class Copilots(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.tree = self.root / "sample tree"
        self.tree.mkdir()
        self.prompt = self.root / "my prompt"
        self.prompt.write_text('review "$x"\nnext line')
        for tool in ("agy", "codex"):
            fake = self.root / tool
            fake.write_text(FAKE)
            fake.chmod(0o700)
        self.env = dict(PATH=f"{self.root}:/usr/bin:/bin", CAPTURE=str(self.root),
                        HOME=str(self.root))
        subprocess.run(["sh", "install.sh", "--local"], cwd=ROOT, env=self.env,
                       check=True, stdout=subprocess.PIPE)

    def launch(self, tool, task="review", model=None, write=False, **env):
        skill = self.root / ".agents/skills" / f"{tool}-copilot"
        args = ["sh", skill / f"scripts/run-{tool}.sh"]
        if write:
            args.append("--write")
        args.extend([task, self.tree, self.prompt])
        if model:
            args.append(model)
        result = subprocess.run(args, env={**self.env, **env}, capture_output=True, text=True)
        if result.stdout:
            run = Path(result.stdout.strip())
            self.assertEqual(run.parent, Path("/tmp"))
            self.assertTrue(run.name.startswith(f"{tool}-copilot."))
            self.addCleanup(shutil.rmtree, run)
        return result

    def flags(self, *args, **kwargs):
        result = self.launch(*args, **kwargs)
        self.assertEqual(result.returncode, 0, result.stderr)
        run = Path(result.stdout.strip())
        self.assertEqual((run / "report.txt").read_text().strip(), "done")
        prompt = (self.root / "input").read_text()
        self.assertIn("禁止再委托", prompt)
        self.assertIn(self.prompt.read_text(), prompt)
        return (self.root / "args").read_text().splitlines()

    def test_snapshot_guides_match(self):
        installed = self.root / ".agents/skills"
        self.assertEqual(
            (installed / "agy-copilot/references/snapshot.md").read_bytes(),
            (installed / "codex-copilot/references/snapshot.md").read_bytes(),
        )

    def test_physical_workspace_after_symlink(self):
        target = self.root / "physical"
        (target / "sub").mkdir(parents=True)
        expected = target / "repo"
        expected.mkdir()
        (self.root / "repo").mkdir()
        link = self.root / "link"
        link.symlink_to(target / "sub", target_is_directory=True)
        self.tree = link / ".." / "repo"
        for tool in ("agy", "codex"):
            with self.subTest(tool=tool):
                args = self.flags(tool)
                cwd = (self.root / "cwd").read_text().strip()
                self.assertTrue(expected.samefile(cwd))
                if tool == "codex":
                    self.assertTrue(expected.samefile(args[args.index("-C") + 1]))

    def test_defaults_and_permissions(self):
        for task, effort in [("review", "high"), ("analysis", "xhigh"),
                             ("implementation", "medium")]:
            agy = self.flags("agy", task)
            self.assertEqual(agy[agy.index("--model")+1], "gemini-4-neon-" + effort)
            self.assertIn("plan", agy)
            self.assertNotIn("--disable-slash-commands", agy)
            codex = self.flags("codex", task)
            self.assertEqual(codex[codex.index("--effort")+1], effort)
            self.assertIn("read-only", codex)
            self.assertNotIn("-m", codex)
            self.assertIn("--no-subagents", codex)
        self.assertIn("accept-edits", self.flags("agy", "implementation", write=True))
        self.assertIn("workspace-write", self.flags("codex", "implementation", write=True))

    def test_model_selection(self):
        for tool in ("agy", "codex"):
            env = {tool.upper() + "_MODEL": "configured"}
            self.assertIn("configured", self.flags(tool, **env))
            self.assertIn("explicit", self.flags(tool, model="explicit", **env))
            self.assertNotEqual(self.launch(tool, "cross-check", **env).returncode, 0)
            self.assertNotEqual(self.launch(tool, "cross-check", PRIOR_MODEL="configured",
                                            **env).returncode, 0)
        self.assertIn("claude-opus-5-5-high", self.flags("agy", "cross-check", PRIOR_MODEL="a"))
        self.assertNotEqual(self.launch("codex", "cross-check", PRIOR_MODEL="a").returncode, 0)
        args = self.flags("codex", "cross-check", "b", PRIOR_MODEL="a", CODEX_PROFILE="profile")
        self.assertEqual(args[args.index("-p")+1], "profile")

    def test_failure_paths(self):
        for tool in ("agy", "codex"):
            self.assertNotEqual(self.launch(tool, write=True).returncode, 0)
            self.assertNotEqual(self.launch(tool, "unknown").returncode, 0)
            self.assertEqual(self.launch(tool, OUTCOME="error").returncode, 7)
            for outcome, content in (("empty", b""), ("whitespace", b"  ")):
                with self.subTest(tool=tool, outcome=outcome):
                    result = self.launch(tool, OUTCOME=outcome)
                    self.assertNotEqual(result.returncode, 0)
                    self.assertEqual((Path(result.stdout.strip()) / "report.txt").read_bytes(), content)
        missing = self.launch("codex", OUTCOME="missing")
        self.assertNotEqual(missing.returncode, 0)
        self.assertFalse((Path(missing.stdout.strip()) / "report.txt").exists())
        for reason in ("denied", "conflict"):
            self.assertNotEqual(self.launch("agy", OUTCOME=reason).returncode, 0)
