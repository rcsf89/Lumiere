#!/usr/bin/env python3
"""Run the actual portable Swift physical-pixel privacy geometry/tests, not Win32 calls.
No access to a desktop, network service, microphone or user profile is needed.
Requires a Swift 6+ toolchain. This is NOT a build of the Windows application.
"""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[2]
FILES = {
    "Sources/LumiereCore/Model/Geometry.swift": "Sources/LumiereCore",
    "Sources/LumiereWindows/WindowsPixelPrivacy.swift": "Sources/LumiereWindows",
    "Sources/LumiereWindows/WindowsCaptureLifetime.swift": "Sources/LumiereWindows",
    "Sources/LumiereWindows/WindowsCaptureGeometry.swift": "Sources/LumiereWindows",
    "Tests/LumiereWindowsTests/WindowsPixelPrivacyTests.swift": "Tests/LumiereWindowsTests",
}

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--swift", default=shutil.which("swift"))
    parser.add_argument("--temporary-root", type=Path)
    opt = parser.parse_args()
    if not opt.swift:
        parser.error("Pass --swift /path/to/swift")
    # Do not resolve the swift -> swift-driver symlink; invocation name selects driver mode.
    swift = Path(opt.swift).absolute()
    with TemporaryDirectory(prefix="r11-pixel-fixture-", dir=opt.temporary_root) as tmp:
        directory = Path(tmp).resolve()
        for source, target in FILES.items():
            output = directory / target / Path(source).name
            output.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / source, output)
        (directory / "Package.swift").write_text(
            '// swift-tools-version: 6.0\nimport PackageDescription\n'
            'let package = Package(name: "ScopedWatchFixtures", targets: ['
            '.target(name:"LumiereCore"),.target(name:"LumiereWindows",dependencies:["LumiereCore"]),'
            '.testTarget(name:"LumiereWindowsTests",dependencies:["LumiereWindows","LumiereCore"])])\n',
            encoding="utf-8")
        env = os.environ.copy()
        env.update(HOME=str(directory), XDG_CACHE_HOME=str(directory / "cache"),
                   CLANG_MODULE_CACHE_PATH=str(directory / "clang-cache"),
                   SWIFTPM_MODULECACHE_OVERRIDE=str(directory / "module-cache"),
                   PATH=str(swift.parent) + os.pathsep + env["PATH"])
        args = [str(swift), "test", "--cache-path", str(directory / "cache"),
                "--config-path", str(directory / "config"), "--security-path", str(directory / "security"),
                "--scratch-path", str(directory / "scratch"), "-j", "2"]
        return subprocess.run(args, cwd=directory, env=env, check=False).returncode

if __name__ == "__main__":
    raise SystemExit(main())
