#!/usr/bin/env python3
"""Compile/run the actual synthetic vision diagnostic and its Swift tests offline.
No Windows, provider, mouse, microphone or user profile is required.
"""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[2]
FILES = {
    "Sources/LumiereCore/Model/Geometry.swift": "Sources/LumiereCore",
    "Sources/LumiereRuntime/Planner/PlannerScreenImage.swift": "Sources/LumiereRuntime",
    "Sources/LumiereRuntime/Planner/SyntheticVisionQA.swift": "Sources/LumiereRuntime",
    "Tests/LumiereRuntimeTests/Planner/SyntheticVisionQATests.swift": "Tests/LumiereRuntimeTests",
    "Sources/lumiere-win/SyntheticVisionQACommand.swift": "Sources/GroundingCLI",
}

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--swift", default=shutil.which("swift"))
    parser.add_argument("--temporary-root", type=Path)
    opt = parser.parse_args()
    if not opt.swift:
        parser.error("Pass --swift /path/to/swift")
    swift = Path(opt.swift).absolute()
    with TemporaryDirectory(prefix="r11-grounding-fixture-", dir=opt.temporary_root) as tmp:
        d = Path(tmp).resolve()
        for source, target in FILES.items():
            output = d / target / Path(source).name
            output.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / source, output)
        (d / "Package.swift").write_text(
            '// swift-tools-version: 6.0\nimport PackageDescription\n'
            'let package = Package(name:"GroundingFixtures", targets:['
            '.target(name:"LumiereCore"),.target(name:"LumiereRuntime",dependencies:["LumiereCore"]),'
            '.testTarget(name:"LumiereRuntimeTests",dependencies:["LumiereRuntime","LumiereCore"]),'
            '.executableTarget(name:"GroundingCLI",dependencies:["LumiereRuntime"])])\n', encoding="utf-8")
        # Only the Windows executable's tiny entry wrapper is substituted.
        (d / "Sources/GroundingCLI/main.swift").write_text(
            'import Foundation\nstruct CLIError: Error { let description: String }\n'
            'exit(Int32(try syntheticVisionQA(Array(CommandLine.arguments.dropFirst()))))\n', encoding="utf-8")
        e = os.environ.copy()
        e.update(HOME=str(d), XDG_CACHE_HOME=str(d / "cache"),
                 CLANG_MODULE_CACHE_PATH=str(d / "clang-cache"),
                 SWIFTPM_MODULECACHE_OVERRIDE=str(d / "module-cache"),
                 PATH=str(swift.parent) + os.pathsep + e["PATH"])
        args = ["--cache-path", str(d / "cache"), "--config-path", str(d / "config"),
                "--security-path", str(d / "security"), "--scratch-path", str(d / "scratch"), "-j", "2"]
        subprocess.run([str(swift), "test", *args], cwd=d, env=e, check=True)
        r = subprocess.run([str(swift), "run", *args, "GroundingCLI", "grounding"], cwd=d, env=e,
                           check=True, stdout=subprocess.PIPE, text=True)
        print(r.stdout.strip())
        report = json.loads(r.stdout)
        assert report["failed"] == 0 and report["passed"] == len(report["cases"]) == 20
        demo = subprocess.run([str(swift), "run", *args, "GroundingCLI", "demo"], cwd=d, env=e, check=True,
                              stdout=subprocess.PIPE, text=True)
        score = json.loads(demo.stdout)["synthetic-replies-not-model-results"]
        assert score["hits"] == 2 and score["expected"] == 3 and score["medianErrorPixels"] == 3
        print("CLI: 20/20 grounding cases; legacy demo preserved (2/3 intentional hits)")
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
