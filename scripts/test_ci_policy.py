#!/usr/bin/env python3
"""Regression checks for the fail-closed dependency/secret policy boundary."""
import contextlib
import datetime
import importlib.util
import io
import json
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch


def load(name):
    spec = importlib.util.spec_from_file_location(name, Path(__file__).with_name(name + ".py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


audit = load("ci-audit")
security = load("ci-security")
scan = load("ci-image-scan")


class PolicyTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        (self.root / "ci").mkdir()
        self.exception = dict(id="RUSTSEC-2023-0071", package="rsa", owner="maintainer",
                              expires="2099-01-01", impact="timing", mitigation="verification only",
                              evidence="review.md")

    def check_audit(self, findings=(), code=1, exception=None, raw=None):
        (self.root / "ci/security-exceptions.json").write_text(json.dumps([exception or self.exception]))
        report = json.dumps({"vulnerabilities": {"list": [
            {"advisory": {"id": identifier}, "package": {"name": package}}
            for identifier, package in findings]}, "warnings": {}}) if raw is None else raw
        with patch.object(audit, "ROOT", self.root), patch.object(audit.subprocess, "run",
                return_value=subprocess.CompletedProcess([], code, report, "")), contextlib.redirect_stdout(io.StringIO()):
            audit.main()

    def test_exact_reviewed_exception_passes(self):
        self.check_audit([("RUSTSEC-2023-0071", "rsa")])

    def test_new_advisory_blocks_even_with_allowed_one(self):
        with self.assertRaises(SystemExit):
            self.check_audit([("RUSTSEC-2023-0071", "rsa"), ("RUSTSEC-2099-0001", "tls")])

    def test_exception_does_not_cover_another_package(self):
        with self.assertRaises(SystemExit):
            self.check_audit([("RUSTSEC-2023-0071", "other")])

    def test_expiry_blocks_even_without_findings(self):
        expired = dict(self.exception, expires=datetime.date.today().isoformat())
        with self.assertRaises(SystemExit):
            self.check_audit(code=0, exception=expired)

    def test_scanner_failure_cannot_become_clean_scan(self):
        for code, raw in [(1, ""), (2, "{}"), (1, None)]:
            with self.subTest(code=code, raw=raw), self.assertRaises(SystemExit):
                self.check_audit(code=code, raw=raw)

    def test_clean_scan_passes(self):
        self.check_audit(code=0)

    def test_changed_fixture_is_rejected_before_any_scan(self):
        fixture = self.root / security.FIXTURE
        fixture.parent.mkdir(parents=True)
        fixture.write_text("replacement-key")
        with patch.object(security, "ROOT", self.root), patch.object(security.subprocess, "run") as scan:
            with self.assertRaises(SystemExit):
                security.main()
            scan.assert_not_called()


class ImageScanTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        (self.root / "ci").mkdir()
        self.exception = dict(id="CVE-2023-45853", packages=["zlib1g"], owner="maintainer",
                              expires="2099-01-01", impact="minizip", mitigation="not built",
                              evidence="scan")

    @staticmethod
    def report(findings=(), os_family="debian", os_result=True):
        vulnerabilities = [dict(VulnerabilityID=identifier, PkgName=package, InstalledVersion="1",
                                Severity="HIGH", **({"FixedVersion": fixed} if fixed else {}))
                           for identifier, package, fixed in findings]
        result = dict(Target="image (debian 12.15)", Class="os-pkgs" if os_result else "lang-pkgs",
                      Type="debian", **({"Vulnerabilities": vulnerabilities} if vulnerabilities else {}))
        return json.dumps(dict(SchemaVersion=2, Metadata=dict(OS=dict(Family=os_family, Name="12.15")),
                               Results=[result]))

    def check_scan(self, findings=(), code=0, exception=None, raw=None, output=None):
        (self.root / "ci/container-exceptions.json").write_text(json.dumps([exception or self.exception]))
        stdout = self.report(findings) if raw is None else raw
        with patch.object(scan, "ROOT", self.root), patch.object(scan.subprocess, "run",
                return_value=subprocess.CompletedProcess([], code, stdout, "")) as trivy, \
                contextlib.redirect_stdout(output or io.StringIO()):
            scan.main(["sha256:" + "0" * 64])
        return trivy

    def test_exact_reviewed_unfixed_exception_passes(self):
        self.check_scan([("CVE-2023-45853", "zlib1g", "")])

    def test_new_finding_blocks_even_with_allowed_one(self):
        with self.assertRaises(SystemExit):
            self.check_scan([("CVE-2023-45853", "zlib1g", ""), ("CVE-2099-0001", "libssl3", "")])

    def test_exception_does_not_cover_another_package(self):
        with self.assertRaises(SystemExit):
            self.check_scan([("CVE-2023-45853", "libssl3", "")])

    def test_fixed_version_blocks_even_with_exception(self):
        with self.assertRaises(SystemExit):
            self.check_scan([("CVE-2023-45853", "zlib1g", "1:1.2.13.dfsg-1+deb12u2")])

    def test_expiry_blocks_before_any_scan(self):
        expired = dict(self.exception, expires=datetime.date.today().isoformat())
        with patch.object(scan, "ROOT", self.root), patch.object(scan.subprocess, "run") as trivy:
            (self.root / "ci/container-exceptions.json").write_text(json.dumps([expired]))
            with self.assertRaises(SystemExit):
                scan.main(["image"])
            trivy.assert_not_called()

    def test_incomplete_exception_blocks(self):
        for change in (dict(owner=""), dict(packages=[]), dict(packages="zlib1g"), dict(packages=[""])):
            with self.subTest(change=change), self.assertRaises(SystemExit):
                self.check_scan(exception=dict(self.exception, **change))

    def test_scanner_failure_cannot_become_clean_scan(self):
        no_os = json.dumps(dict(SchemaVersion=2, Metadata=dict(OS=dict(Family="debian")), Results=[]))
        cases = [(1, self.report()), (0, ""), (0, "{}"), (0, no_os),
                 (0, self.report(os_family="")), (0, self.report(os_result=False))]
        for code, raw in cases:
            with self.subTest(code=code, raw=raw), self.assertRaises(SystemExit):
                self.check_scan(code=code, raw=raw)

    def test_clean_scan_passes_and_reports_unused_exception(self):
        output = io.StringIO()
        trivy = self.check_scan(output=output)
        self.assertIn("UNUSED: CVE-2023-45853 zlib1g", output.getvalue())
        command = trivy.call_args.args[0]
        self.assertEqual(command[:2], ["trivy", "image"])
        self.assertEqual(command[command.index("--ignorefile") + 1], "/dev/null")
        self.assertEqual(command[-1], "sha256:" + "0" * 64)

    def test_committed_exceptions_are_complete_and_unexpired(self):
        scan.load_exceptions(datetime.datetime.now(datetime.timezone.utc).date())


if __name__ == "__main__":
    unittest.main()
