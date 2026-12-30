#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Register the local development build in the current user's application library."""
import argparse
import os
from pathlib import Path
import tempfile

manager = Path(__file__).resolve().parent
app_id = "io.github.Federicokalik.CosmicGestures"
data = Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share")
entry = data / "applications" / f"{app_id}.desktop"
marker = f"X-COSMIC-Gestures-Checkout={manager}"
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--remove", action="store_true")
args = parser.parse_args()
if entry.is_symlink() or (entry.exists() and marker not in entry.read_text().splitlines()):
    raise SystemExit(f"Another installation owns {entry}.")
if args.remove:
    entry.unlink(missing_ok=True)
    raise SystemExit(0)

binary = manager / "target/debug/cosmic-gestures"
if not binary.is_file() or not os.access(binary, os.X_OK):
    raise SystemExit("Build first with cargo build --locked --manifest-path manager/Cargo.toml")
# Desktop entries perform an extra layer of unescaping before parsing Exec.
if any(char in str(manager) for char in '\n\r\\'):
    raise SystemExit("Unsupported checkout path.")
command = str(binary).replace("%", "%%")
for char in '"`$':
    command = command.replace(char, "\\\\" + char)
entry.parent.mkdir(parents=True, exist_ok=True)
with tempfile.NamedTemporaryFile(mode="w", dir=entry.parent, delete=False) as handle:
    handle.write(f"""[Desktop Entry]
Type=Application
Name=COSMIC Gestures
Comment=Configure three-finger gestures in COSMIC
Comment[it]=Configura le gesture a tre dita in COSMIC
Icon=input-touchpad
Exec="{command}"
Terminal=false
Categories=Settings;DesktopSettings;
Keywords=Touchpad;Gestures;Workspaces;
StartupNotify=true
{marker}
""")
Path(handle.name).replace(entry)
print(entry)
