#!/usr/bin/env python3
"""Check owned overlay bindings without a VM, process observation, or image tools."""

import copy
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

sys.dont_write_bytecode = True
import vm_controller as vm


class OverlayChecks(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="atlas-overlay-guards-")
        self.addCleanup(temporary.cleanup)
        self.work = Path(temporary.name).resolve()
        self.state = self.work / "state"
        self.state.mkdir(mode=0o700)
        (self.state / "image").mkdir()
        self.base = self.state / "image" / vm.IMAGE_NAME
        self.base.write_bytes(b"independent approved cloud image fixture")
        self.directory = self.work / "owned-storage"
        self.directory.mkdir(mode=0o700)
        self.overlay = self.directory / "guest.qcow2"
        self.overlay.write_bytes(b"independent disposable OS fixture")
        self.fixture = {"purpose": vm.PURPOSE, "state": str(self.state),
                        "uuid": "d65c9017-548d-4146-bc96-1d1232e24dbe",
                        "host_boot_id": Path("/proc/sys/kernel/random/boot_id").read_text().strip(),
                        "image_sha256": hashlib.sha256(self.base.read_bytes()).hexdigest(),
                        "provisioned": True, "retained_seed": "unchanged", "retained_share": "unchanged"}
        vm.save(self.state / "fixture.json", self.fixture)
        self.pin = patch.object(vm, "IMAGE_PIN", self.fixture["image_sha256"])
        self.pin.start()
        self.addCleanup(self.pin.stop)
        self.images = []
        self.info = {"filename": str(self.overlay), "format": "qcow2",
                     "full-backing-filename": str(self.base), "backing-filename-format": "qcow2"}

        def metadata(argv, **kwargs):
            self.assertEqual([str(item) for item in argv],
                             ["qemu-img", "info", "-f", "qcow2", "--output=json", self.info["filename"]])
            self.images.append(argv)
            return SimpleNamespace(stdout=json.dumps(self.info))

        command = patch.object(vm, "run", side_effect=metadata)
        command.start()
        self.addCleanup(command.stop)

    def bind(self, path=None, directory=None):
        return vm.bind_overlay(self.state, path or self.overlay, directory or self.directory)

    def refused_without_write(self, operation, errors=(ValueError, OSError)):
        before = (self.state / "fixture.json").read_bytes()
        with self.assertRaises(errors):
            operation()
        self.assertEqual((self.state / "fixture.json").read_bytes(), before)

    def test_binding_preserves_fixture_and_all_consumers_use_recorded_path(self):
        manifest = self.bind()
        expected = {**self.fixture, "provisioned": False, "overlay": manifest["overlay"]}
        self.assertEqual(manifest, expected)
        self.assertEqual(json.loads((self.state / "fixture.json").read_text()), expected)
        self.assertEqual(manifest["overlay"]["path"], str(self.overlay))
        self.assertEqual(manifest["overlay"]["directory"], str(self.directory))
        self.assertEqual(vm.stopped_overlay(self.state), self.overlay)
        self.overlay.write_bytes(b"ordinary guest writes change size and contents without rebinding")
        self.assertEqual(vm.overlay_path(self.state, manifest), self.overlay)
        manifest.update(network="restricted", ssh_port=22001, vnc_port=5901, qmp_port=22002)
        with patch.object(vm.shutil, "which", return_value="/usr/bin/qemu-system-x86_64"):
            argv = vm.qemu_argv(self.state, manifest)
            self.assertIn(f"file={self.overlay},if=virtio,format=qcow2,cache=unsafe", argv)
            self.assertIn(f"file={self.state / 'seed.iso'},if=virtio,format=raw,readonly=on", argv)
            self.assertIn(f"local,id=shared,path={self.state / 'shared'},security_model=mapped-xattr", argv)
            self.assertIn(f"local,id=runtime,path={vm.RUNTIME.resolve()},security_model=none,readonly=on", argv)
            self.assertIn("user,id=net0,restrict=on,hostfwd=tcp:127.0.0.1:22001-:22", argv)
            process = {"pid": 12345, "start_ticks": "987654321", "exe": "/usr/bin/qemu-system-x86_64", "argv": argv}
            manifest["process"] = process
            vm.save(self.state / "vm.json", manifest)
            with patch.object(vm, "identity", return_value=process), patch.object(vm, "qmp", return_value={"UUID": manifest["uuid"]}):
                self.assertEqual(vm.owned_vm(self.state), manifest)
                changed = copy.deepcopy(manifest)
                changed["process"]["argv"][argv.index("-drive") + 1] = "file=/foreign.qcow2,if=virtio,format=qcow2,cache=unsafe"
                vm.save(self.state / "vm.json", changed)
                with patch.object(vm, "identity", return_value=changed["process"]):
                    with self.assertRaises(ValueError):
                        vm.owned_vm(self.state)
                changed = copy.deepcopy(manifest)
                changed["overlay"]["directory"] = str(self.work)
                vm.save(self.state / "vm.json", changed)
                with self.assertRaises(ValueError):
                    vm.owned_vm(self.state)

    def test_legacy_fixture_keeps_fixed_overlay_path(self):
        legacy = self.state / "guest.qcow2"
        legacy.write_bytes(b"existing fixed disposable overlay")
        self.info["filename"] = str(legacy)
        self.assertEqual(vm.stopped_overlay(self.state), legacy)
        self.assertNotIn("overlay", json.loads((self.state / "fixture.json").read_text()))

    def test_foreign_alias_special_and_shared_paths_are_refused_before_image_read(self):
        foreign = self.work / "foreign.qcow2"
        foreign.write_bytes(b"foreign file")
        link = self.directory / "alias.qcow2"
        link.symlink_to(self.overlay)
        directory_link = self.work / "directory-alias"
        directory_link.symlink_to(self.directory)
        fifo = self.directory / "special.qcow2"
        os.mkfifo(fifo)
        for path, directory in ((foreign, self.directory), (link, self.directory),
                                (self.overlay, directory_link), (fifo, self.directory),
                                (self.directory / ".." / self.directory.name / self.overlay.name, self.directory)):
            with self.subTest(path=path, directory=directory):
                self.refused_without_write(lambda: self.bind(path, directory))
        self.directory.chmod(0o755)
        self.refused_without_write(self.bind)
        self.directory.chmod(0o700)
        with patch.object(vm.os, "geteuid", return_value=os.geteuid() + 1):
            self.refused_without_write(self.bind)
        self.assertEqual(self.images, [])

    def test_live_and_dangling_ownership_records_block_binding_and_start(self):
        for name in ("vm.json", "qemu.pid"):
            record = self.state / name
            for dangling in (False, True):
                if dangling:
                    record.symlink_to(self.state / "missing-owner")
                else:
                    record.write_text("existing ownership")
                self.refused_without_write(self.bind)
                self.refused_without_write(lambda: vm.start(self.state, provision=True))
                record.unlink()
        self.assertEqual(self.images, [])

    def test_wrong_backing_external_data_and_lock_failures_preserve_fixture(self):
        for change in ({"full-backing-filename": "/foreign/base.qcow2"},
                       {"backing-filename-format": "raw"}, {"format": "raw"},
                       {"format-specific": {"data": {"data-file": "/foreign/data.raw"}}}):
            original = self.info.copy()
            self.info.update(change)
            self.refused_without_write(self.bind)
            self.info = original
        with patch.object(vm, "run", side_effect=subprocess.CalledProcessError(1, ["qemu-img"], stderr="image is locked")):
            self.refused_without_write(self.bind, errors=(subprocess.CalledProcessError,))
        self.base.write_bytes(b"unapproved cloud image")
        self.refused_without_write(self.bind)

    def test_replaced_overlay_and_backing_fail_recorded_identity(self):
        manifest = self.bind()
        for path in (self.overlay, self.base):
            retained = path.with_suffix(".retained")
            path.rename(retained)
            path.write_bytes(retained.read_bytes())
            with self.assertRaises(ValueError):
                vm.overlay_path(self.state, manifest)
            path.unlink()
            retained.rename(path)

    def test_cli_requires_explicit_flags_and_refuses_foreign_state(self):
        cases = [(["--help"], 0, "bind-overlay"),
                 (["bind-overlay"], 2, "requires --overlay and --overlay-dir"),
                 (["start", "--overlay", str(self.overlay)], 2, "require bind-overlay"),
                 (["bind-overlay", "--state", str(self.state), "--overlay", str(self.overlay),
                   "--overlay-dir", str(self.directory)], 1, "explicitly owned controller-vm directory")]
        for arguments, code, expected in cases:
            completed = subprocess.run([sys.executable, "-B", str(Path(vm.__file__)), *arguments],
                                       capture_output=True, text=True, timeout=10)
            self.assertEqual(completed.returncode, code, completed.stderr)
            self.assertIn(expected, completed.stdout + completed.stderr)
        self.assertEqual(json.loads((self.state / "fixture.json").read_text()), self.fixture)


if __name__ == "__main__":
    unittest.main()
