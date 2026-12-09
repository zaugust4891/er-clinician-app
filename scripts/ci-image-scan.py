#!/usr/bin/env python3
"""Trivy image policy: every HIGH/CRITICAL finding blocks unless an exact, unexpired, reviewed
exception in ci/container-exceptions.json covers it. Exceptions cover only unfixed findings: when a
fixed version exists, the runtime stage's package upgrade should have installed it, so it blocks."""
import datetime
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
FIELDS = ("id", "packages", "owner", "expires", "impact", "mitigation", "evidence")
TRIVY = ["trivy", "image", "--config", "/dev/null", "--ignorefile", "/dev/null", "--scanners", "vuln",
         "--severity", "HIGH,CRITICAL", "--format", "json", "--timeout", "15m"]


def load_exceptions(today):
    allowed = set()
    for exception in json.loads((ROOT / "ci/container-exceptions.json").read_text()):
        for key in FIELDS:
            if not exception.get(key):
                raise SystemExit(f"Incomplete container exception: {key}")
        packages = exception["packages"]
        if not isinstance(packages, list) or not all(isinstance(p, str) and p for p in packages):
            raise SystemExit(f"Container exception needs a list of package names: {exception['id']}")
        # Expiry fails the gate even when the exception is no longer used.
        if datetime.date.fromisoformat(exception["expires"]) <= today:
            raise SystemExit(f"Expired container exception: {exception['id']}")
        allowed.update((exception["id"], package) for package in packages)
    return allowed


def findings(stdout):
    """Every finding in a valid report. A report without an OS-package result is a failed scan."""
    try:
        report = json.loads(stdout)
        if report["SchemaVersion"] != 2 or not report["Metadata"]["OS"]["Family"]:
            raise ValueError
        results = report["Results"]
        if not any(result["Class"] == "os-pkgs" for result in results):
            raise ValueError
        return [(finding["VulnerabilityID"], finding["PkgName"], finding.get("InstalledVersion", "?"),
                 finding.get("Severity", "?"), finding.get("FixedVersion") or "")
                for result in results for finding in result.get("Vulnerabilities") or []]
    except (ValueError, KeyError, TypeError):
        raise SystemExit("Trivy returned no valid report (database/network/tool failure)") from None


def main(argv=None):
    args = sys.argv[1:] if argv is None else argv
    if len(args) != 1:
        raise SystemExit("usage: ci-image-scan.py IMAGE")
    allowed = load_exceptions(datetime.datetime.now(datetime.timezone.utc).date())
    result = subprocess.run(TRIVY + [args[0]], cwd=ROOT, stdout=subprocess.PIPE, text=True)
    if result.returncode != 0:
        raise SystemExit("Trivy could not complete (database/network/tool failure)")
    used, blocked = set(), []
    for advisory, package, version, severity, fixed in findings(result.stdout):
        identity = (advisory, package)
        if identity in allowed and not fixed:
            used.add(identity)
            print(f"EXCEPTION: {advisory} {package} {version} {severity}")
        else:
            blocked.append(identity)
            print(f"BLOCK: {advisory} {package} {version} {severity}" + (f" (fixed in {fixed})" if fixed else ""))
    for advisory, package in sorted(allowed - used):
        print(f"UNUSED: {advisory} {package} (remove it once the image no longer reports it)")
    if blocked:
        raise SystemExit("Image scan failed")
    print("Image scan policy passed")


if __name__ == "__main__":
    main()
