#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Apply optional COSMIC settings, restoring only our own changes."""
import json
import os
from pathlib import Path
import re
import sys
import tempfile

ROOT = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config") / "cosmic"
FILES = {
    "horizontal": ROOT / "com.system76.CosmicComp/v1/workspaces",
    "dock": ROOT / "com.system76.CosmicPanel.Dock/v1/plugins_center",
}
BUTTON = '"com.system76.CosmicPanelAppButton"'


def read(path):
    if path.is_symlink() or (path.exists() and not path.is_file()):
        raise ValueError(f"Unexpected file type at {path}")
    return path.read_bytes().decode() if path.exists() else None


def write(path, expected, updated):
    path.parent.mkdir(parents=True, exist_ok=True)
    if updated is None:
        if read(path) == expected:
            path.unlink()
        return
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as fp:
        temp = Path(fp.name)
        fp.write(updated.encode())
    try:
        if read(path) != expected:
            raise RuntimeError(f"Changed concurrently: {path}")
        if expected is not None:
            temp.chmod(path.stat().st_mode & 0o777)
        temp.replace(path)
    finally:
        temp.unlink(missing_ok=True)


def edit(key, text):
    if key == "horizontal":
        if text is None:
            return ("(workspace_mode: OutputBound, workspace_layout: Horizontal, "
                    "action_on_typing: None, workspace_wraparound: true)\n")
        pattern = r"(\bworkspace_layout\s*:\s*)Vertical\b"
        if len(re.findall(pattern, text)) == 1 and "//" not in text and "/*" not in text:
            return re.sub(pattern, r"\1Horizontal", text)
    elif text and '"com.system76.CosmicAppList"' in text:
        wings = read(FILES[key].with_name("plugins_wings")) or ""
        if BUTTON not in text + wings and re.fullmatch(
            r'\s*Some\s*\(\s*\[\s*(?:"[\w.@+-]+"\s*,\s*)*(?:"[\w.@+-]+"\s*)?\]\s*\)\s*',
            text,
        ):
            left, right = text.rsplit("]", 1)
            separator = "" if left.rstrip().endswith(",") else ","
            return left.rstrip() + separator + "\n    " + BUTTON + ",\n]" + right
    return text


def main():
    action, folder, *flags = sys.argv[1:]
    log = Path(folder) / "settings.json"
    if action == "restore":
        changes = json.loads(log.read_bytes())
        for key, (before, after) in changes.items():
            path = FILES[key]
            if read(path) == after:
                write(path, after, before)
            else:
                print(f"Leaving {key} unchanged. It has been edited since installation.")
    elif action == "apply" and len(flags) == 2:
        changes = {}
        for (key, path), enabled in zip(FILES.items(), flags):
            if enabled == "1":
                before = read(path)
                after = edit(key, before)
                if before != after:
                    changes[key] = [before, after]
                else:
                    print(f"Leaving {key} unchanged. Already set or an unsupported layout.")
        if changes:
            write(log, None, json.dumps(changes))
            for key, pair in changes.items():
                write(FILES[key], *pair)
    else:
        raise SystemExit("Use the installer to manage settings.")


if __name__ == "__main__":
    main()
