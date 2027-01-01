#!/usr/bin/env python3
"""Compile the real portable Core OCR-mask validation and synthetic tests.
No OCR engine, pixels, desktop, network service, model or account access.
"""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory

ROOT=Path(__file__).resolve().parents[2]

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--swift",default=shutil.which("swift"))
    parser.add_argument("--temporary-root",type=Path)
    opt=parser.parse_args()
    if not opt.swift:
        parser.error("Pass --swift /path/to/swift")
    swift=Path(opt.swift).absolute()
    with TemporaryDirectory(prefix="r11-ocr-mask-fixture-",dir=opt.temporary_root) as tmp:
        d=Path(tmp).resolve()
        shutil.copytree(ROOT/"Sources/LumiereCore",d/"Sources/LumiereCore")
        test=d/"Tests/LumiereCoreTests/OCRImageGeometryTests.swift"
        test.parent.mkdir(parents=True,exist_ok=True)
        shutil.copyfile(ROOT/"Tests/LumiereCoreTests/Safety/OCRImageGeometryTests.swift",test)
        (d/"Package.swift").write_text(
            '// swift-tools-version: 6.0\nimport PackageDescription\n'
            'let package = Package(name:"OCRFixtures", targets:['
            '.target(name:"LumiereCore"),.testTarget(name:"LumiereCoreTests",dependencies:["LumiereCore"])])\n',
            encoding="utf-8")
        env=os.environ.copy()
        env.update(HOME=str(d),XDG_CACHE_HOME=str(d/"cache"),CLANG_MODULE_CACHE_PATH=str(d/"clang-cache"),
                   SWIFTPM_MODULECACHE_OVERRIDE=str(d/"module-cache"),PATH=str(swift.parent)+os.pathsep+env["PATH"])
        args=[str(swift),"test","--cache-path",str(d/"cache"),"--config-path",str(d/"config"),
              "--security-path",str(d/"security"),"--scratch-path",str(d/"scratch"),"-j","2"]
        return subprocess.run(args,cwd=d,env=env,check=False).returncode
if __name__=="__main__":
    raise SystemExit(main())
