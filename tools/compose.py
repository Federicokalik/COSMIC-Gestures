#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Assemble the compositor patch from per-file integration diffs and Rust modules."""
from hashlib import sha256
from pathlib import Path
import argparse
import re

ROOT = Path(__file__).resolve().parents[1]
HOOKS = ROOT / "compositor/hooks"
OVERLAY = ROOT / "compositor/overlay"


def render():
    chunks = []
    for path in sorted(HOOKS.rglob("*.patch")):
        name = path.relative_to(HOOKS).with_suffix("").as_posix()
        data = path.read_text()
        if not data.startswith(f"diff --git a/{name} b/{name}\n") or data.count("diff --git ") != 1:
            raise ValueError(f"Expected a single diff for {name}")
        chunks.append(data)
    for path in sorted(OVERLAY.rglob("*.rs")):
        name = path.relative_to(OVERLAY).as_posix()
        data = path.read_text()
        if not data.endswith("\n") or " " in name:
            raise ValueError(f"Check file name or final newline in {name}")
        lines = data[:-1].split("\n")
        chunks.append(f"diff --git a/{name} b/{name}\nnew file mode 100644\n"
                      f"--- /dev/null\n+++ b/{name}\n@@ -0,0 +1,{len(lines)} @@\n")
        chunks.extend("+" + line + "\n" for line in lines)
    return "".join(chunks)


def replace_hash(text, suffix, digest, count=1):
    updated, n = re.subn(r"[a-f0-9]{64}(?=" + re.escape(suffix) + ")", digest, text)
    if n != count:
        raise ValueError(f"Unexpected checksum count for {suffix!r}: {n}")
    return updated


def refresh(patch):
    recipe = ROOT / "packaging/arch/PKGBUILD"
    installer = ROOT / "cosmic-gestures.sh"
    patch_sha = sha256(patch.encode()).hexdigest()
    recipe_text = replace_hash(recipe.read_text(), "')\nprepare()", patch_sha)
    script = replace_hash(installer.read_text(), "' \"$patch\"", patch_sha)
    script = replace_hash(script, "' PKGBUILD", sha256(recipe_text.encode()).hexdigest())
    helper_sha = sha256((ROOT / "tools/settings.py").read_bytes()).hexdigest()
    script = replace_hash(script, "' settings.py", helper_sha)
    script = replace_hash(script, "' ]] || fail 'Settings helper", helper_sha, 2)
    recipe.write_text(recipe_text)
    installer.write_text(script)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, nargs="?")
    parser.add_argument("--refresh", action="store_true", help="Update pinned SHA-256 values")
    args = parser.parse_args()
    if not args.output and not args.refresh:
        parser.error("Provide OUTPUT and/or --refresh")
    patch = render()
    if args.refresh:
        refresh(patch)
    if args.output:
        args.output.write_text(patch)
