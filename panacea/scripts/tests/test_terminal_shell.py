import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / "terminal-shell.py"


class TerminalShellTest(unittest.TestCase):
    def test_persistence_validation_and_preserving_custom_settings(self):
        with tempfile.TemporaryDirectory() as temporary:
            home = Path(temporary)
            foot = home / ".config/foot"
            foot.mkdir(parents=True)
            (foot / "foot.ini").write_text("[main]\nshell=/usr/bin/fish\n")
            custom = foot / "custom.ini"
            original = "# keep me\n[main]\nfont=Example:size=15\n[key-bindings]\nclipboard-copy=Control+c\n"
            custom.write_text(original)
            binary = home / "bin"
            binary.mkdir()
            zsh = binary / "zsh"
            zsh.write_text("#!/bin/sh\nexit 0\n")
            zsh.chmod(0o755)
            environment = dict(os.environ, HOME=str(home), PATH=str(binary))

            def run(*arguments):
                return subprocess.run([sys.executable, str(SCRIPT), *arguments],
                                      env=environment, capture_output=True, text=True)

            self.assertEqual(json.loads(run().stdout)["shell"], "fish")
            self.assertEqual(run("zsh").returncode, 0)
            saved = custom.read_text()
            self.assertTrue(saved.startswith(original))
            self.assertIn("shell=" + str(zsh), saved)
            # A fresh process reads the saved value, as after a reboot.
            self.assertEqual(json.loads(run().stdout)["shell"], "zsh")
            self.assertNotEqual(run("fish").returncode, 0)
            self.assertNotEqual(run("sh; touch /tmp/unwanted").returncode, 0)
            self.assertEqual(custom.read_text(), saved)
            self.assertEqual(run("zsh").returncode, 0)
            self.assertEqual(custom.read_text(), saved)

    def test_replace_only_main_shell(self):
        import importlib.util
        spec = importlib.util.spec_from_file_location("terminal_shell", SCRIPT)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        text = "[main]\nshell=/bin/fish\nfont=Example\n[search-bindings]\nshell=keep\n"
        result = module.set_override(text, "/bin/zsh")
        self.assertEqual(result, text.replace("shell=/bin/fish", "shell=/bin/zsh"))
        self.assertEqual(module.shell_value(result), "/bin/zsh")


if __name__ == "__main__":
    unittest.main()
