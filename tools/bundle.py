#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build a self-contained source installer without fetching anything."""
from pathlib import Path
import sys
import compose

project = Path(__file__).resolve().parents[1]
output = Path(sys.argv[1]) if len(sys.argv) > 1 else project / "dist/cosmic-gestures.sh"
if output.resolve() == project / "cosmic-gestures.sh":
    raise SystemExit("Choose an output path outside the source file.")
text = (project / "cosmic-gestures.sh").read_text()
head, tail = text.split("# BEGIN SOURCES\n")
tail = tail.split("# END SOURCES\n")[1]
head = head.replace("SPDX-License-Identifier: MIT", "SPDX-License-Identifier: MIT AND GPL-3.0-only", 1)
blocks = ["copy_sources() {\n"]
for source, target in [
    ("packaging/arch/PKGBUILD", "PKGBUILD"),
    (None, "overview-gestures-v9.patch"),
    ("tools/settings.py", "settings.py"),
    ("LICENSE", "LICENSE"),
    ("LICENSES/GPL-3.0-only.txt", "GPL-3.0-only.txt"),
    ("NOTICE.md", "NOTICE.md"),
]:
    data = compose.render() if source is None else (project / source).read_text()
    marker = "CG_END_" + str(len(blocks))
    if marker in data.splitlines() or not data.endswith("\n"):
        raise ValueError(source)
    blocks.append(f"""    cat > "$work/{target}" <<'{marker}'\n{data}{marker}\n""")
output.parent.mkdir(parents=True, exist_ok=True)
output.write_text(head + "".join(blocks) + "}\n" + tail)
output.chmod(0o755)
