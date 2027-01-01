#!/usr/bin/env python3
"""Build a network-free, disposable Swift package from immutable copies of the real guide/plan code."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
MANIFEST = """// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "ImmutableGuideAndPreviewFixture", targets: [
    .target(name: "LumiereCore"),
    .target(name: "LumiereRuntime", dependencies: ["LumiereCore"]),
    .target(name: "LumiereWindows", dependencies: ["LumiereCore", "LumiereRuntime"]),
    .testTarget(name: "LumiereWindowsTests", dependencies: ["LumiereCore", "LumiereWindows", "LumiereRuntime"])
])
"""
SELECTION = {
    "Sources/LumiereRuntime": ("Training/TrainingScenario.swift", "Training/TrainingPreview.swift", "Loop/SessionLatencyWindow.swift"),
    "Sources/LumiereWindows": tuple(name + ".swift" for name in (
        "WindowsTypedPlanPreview", "WindowsExplicitActivationTicket", "WindowsTrainingAdmission",
        "WindowsReadOnlyGuide", "WindowsSnapshotReadLane", "WindowsLatencyCommand", "WindowsCompositorLatency")),
    "Tests/LumiereWindowsTests": ("WindowsTypedPlanPreviewTests.swift", "WindowsReadOnlyGuideTests.swift", "WindowsLatencyCommandTests.swift", "WindowsTypedIntentAdmissionTests.swift"),
}

def main(argv):
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--swift", default=shutil.which("swift"), help="Path to Swift 6 (QA used 6.4.4)")
    cli.add_argument("--scratch-parent", type=Path, help="Pre-existing writable parent; defaults to system temp")
    args = cli.parse_args(argv)
    if not args.swift:
        cli.error("Swift not found; supply --swift with an installed toolchain")
    with tempfile.TemporaryDirectory(prefix="lumiere-r11-plan-", dir=args.scratch_parent) as name:
        work = Path(name)
        (work / "Package.swift").write_text(MANIFEST, encoding="utf-8")
        shutil.copytree(ROOT / "Sources/LumiereCore", work / "Sources/LumiereCore")
        for group, files in SELECTION.items():
            dest = work / group
            dest.mkdir(parents=True)
            for relative in files:
                shutil.copyfile(ROOT / group / relative, dest / Path(relative).name)
        private = work / "local"
        for component in ("home", "cache", "security", "configuration"):
            (private / component).mkdir(parents=True)
        env = os.environ.copy()
        env.update(HOME=str(private / "home"), XDG_CACHE_HOME=str(private / "cache"),
                   CLANG_MODULE_CACHE_PATH=str(private / "cache/clang"),
                   SWIFTPM_MODULECACHE_OVERRIDE=str(private / "cache/swift"))
        return subprocess.run([args.swift, "test", "--package-path", str(work),
                               "--cache-path", str(private / "cache/spm"), "--security-path", str(private / "security"),
                               "--config-path", str(private / "configuration"), "--jobs", "2"], env=env).returncode

if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
