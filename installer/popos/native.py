# SPDX-License-Identifier: MIT
import subprocess
from pathlib import Path

from common.platforms import query


def version(name):
    return query("dpkg-query", "-W", "-f=${Version}", name)


def metadata(path):
    return [query("dpkg-deb", "-f", path, k) for k in ("Package", "Version")]


def candidates(version, temp):
    yield from Path("/var/cache/apt/archives").glob("cosmic-comp_*.deb")
    subprocess.run(
        ["apt-get", "download", "cosmic-comp=" + version], cwd=temp, check=True
    )
    yield from temp.glob("*.deb")


def command(path, offline=False):
    return ["dpkg", "-i", path]
