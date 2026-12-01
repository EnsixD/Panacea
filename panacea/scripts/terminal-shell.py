#!/usr/bin/env python3
"""Read or persist Foot's shell override without changing the login shell."""
import json
import os
from pathlib import Path
import re
import shlex
import shutil
import sys
import tempfile


def shell_value(text):
    section = "main"
    value = ""
    for line in text.splitlines():
        match = re.match(r"\s*\[([^]]+)\]", line)
        if match:
            section = match[1]
        elif section == "main" and re.match(r"\s*shell\s*=", line):
            value = line.split("=", 1)[1].strip()
    return value


def set_override(text, executable):
    lines = text.splitlines(keepends=True)
    section = "main"
    found = False
    for index, line in enumerate(lines):
        match = re.match(r"\s*\[([^]]+)\]", line)
        if match:
            section = match[1]
        elif section == "main" and re.match(r"\s*shell\s*=", line):
            lines[index] = "shell=" + shlex.quote(executable) + "\n"
            found = True
    if not found:
        lines.append("\n[main]\nshell=" + shlex.quote(executable) + "\n")
    return "".join(lines)


def main():
    directory = Path.home() / ".config/foot"
    custom = directory / "custom.ini"
    text = custom.read_text() if custom.exists() else ""
    if len(sys.argv) > 1:
        name = sys.argv[1]
        executable = shutil.which(name) if name in ("fish", "zsh") else None
        if not executable:
            raise ValueError("Shell is not installed: " + name)
        directory.mkdir(parents=True, exist_ok=True)
        temporary = None
        try:
            with tempfile.NamedTemporaryFile(mode="w", dir=directory, delete=False) as output:
                temporary = output.name
                output.write(set_override(text, executable))
            os.chmod(temporary, custom.stat().st_mode & 0o777 if custom.exists() else 0o600)
            os.replace(temporary, custom)
        finally:
            if temporary and os.path.exists(temporary):
                os.unlink(temporary)
        text = custom.read_text()
    base = directory / "foot.ini"
    value = shell_value(text) or (shell_value(base.read_text()) if base.exists() else "")
    command = shlex.split(value)
    print(json.dumps({"shell": Path(command[0]).name if command else ""}))


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError) as error:
        print(error, file=sys.stderr)
        sys.exit(1)
