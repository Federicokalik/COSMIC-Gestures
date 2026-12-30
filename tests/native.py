# SPDX-License-Identifier: MIT
"""No real network, privilege elevation or package transactions."""

import copy
import json
import subprocess as sp
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "installer"))
from common import activation, catalog, launcher, platforms, transaction

VERSION = "1.12.0-2"
TARGET = "1.12.0-2.100"
STATE = {
    "profile": "arch",
    "system": "rolling",
    "arch": "x86_64",
    "versions": {
        name: VERSION
        for name in ("cosmic-comp", "cosmic-app-library", "cosmic-workspaces")
    },
}
BUILD = dict(**STATE, cosmic="1.12.0", target=TARGET)


class Profiles(unittest.TestCase):
    def test_platforms(self):
        for distro, expected in [
            ("cachyos", "arch"),
            ("pop", "popos"),
            ("fedora", "fedora"),
        ]:
            self.assertEqual(platforms.detect({"ID": distro}, "x86_64")[0], expected)
        for distro in ("debian", "ubuntu", "steamos"):
            with self.assertRaises(ValueError):
                platforms.detect({"ID": distro}, "x86_64")
        with self.assertRaises(ValueError):
            platforms.series("1:1.11.9-3")
        self.assertEqual(platforms.series("1:1.12.0-2.1"), "1.12.0")

    def test_catalog(self):
        def entry(n, pre):
            return {"tag": f"cg-{n}-1", "builds": [BUILD]}, pre

        rows = list(catalog.choices([entry(9, False), entry(10, True)], STATE))
        self.assertEqual(rows[0][0], "cg-10-1/0")
        self.assertTrue(rows[0][2] and rows[0][3])
        other = copy.deepcopy(STATE)
        other["versions"]["cosmic-comp"] = "1.12.0-3"
        self.assertFalse(catalog.matches(BUILD, other))
        self.assertFalse(catalog.matches(BUILD, dict(STATE, profile="popos")))
        self.assertFalse(catalog.matches(BUILD, dict(STATE, system="45")))

    def test_cachyos_rebuild(self):
        src = {
            "cosmic-comp": "1:1.12.0-2",
            "cosmic-workspaces": "2:1.12.0-1",
            "cosmic-app-library": "1:1.12.0-1",
        }
        item = dict(BUILD, versions=src, target="1:1.12.0-2.100")
        state = dict(STATE, versions={k: v + ".1" for k, v in src.items()})
        with patch("platform.freedesktop_os_release", return_value={"ID": "arch"}):
            self.assertFalse(catalog.matches(item, state))
        with patch("platform.freedesktop_os_release", return_value={"ID": "cachyos"}):
            self.assertTrue(catalog.matches(item, state))
            state["versions"]["cosmic-comp"] = item["target"]
            self.assertTrue(catalog.matches(item, state))
            state["versions"]["cosmic-workspaces"] = "2:1.12.0-1.2"
            self.assertFalse(catalog.matches(item, state))

    def test_offline_commands(self):
        for name, cmd in [("arch", "pacman"), ("popos", "dpkg"), ("fedora", "rpm")]:
            self.assertEqual(platforms.adapter(name).command("backup", True)[0], cmd)

    def test_signature(self):
        with tempfile.TemporaryDirectory() as tmp:
            d = Path(tmp)
            private = d / "secret"
            public = d / "public"
            data = d / "catalog.json"
            data.write_text(json.dumps({"tag": "cg-1-1", "builds": []}))
            sp.run(
                ["openssl", "genrsa", "-out", private, "2048"],
                check=True,
                stderr=sp.DEVNULL,
            )
            sp.run(
                ["openssl", "pkey", "-in", private, "-pubout", "-out", public],
                check=True,
            )
            sp.run(
                [
                    "openssl",
                    "dgst",
                    "-sha256",
                    "-sign",
                    private,
                    "-out",
                    d / "catalog.sig",
                    data,
                ],
                check=True,
            )
            with patch.object(catalog, "KEY", public):
                catalog.verify(d, "cg-1-1")
                data.write_text("{}")
                with self.assertRaises(sp.CalledProcessError):
                    catalog.verify(d, "cg-1-1")


class Recovery(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        d = self.d = Path(tmp.name)
        self.binary = d / "installed"
        self.original = d / "cache"
        self.new = d / "download"
        self.binary.write_text(VERSION)
        self.original.write_text(VERSION)
        self.new.write_text(TARGET)
        self.native = Mock()
        self.native.candidates.return_value = [self.original]
        self.native.metadata.side_effect = lambda p: ["cosmic-comp", p.read_text()]
        self.native.command.side_effect = lambda p, offline: ["mock", p]
        self.state = lambda: dict(
            STATE,
            versions={**STATE["versions"], "cosmic-comp": self.binary.read_text()},
        )

        def install(command, check):
            self.assertEqual(command[:2], ["sudo", "mock"])
            self.binary.write_bytes(command[-1].read_bytes())

        mocks = [
            patch.multiple(
                transaction,
                DATA=d,
                ROOT=d,
                BINARY=self.binary,
                snapshot=self.state,
                binary_hash=platforms.digest,
                adapter=lambda key: self.native,
            ),
            patch.object(catalog, "CACHE", d / "empty"),
            patch.object(
                catalog,
                "selected",
                return_value=(BUILD, self.new, platforms.digest(self.new)),
            ),
            patch("builtins.input", return_value="s"),
            patch.object(transaction.sp, "run", side_effect=install),
        ]
        for m in mocks:
            m.start()
            self.addCleanup(m.stop)

    def test_interruption_and_offline_restore(self):
        transaction.transact("release")
        (self.d / "active").rename(self.d / "pending")
        self.original.unlink()
        self.new.unlink()
        transaction.transact()
        self.assertEqual(self.binary.read_text(), VERSION)
        self.assertIsNone(transaction.recovery())

    def test_invalid_backup(self):
        self.original.write_text("other")
        with self.assertRaises(ValueError):
            transaction.transact("release")
        self.assertEqual(self.binary.read_text(), VERSION)

    def test_cancelled(self):
        with patch("builtins.input", return_value="n"), self.assertRaises(ValueError):
            transaction.transact("release")
        self.assertIsNone(transaction.recovery())
        self.assertEqual(self.binary.read_text(), VERSION)

    def test_corruption_and_drift(self):
        transaction.transact("release")
        directory, entry = transaction.recovery()
        (directory / entry["file"]).write_text("tampered")
        with self.assertRaises(ValueError):
            transaction.transact()
        self.binary.write_text("1.13.0-1")
        self.assertIsNone(transaction.recovery())


class Launcher(unittest.TestCase):
    def test_numeric_version_order(self):
        self.assertTrue(launcher.needs_update(None, "0.9.0-2"))
        self.assertTrue(launcher.needs_update("0:0.9.0-2", "0:0.9.0-10"))
        self.assertFalse(launcher.needs_update("0.9.0-10", "0.9.0-2"))

    def test_install_launcher_only(self):
        for profile, command in [
            ("arch", "pacman"),
            ("fedora", "dnf"),
            ("popos", "apt-get"),
        ]:
            native = Mock()
            native.command.return_value = ["pacman", "-U", "package"]
            native.metadata.return_value = [launcher.NAME, "0.9.0-3"]
            native.version.side_effect = ["0.9.0-2", "0.9.0-2", "0.9.0-3", "0.9.0-3"]
            item = dict(
                BUILD,
                profile=profile,
                manager={"version": "0.9.0-3", "sha256": "verified"},
            )
            with (
                patch.object(launcher, "detect", return_value=(profile, "rolling")),
                patch.object(launcher, "adapter", return_value=native),
                patch.object(
                    catalog,
                    "releases",
                    return_value=[({"tag": "cg-3-1", "builds": [item]}, True)],
                ),
                patch.object(catalog, "download", return_value="package") as download,
                patch.object(launcher, "digest", return_value="verified"),
                patch("builtins.input", return_value="s"),
                patch.object(sp, "run") as run,
            ):
                launcher.install()
                launcher.install()
                download.assert_called_once()
                self.assertTrue(download.call_args.args[2])
                run.assert_called_once()
                self.assertEqual(run.call_args.args[0][:2], ["sudo", command])
                self.assertTrue(
                    all(
                        call.args == (launcher.NAME,)
                        for call in native.version.call_args_list
                    )
                )


class Activation(unittest.TestCase):
    def test_gate_and_persistent_limit(self):
        state = copy.deepcopy(STATE)
        token = "cg-12-2/0"
        builds = [
            (token, dict(BUILD, binary_sha256="new"), True),
            ("cg-12-1/0", dict(BUILD, binary_sha256="old"), False),
        ]
        with (
            tempfile.TemporaryDirectory() as temp,
            patch.object(activation, "DATA", Path(temp)),
            patch.object(activation, "digest", return_value="old") as digest,
            patch.object(activation, "running", return_value=True) as running,
        ):
            self.assertEqual(activation.resolve(state, builds), "install")
            state["versions"]["cosmic-comp"] = TARGET
            for n in range(activation.MAX_SNOOZES, 0, -1):
                self.assertEqual(activation.resolve(state, builds), f"update:{n}")
                activation.remaining(token, True)
            self.assertEqual(activation.resolve(state, builds), "update:0")
            with self.assertRaises(ValueError):
                activation.remaining(token, True)
            self.assertEqual(activation.remaining("cg-13-1/0"), activation.MAX_SNOOZES)
            digest.return_value = "new"
            running.return_value = False
            self.assertEqual(activation.resolve(state, builds), "relogin")
            running.return_value = True
            self.assertEqual(activation.resolve(state, builds), "ready")

    def test_newest_attempt_first(self):
        records = [({"tag": f"cg-12-{n}", "builds": [BUILD]}, True) for n in (2, 10)]
        self.assertEqual(next(catalog.choices(records, STATE))[0], "cg-12-10/0")


if __name__ == "__main__":
    unittest.main()
