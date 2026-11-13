#!/usr/bin/env python3
"""Check owned overlay bindings without a VM, process observation, or image tools."""

import copy
from contextlib import contextmanager, ExitStack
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
        self.overlay.chmod(0o600)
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

    @contextmanager
    def simulated_vm(self, on_launch=None, on_guest=None):
        runtime = self.work / "runtime"
        runtime.mkdir(exist_ok=True)
        jar = runtime / "projectzomboid.jar"
        jar.write_bytes(b"independent approved runtime fixture")
        simulation = SimpleNamespace(launches=[], qmp=[], guest=[], process={}, alive=False)

        def command(argv, **kwargs):
            argv = [str(item) for item in argv]
            if argv[:2] == ["qemu-img", "info"]:
                return SimpleNamespace(stdout=json.dumps(self.info))
            self.assertEqual(argv[0], "/usr/bin/qemu-system-x86_64")
            simulation.launches.append(argv)
            simulation.process.update(pid=700001, start_ticks="734145", exe=argv[0], argv=argv)
            simulation.alive = True
            if on_launch:
                on_launch(simulation)
            (self.state / "qemu.pid").write_text("700001")
            return SimpleNamespace(stdout="")

        def identity(pid):
            self.assertEqual(pid, 700001)
            if not simulation.alive:
                raise ProcessLookupError(pid)
            return copy.deepcopy(simulation.process)

        def qmp(manifest, operation):
            simulation.qmp.append(operation)
            if operation == "quit":
                simulation.alive = False
                return None
            self.assertEqual(operation, "query-uuid")
            return {"UUID": self.fixture["uuid"]}

        def guest(state, manifest, argv, **kwargs):
            simulation.guest.append(argv)
            if on_guest:
                on_guest(simulation)
            report = {"guest": {key: self.fixture[key] for key in ("uuid", "host_boot_id")},
                      "mounts": {"filesystems": [
                          {"target": "/mnt/runtime", "source": "runtime", "fstype": "9p", "options": "ro"},
                          {"target": "/mnt/shared", "source": "shared", "fstype": "9p", "options": "rw"}]},
                      "uinput_available": True}
            return SimpleNamespace(stdout=json.dumps(report), returncode=0, stderr="")

        with ExitStack() as stack:
            for name, value in (("RUNTIME", runtime), ("JAR_PIN", hashlib.sha256(jar.read_bytes()).hexdigest()),
                                ("run", command), ("identity", identity), ("qmp", qmp),
                                ("guest_run", guest), ("host_inputs", lambda: {}),
                                ("free_ports", lambda: [22001, 5901, 22002]),
                                ("loopback_listeners", lambda manifest: [22001, 5901, 22002])):
                stack.enter_context(patch.object(vm, name, value))
            stack.enter_context(patch.object(vm.shutil, "which", return_value="/usr/bin/qemu-system-x86_64"))
            yield simulation

    def provisioned_binding(self):
        manifest = self.bind()
        manifest["provisioned"] = True
        vm.save(self.state / "fixture.json", manifest)
        return manifest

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
        legacy.chmod(0o600)
        self.info["filename"] = str(legacy)
        self.assertEqual(vm.stopped_overlay(self.state), legacy)
        self.assertNotIn("overlay", json.loads((self.state / "fixture.json").read_text()))

    def test_malformed_explicit_bindings_never_select_a_legacy_disk_or_mutate(self):
        manifest = self.bind()
        legacy = self.state / "guest.qcow2"
        legacy.write_bytes(b"leftover legacy disk must not be selected")
        legacy.chmod(0o600)
        binding = manifest["overlay"]
        invalid = [None, False, 0, [], "legacy", {}, {**binding, "inode": True},
                   {**binding, "device": -1}, {**binding, "path": None},
                   {key: value for key, value in binding.items() if key != "backing_inode"},
                   {**binding, "unexpected": "field"}]
        image_reads = len(self.images)
        process = {"pid": 700001, "start_ticks": "734145", "exe": "/usr/bin/qemu-system-x86_64", "argv": []}
        for value in invalid:
            with self.subTest(binding=value):
                malformed = {**manifest, "overlay": value, "process": process, "network": "restricted",
                             "ssh_port": 22001, "vnc_port": 5901, "qmp_port": 22002}
                vm.save(self.state / "fixture.json", malformed)
                for operation in (lambda: vm.fixture_manifest(self.state),
                                  lambda: vm.overlay_path(self.state, malformed),
                                  lambda: vm.stopped_overlay(self.state),
                                  lambda: vm.qemu_argv(self.state, malformed),
                                  lambda: vm.start(self.state), self.bind):
                    self.refused_without_write(operation, errors=(ValueError,))
                vm.save(self.state / "vm.json", malformed)
                with patch.object(vm, "identity", return_value=process), patch.object(vm, "qmp") as qmp:
                    self.refused_without_write(lambda: vm.owned_vm(self.state), errors=(ValueError,))
                    self.refused_without_write(lambda: vm.stop(self.state), errors=(ValueError,))
                    qmp.assert_not_called()
                (self.state / "vm.json").unlink()
        self.assertEqual(len(self.images), image_reads)

    def test_private_modes_hard_links_and_public_base_policy(self):
        for mode in (0o400, 0o440, 0o644, 0o660, 0o700, 0o4600):
            with self.subTest(overlay_mode=oct(mode)):
                self.overlay.chmod(mode)
                self.refused_without_write(self.bind)
        self.overlay.chmod(0o600)
        for mode in (0o500, 0o600, 0o750, 0o2700):
            with self.subTest(directory_mode=oct(mode)):
                self.directory.chmod(mode)
                self.refused_without_write(self.bind)
        self.directory.chmod(0o700)
        linked = self.directory / "hard-link.qcow2"
        linked.hardlink_to(self.overlay)
        self.refused_without_write(self.bind)
        linked.unlink()
        self.assertEqual(self.images, [])
        for mode in (0o400, 0o600, 0o644):
            self.base.chmod(mode)
            self.assertEqual(self.bind()["overlay"]["path"], str(self.overlay))
        self.base.chmod(0o666)
        self.refused_without_write(self.bind)

    def test_legacy_overlay_requires_the_same_private_modes(self):
        legacy = self.state / "guest.qcow2"
        legacy.write_bytes(b"existing legacy fixture")
        legacy.chmod(0o644)
        self.info["filename"] = str(legacy)
        self.refused_without_write(lambda: vm.stopped_overlay(self.state))
        legacy.chmod(0o600)
        self.state.chmod(0o750)
        self.refused_without_write(lambda: vm.stopped_overlay(self.state))
        self.state.chmod(0o700)
        self.assertEqual(vm.stopped_overlay(self.state), legacy)

    def test_start_excludes_competing_public_and_cli_mutations_before_publication(self):
        manifest = self.provisioned_binding()
        other = self.directory / "other.qcow2"
        other.write_bytes(b"other private disk")
        other.chmod(0o600)
        script = '''
import json
from pathlib import Path
import sys
import vm_controller as vm
state, overlay, directory = map(Path, sys.argv[1:])
vm.DEFAULT_STATE = state
def forbidden_read(*args):
    raise AssertionError("fixture was read before contention refusal")
vm.fixture_manifest = forbidden_read
operations = [lambda: vm.bind_overlay(state, overlay, directory), lambda: vm.start(state),
              lambda: vm.stop(state), lambda: vm.prepare(state), lambda: vm.doctor(state),
              lambda: vm.copy_helpers(state)]
denied = 0
for operation in operations:
    try:
        operation()
    except ValueError as failure:
        assert str(failure) == "another fixture operation is active", str(failure)
        denied += 1
    else:
        raise AssertionError("competing public mutation was admitted")
for operation in ("prepare", "bind-overlay", "start", "stop", "sync", "doctor", "exec", "dummy", "input"):
    sys.argv = ["vm_controller.py", operation, "--state", str(state)]
    if operation == "bind-overlay":
        sys.argv += ["--overlay", str(overlay), "--overlay-dir", str(directory)]
    try:
        vm.main()
    except ValueError as failure:
        assert str(failure) == "another fixture operation is active", str(failure)
        denied += 1
    else:
        raise AssertionError("competing CLI operation was admitted")
print(json.dumps({"denied": denied}))
'''
        receipts = []

        def competing(simulation):
            completed = subprocess.run([sys.executable, "-B", "-c", script, str(self.state), str(other),
                                        str(self.directory)], cwd=Path(vm.__file__).parent,
                                       stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=10)
            self.assertEqual(completed.returncode, 0, completed.stdout + completed.stderr)
            receipts.append(json.loads(completed.stdout))
            self.assertFalse((self.state / "vm.json").exists())
            self.assertFalse((self.state / "qemu.pid").exists())

        with self.simulated_vm(on_launch=competing) as simulation:
            self.assertEqual(vm.start(self.state)["network"], "restricted")
            self.assertEqual(receipts, [{"denied": 15}])
            self.assertEqual(len(simulation.launches), 1)
            self.assertTrue(simulation.alive)
            self.assertEqual(vm.owned_vm(self.state)["overlay"], manifest["overlay"])
            self.assertEqual(vm.fixture_manifest(self.state)["overlay"], manifest["overlay"])
            with self.assertRaises(ValueError):
                vm.stopped_overlay(self.state)
            self.assertEqual(simulation.qmp.count("quit"), 0)
            vm.stop(self.state)
            self.assertFalse(simulation.alive)
            self.assertEqual(simulation.qmp.count("quit"), 1)
            self.assertEqual(vm.stopped_overlay(self.state), self.overlay)

    def test_binding_excludes_start_until_its_fixture_is_published(self):
        refusals = []

        def metadata(argv, **kwargs):
            with self.assertRaisesRegex(ValueError, "another fixture operation is active"):
                vm.start(self.state)
            refusals.append(True)
            return SimpleNamespace(stdout=json.dumps(self.info))

        with patch.object(vm, "run", side_effect=metadata):
            manifest = self.bind()
        self.assertEqual(refusals, [True])
        self.assertEqual(vm.fixture_manifest(self.state), manifest)
        self.assertEqual(vm.stopped_overlay(self.state), self.overlay)
        self.assertFalse((self.state / "vm.json").exists())
        self.assertFalse((self.state / "qemu.pid").exists())

    def test_provisioning_stops_without_recursive_admission_and_restarts_same_disk(self):
        manifest = self.bind()
        with self.simulated_vm() as simulation:
            self.assertEqual(vm.start(self.state, provision=True),
                             {"provisioned": True, "running": False, "next": "start without --provision"})
            self.assertFalse(simulation.alive)
            self.assertEqual(vm.fixture_manifest(self.state), {**manifest, "provisioned": True})
            self.assertEqual(vm.stopped_overlay(self.state), self.overlay)
            self.assertIn(["cloud-init", "status", "--wait"], simulation.guest)
            self.assertEqual(vm.start(self.state)["network"], "restricted")
            self.assertEqual(vm.owned_vm(self.state)["overlay"], manifest["overlay"])
            vm.stop(self.state)
            self.assertEqual(simulation.qmp.count("quit"), 2)
            self.assertEqual(len(simulation.launches), 2)
            for argv in simulation.launches:
                self.assertIn(f"file={self.overlay},if=virtio,format=qcow2,cache=unsafe", argv)
            self.assertFalse((self.state / "vm.json").exists())
            self.assertFalse((self.state / "qemu.pid").exists())

    def test_start_publication_failure_and_cancellation_quit_the_validated_launch(self):
        manifest = self.provisioned_binding()
        save = vm.save

        def publication_failure(path, value):
            if path == self.state / "vm.json":
                raise OSError("independent ownership publication failure")
            return save(path, value)

        with self.simulated_vm() as simulation, patch.object(vm, "save", side_effect=publication_failure):
            with self.assertRaisesRegex(OSError, "independent ownership publication failure"):
                vm.start(self.state)
            self.assertEqual(simulation.qmp, ["query-uuid", "quit"])
            self.assertFalse(simulation.alive)
            self.assertFalse((self.state / "vm.json").exists())
            self.assertFalse((self.state / "qemu.pid").exists())
        self.assertEqual(vm.fixture_manifest(self.state), manifest)

        def cancellation(simulation):
            raise KeyboardInterrupt("independent launch cancellation")

        with self.simulated_vm(on_guest=cancellation) as simulation:
            with self.assertRaises(KeyboardInterrupt):
                vm.start(self.state)
            self.assertEqual(simulation.qmp.count("quit"), 1)
            self.assertFalse(simulation.alive)
            self.assertFalse((self.state / "vm.json").exists())
            self.assertFalse((self.state / "qemu.pid").exists())
        self.assertEqual(vm.stopped_overlay(self.state), self.overlay)

    def test_failed_launch_cleanup_preserves_process_and_binding_guards(self):
        self.provisioned_binding()

        def changed_process(simulation):
            simulation.process["argv"] = ["/foreign/process"]

        with self.simulated_vm(on_launch=changed_process) as simulation:
            with self.assertRaisesRegex(ValueError, "QEMU arguments differ"):
                vm.start(self.state)
            self.assertTrue(simulation.alive)
            self.assertEqual(simulation.qmp, [])
            self.assertTrue((self.state / "vm.json").exists())
            self.assertTrue((self.state / "qemu.pid").exists())
            with self.assertRaises(ValueError):
                vm.stop(self.state)
            self.assertEqual(simulation.qmp, [])

    def test_stop_refuses_a_changed_fixture_binding_until_the_owned_binding_is_restored(self):
        manifest = self.provisioned_binding()
        other = self.directory / "other.qcow2"
        other.write_bytes(b"different private disk")
        other.chmod(0o600)
        metadata = other.stat()
        changed = copy.deepcopy(manifest)
        changed["overlay"].update(path=str(other), device=metadata.st_dev, inode=metadata.st_ino)
        with self.simulated_vm() as simulation:
            vm.start(self.state)
            vm.save(self.state / "fixture.json", changed)
            for operation in (lambda: vm.owned_vm(self.state), lambda: vm.stop(self.state)):
                with self.assertRaisesRegex(ValueError, "VM overlay binding differs"):
                    operation()
            self.assertTrue(simulation.alive)
            self.assertEqual(simulation.qmp.count("quit"), 0)
            self.assertTrue((self.state / "vm.json").exists())
            vm.save(self.state / "fixture.json", manifest)
            vm.stop(self.state)
            self.assertFalse(simulation.alive)
            self.assertEqual(simulation.qmp.count("quit"), 1)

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
                                       stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=10)
            self.assertEqual(completed.returncode, code, completed.stderr)
            self.assertIn(expected, completed.stdout + completed.stderr)
        self.assertEqual(json.loads((self.state / "fixture.json").read_text()), self.fixture)


if __name__ == "__main__":
    unittest.main()
