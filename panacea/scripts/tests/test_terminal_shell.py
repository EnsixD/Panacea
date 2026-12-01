import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
import importlib.util


SCRIPT = Path(__file__).resolve().parents[1] / "terminal-shell.py"
spec = importlib.util.spec_from_file_location("terminal_shell", SCRIPT)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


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
            self.assertNotEqual(run("sh; touch /tmp/unwanted").returncode, 0)
            self.assertEqual(custom.read_text(), saved)
            self.assertEqual(run("zsh").returncode, 0)
            self.assertEqual(custom.read_text(), saved)

    def test_replace_only_main_shell(self):
        text = "[main]\nshell=/bin/fish\nfont=Example\n[search-bindings]\nshell=keep\n"
        result = module.set_override(text, "/bin/zsh")
        self.assertEqual(result, text.replace("shell=/bin/fish", "shell=/bin/zsh"))
        self.assertEqual(module.shell_value(result), "/bin/zsh")

    def test_installed_shell_needs_no_privileges(self):
        with patch.object(module.shutil, "which", return_value="/usr/bin/fish"), \
             patch.object(module.subprocess, "run") as run:
            self.assertEqual(module.ensure_shell("fish"), "/usr/bin/fish")
            run.assert_not_called()

    def test_install_supported_managers(self):
        for manager, arguments in (
            ("pacman", ["-S", "--needed", "--noconfirm"]),
            ("apt-get", ["install", "-y"]),
            ("dnf", ["install", "-y"]),
            ("zypper", ["--non-interactive", "install"]),
        ):
            with self.subTest(manager=manager):
                installed = False

                def which(name, path=None):
                    if name == "zsh":
                        return "/usr/bin/zsh" if installed else None
                    return "/usr/bin/" + name if name in (manager, "pkexec") else None

                def install(*args, **kwargs):
                    nonlocal installed
                    installed = True

                with patch.object(module.shutil, "which", side_effect=which), \
                     patch.object(module.subprocess, "run", side_effect=install) as run:
                    self.assertEqual(module.ensure_shell("zsh"), "/usr/bin/zsh")
                    self.assertEqual(run.call_args.args[0],
                                     ["/usr/bin/pkexec", "/usr/bin/" + manager, *arguments, "zsh"])

    def test_cancelled_or_failed_install_keeps_config(self):
        with tempfile.TemporaryDirectory() as temporary:
            home = Path(temporary)
            foot = home / ".config/foot"
            foot.mkdir(parents=True)
            custom = foot / "custom.ini"
            original = "[main]\nshell=/usr/bin/fish\n"
            custom.write_text(original)
            for code in (1, 126, 127):
                def which(name, path=None):
                    return None if name == "zsh" else "/usr/bin/" + name

                with patch.object(module.Path, "home", return_value=home), \
                     patch.object(module.sys, "argv", [str(SCRIPT), "zsh"]), \
                     patch.object(module.shutil, "which", side_effect=which), \
                     patch.object(module.subprocess, "run", side_effect=subprocess.CalledProcessError(code, "pkexec")):
                    with self.assertRaises(subprocess.CalledProcessError):
                        module.main()
                self.assertEqual(custom.read_text(), original)

    def test_unsupported_shell_never_installs(self):
        with patch.object(module.subprocess, "run") as run:
            with self.assertRaises(ValueError):
                module.ensure_shell("zsh; id")
            run.assert_not_called()


if __name__ == "__main__":
    unittest.main()
