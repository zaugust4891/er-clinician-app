#!/usr/bin/env python3
"""Packaging failure tests and an optimized, generated foreign-language smoke test.

Python/host FFI evidence supplements, never replaces, the iOS Swift smoke tests.
"""
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.dont_write_bytecode = True
import apple_bridge as bridge


class PackagingTests(unittest.TestCase):
    def test_failed_publish_preserves_previous_artifact_set(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            old, staged = root / "Artifacts", root / "staged"
            old.mkdir()
            (old / "manifest").write_text("previous complete artifact")
            staged.mkdir()
            original_rename = Path.rename

            def fail_staged(path, destination):
                if path == staged:
                    raise OSError("synthetic publish failure")
                return original_rename(path, destination)

            with patch.object(Path, "rename", fail_staged), self.assertRaises(OSError):
                bridge.publish_directory(staged, old)
            self.assertEqual((old / "manifest").read_text(), "previous complete artifact")
            self.assertFalse((root / "Artifacts.previous").exists())

    def test_source_drift_is_rejected(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            generated, package = root / "generated", root / "package"
            generated.mkdir()
            for name in bridge.GENERATED:
                (generated / name).write_text("matching generation\n")
            bridge.copy_generated(generated, package)
            bridge.check_generated(generated, package)
            (generated / "RustBridge.swift").write_text("different API\n")
            with self.assertRaises(SystemExit):
                bridge.check_generated(generated, package)

    def test_runtime_graph_rejects_provider_and_trace_features(self):
        for line in ("er-ai v0.1.0 features=[]", "aws-sdk-s3 v1.0.0 features=[]",
                     "er-pipeline v0.1.0 features=[cloud-stt]",
                     "uniffi_core v0.32.2 features=[ffi-trace]",
                     "uniffi_bindgen v0.32.2 features=[]", "native-tls v0.2.18 features=[]",
                     "er-device v0.1.0 features=[development-http]"):
            with self.subTest(line=line), patch.object(bridge, "cargo", return_value=line):
                with self.assertRaises(SystemExit):
                    bridge.dependencies()

    def test_symbol_check_skips_embedded_bitcode_only_on_apple_hosts(self):
        # Xcode's nm cannot parse bitcode from Rust's newer LLVM; GNU nm rejects the flag.
        for system, expected in (("Darwin", ["nm", "-g", "--no-llvm-bc", "lib.a"]),
                                 ("Linux", ["nm", "-g", "lib.a"])):
            with self.subTest(system=system), patch.object(bridge.platform, "system", return_value=system), \
                    patch.object(bridge, "run", return_value="") as run:
                bridge.exported_symbols("lib.a")
                self.assertEqual(list(run.call_args.args), expected)

    def test_test_only_export_is_rejected(self):
        with tempfile.TemporaryDirectory() as directory:
            generated, library = Path(directory) / "generated", Path(directory) / "lib.a"
            generated.mkdir()
            library.write_bytes(b"production bytes")
            with patch.object(bridge, "run", return_value="0000 T _uniffi_er_ffi_fn_func_panic_for_test"):
                with self.assertRaises(SystemExit):
                    bridge.assert_production(generated, [library])

    def test_test_capture_support_is_rejected(self):
        with tempfile.TemporaryDirectory() as directory:
            generated, library = Path(directory) / "generated", Path(directory) / "lib.a"
            generated.mkdir()
            library.write_bytes(b"production bytes")
            with patch.object(bridge, "run", return_value=""):
                bridge.assert_production(generated, [library])
                library.write_bytes(b"_ZN9er_device5audio13synthetic_wav17h0123456789abcdefE")
                with self.assertRaisesRegex(SystemExit, "Test capture support"):
                    bridge.assert_production(generated, [library])
                library.write_bytes(b"production bytes")
                (generated / "RustBridge.swift").write_text("func syntheticWav() {}")
                with self.assertRaisesRegex(SystemExit, "Test declarations"):
                    bridge.assert_production(generated, [library])

    def test_bridge_command_line_keeps_privacy_separate(self):
        for argv in (["privacy"], ["build", "--app", "ErNote.app"]):
            with self.subTest(argv=argv), patch.object(sys, "argv", ["apple_bridge.py", *argv]), \
                    patch("sys.stderr"), self.assertRaises(SystemExit):
                bridge.main()

    def test_profile_overrides_are_rejected(self):
        for key, value in (("RUSTFLAGS", "-C panic=abort"),
                           ("CARGO_ENCODED_RUSTFLAGS", "-C\x1fpanic=abort"),
                           ("CARGO_PROFILE_IOS_RELEASE_PANIC", "abort")):
            with self.subTest(key=key), patch.dict(os.environ, {key: value}):
                with self.assertRaises(SystemExit):
                    bridge.validate_environment()


FILE_TIMESTAMP = "NSPrivacyAccessedAPICategoryFileTimestamp"
DISK_SPACE = "NSPrivacyAccessedAPICategoryDiskSpace"
USER_DEFAULTS = "NSPrivacyAccessedAPICategoryUserDefaults"


class PrivacyAuditTests(unittest.TestCase):
    """G5: required-reason symbols in a binary against its privacy manifests."""
    NM = """lib.a(sqlite3.o):
0000000000000000 T _sqlite3_open
                 U _fstatfs
                 U _stat
lib.a(std.o):
0000000000000100 T _rust_helper
                 U _sqlite3_open
                 U _clock_gettime
                 U _lstat$INODE64
"""

    def manifest(self, directory, entries, name="PrivacyInfo.xcprivacy"):
        path = Path(directory) / name
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open("wb") as target:
            plistlib.dump({"NSPrivacyTracking": False, "NSPrivacyTrackingDomains": [],
                           "NSPrivacyCollectedDataTypes": [], "NSPrivacyAccessedAPITypes": [
                               {"NSPrivacyAccessedAPIType": category, "NSPrivacyAccessedAPITypeReasons": reasons}
                               for category, reasons in entries]}, target)
        return path

    def test_imports_leave_out_what_the_archive_defines(self):
        self.assertEqual(bridge.imported_symbols(self.NM), {"fstatfs", "stat", "clock_gettime", "lstat"})

    def test_listed_imports_map_to_every_category_that_lists_them(self):
        used = bridge.required_reason_use({"fstatfs", "stat", "clock_gettime", "getattrlist",
                                           "OBJC_CLASS_$_NSUserDefaults"})
        self.assertEqual(used, {FILE_TIMESTAMP: ["getattrlist", "stat"], DISK_SPACE: ["fstatfs", "getattrlist"],
                                USER_DEFAULTS: ["OBJC_CLASS_$_NSUserDefaults"]})

    def test_an_undeclared_category_fails(self):
        used = bridge.required_reason_use(bridge.imported_symbols(self.NM))
        with tempfile.TemporaryDirectory() as directory:
            partial = self.manifest(directory, [(FILE_TIMESTAMP, ["C617.1"])])
            with self.assertRaisesRegex(SystemExit, "DiskSpace \\(fstatfs\\)"):
                bridge.check_required_reasons(used, bridge.declared_reasons([partial]), "lib.a")
            complete = self.manifest(directory, [(FILE_TIMESTAMP, ["C617.1"]), (DISK_SPACE, ["E174.1"])])
            with patch("builtins.print"):
                bridge.check_required_reasons(used, bridge.declared_reasons([complete]), "lib.a")

    def test_unknown_categories_and_unapproved_reasons_are_rejected(self):
        for entries in ([("NSPrivacyAccessedAPICategoryDiskspace", ["E174.1"])],
                        [(DISK_SPACE, ["C617.1"])], [(DISK_SPACE, [])]):
            with self.subTest(entries=entries), tempfile.TemporaryDirectory() as directory:
                with self.assertRaises(SystemExit):
                    bridge.declared_reasons([self.manifest(directory, entries)])

    def test_committed_manifests_declare_the_reviewed_reasons(self):
        # Changing a declaration is a statement to Apple: update this with its review.
        self.assertEqual(bridge.declared_reasons([bridge.APP_MANIFEST]), {USER_DEFAULTS: {"CA92.1"}})
        self.assertEqual(bridge.declared_reasons([bridge.PACKAGE_MANIFEST]),
                         {FILE_TIMESTAMP: {"C617.1"}, DISK_SPACE: {"E174.1"}})

    def test_the_app_audit_reads_shipped_bundles_only(self):
        with tempfile.TemporaryDirectory() as directory:
            app = Path(directory) / "ErNote.app"
            for relative in ("ErNote", "Frameworks/Kit.framework/Kit", "PlugIns/ErNoteTests.xctest/ErNoteTests"):
                (app / relative).parent.mkdir(parents=True, exist_ok=True)
                (app / relative).write_bytes(b"\xcf\xfa\xed\xfe" + bytes(28))
            (app / "Info.plist").write_bytes(b"<?xml")
            self.manifest(app, [])
            self.manifest(app, [(DISK_SPACE, ["E174.1"])], "Kit_Kit.bundle/PrivacyInfo.xcprivacy")
            self.manifest(app, [(USER_DEFAULTS, ["CA92.1"])], "PlugIns/ErNoteTests.xctest/PrivacyInfo.xcprivacy")
            binaries, manifests = bridge.shipped_contents(app)
            self.assertEqual([p.relative_to(app).as_posix() for p in binaries],
                             ["ErNote", "Frameworks/Kit.framework/Kit"])
            self.assertEqual([p.relative_to(app).as_posix() for p in manifests],
                             ["Kit_Kit.bundle/PrivacyInfo.xcprivacy", "PrivacyInfo.xcprivacy"])
            nm = {app / "ErNote": "                 U _fstatfs\n", app / "Frameworks/Kit.framework/Kit": ""}
            with patch.object(bridge, "exported_symbols", side_effect=lambda path: nm[path]), \
                    patch("builtins.print"):
                bridge.audit_app(app)
                (app / "Kit_Kit.bundle/PrivacyInfo.xcprivacy").unlink()
                with self.assertRaisesRegex(SystemExit, "DiskSpace"):
                    bridge.audit_app(app)
            (app / "PrivacyInfo.xcprivacy").unlink()
            with self.assertRaisesRegex(SystemExit, "no privacy manifest"):
                bridge.audit_app(app)


def foreign_smoke():
    generator, library = bridge.build_host(panic_test=True)
    build, _ = bridge.paths(True)
    with tempfile.TemporaryDirectory(prefix="foreign-smoke-", dir=build) as directory:
        output = Path(directory)
        bridge.run(generator, "generate", "--library", library, "--language", "python",
                   "--out-dir", output, "--no-format")
        # The generated module looks for the library next to itself.
        import shutil
        shutil.copy2(library, output / library.name)
        script = '''
import er_ffi
assert er_ffi.ping() == "pong"
config = er_ffi.DeviceConfig(database_path="/synthetic/device.sqlite", account_scope="synthetic-account")
result = er_ffi.validate_config(config)
assert result.database_path == config.database_path
assert result.account_scope == config.account_scope
try:
    er_ffi.validate_config(er_ffi.DeviceConfig(database_path="ER_FFI_PRIVATE_SENTINEL", account_scope="account"))
except er_ffi.FfiError.InvalidInput as error:
    assert "ER_FFI_PRIVATE_SENTINEL" not in str(error)
else:
    raise AssertionError("invalid config accepted")
try:
    er_ffi.panic_for_test()
except er_ffi.FfiError.Internal as error:
    assert "ER_FFI_PRIVATE_SENTINEL" not in str(error)
else:
    raise AssertionError("panic did not return declared error")
assert er_ffi.ping() == "pong"
import tempfile
from pathlib import Path
with tempfile.TemporaryDirectory() as directory:
    config = er_ffi.DeviceConfig(database_path=str(Path(directory) / "device.sqlite"), account_scope="synthetic-account")
    device = er_ffi.ErDevice(config)
    shift = device.start_shift(1)
    first = device.add_patient("Synthetic complaint — 简洁", "Room 4", 2)
    second = device.add_patient("Synthetic second", "Hall 3", 3)
    device.select_patient(first, 4)
    device.set_consent(first, er_ffi.ConsentChoice.DECLINED, "synthetic-policy", 0, 5)
    device.set_mode(first, True)
    device.record_objective(first, er_ffi.ObjectiveInput.LAB(name="Synthetic potassium", value=4.2, unit="mmol/L", abnormal=False), 6)
    device.record_objective(first, er_ffi.ObjectiveInput.IMAGING(modality="XR", body_part="Chest", impression="Synthetic report", critical=False), 6)
    device.record_objective(first, er_ffi.ObjectiveInput.VITAL(kind=er_ffi.VitalKind.HEART_RATE, value=80.0, unit="bpm"), 6)
    device.record_medication(first, er_ffi.MedicationInput(name="Synthetic medication", dose="1 mg", route=None, kind=er_ffi.MedicationKindDto.HOME, frequency="daily", administered_at_ms=6), 6)
    device.record_diagnosis(first, "Synthetic diagnosis", None, True, 6)
    device.record_data_reviewed(first, "Synthetic data reviewed", 6)
    device.set_disposition(first, er_ffi.DispositionInput.DISCHARGE(instructions="Synthetic instructions", follow_up=None), 6)
    device.save_context(er_ffi.ChartContextDto(id="", patient_id=first, version=0, category=er_ffi.ChartCategory.HISTORY, text="ER_FFI_PRIVATE_SENTINEL", source="Clinician supplied", clinical_at_ms=None, entered_at_ms=7, reviewed=False), 0)
    definition = device.save_definition(er_ffi.DefinitionDto(id="", version=0, name="Synthetic template", kind=er_ffi.DefinitionKindDto.TEMPLATE, instructions="", sections=[er_ffi.SectionPreferenceDto(section="hpi", instructions="Brief prose")], archived=False, is_default=True), 0)
    assert device.note(first).hpi is None
    assert len(device.note(first).results) == 3
    assert len(device.note(first).medications) == 1
    assert len(device.note(first).diagnoses) == 1
    assert device.note(first).ros is None
    assert device.sync_status().status == "not_connected"
    assert device.sync_status().queued_events == 7
    device.close()
    device = er_ffi.ErDevice(config)
    state = device.snapshot()
    assert state.shift.id == shift
    assert [p.id for p in state.patients] == [first, second]
    assert state.patients[0].consent.status == er_ffi.ConsentChoice.DECLINED
    assert state.patients[0].recording.solo
    assert not state.patients[0].recording.hardware_available
    assert device.chart_context(first)[0].clinical_at_ms is None
    assert device.definition_versions(definition)[0].version == 1
    try:
        device.panic_device_for_test()
    except er_ffi.FfiError.Internal:
        pass
    else:
        raise AssertionError("stateful panic was not typed")
    try:
        device.snapshot()
    except er_ffi.FfiError.Internal:
        pass
    else:
        raise AssertionError("faulted handle remained available")
    device.close()
    device = er_ffi.ErDevice(config)
    assert device.snapshot().shift.id == shift
    device.close()
assert er_ffi.device_interface_version() == 6
print("Optimized generated FFI lifecycle smoke passed")
'''
        result = subprocess.run([sys.executable, "-c", script], cwd=output,
                                capture_output=True, text=True,
                                env=dict(os.environ, RUST_BACKTRACE="1"))
        if "ER_FFI_PRIVATE_SENTINEL" in result.stdout + result.stderr:
            raise SystemExit("Private panic/input sentinel leaked across the boundary")
        if result.returncode:
            # Output contains only the synthetic test; sentinels were checked above.
            print(result.stderr, file=sys.stderr)
            raise SystemExit("Optimized foreign smoke failed")
        print(result.stdout.strip())


if __name__ == "__main__":
    result = unittest.main(exit=False).result
    if not result.wasSuccessful():
        raise SystemExit(1)
    foreign_smoke()
