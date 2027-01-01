#!/usr/bin/env python3
"""Compare in-place row conversion with exact R11-R source and an independent pixel oracle on Linux."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[2]
SCREEN = "Sources/LumiereWindows/WindowsScreenSource.swift"
R11_RAW_SHA256 = "c4dba77fafe2af23f44a1dcbe31da1c154ddb05ae179730255054407c3030e35"


def reference(path):
    if path.is_dir():
        data = (path / SCREEN).read_bytes()
    else:
        with zipfile.ZipFile(path) as archive:
            members = [x for x in archive.infolist() if x.filename == SCREEN or x.filename.endswith("/"+SCREEN)]
            if len(members) != 1 or members[0].file_size > 100_000:
                raise ValueError("No unique R11 source member within the known bound")
            data = archive.read(members[0])
    if hashlib.sha256(data).hexdigest() != R11_RAW_SHA256:
        raise ValueError("Expected the original byte-exact R11-R WindowsScreenSource.swift")
    source = data.decode().replace("\r\n","\n")
    at = source.index("        // GetDIBits returns BGRA rows bottom-up")
    return source[source.index("        var rgba = ",at):source.index("        return RawCapture(",at)]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", type=Path, required=True, help="Verified R11-R archive or root directory")
    parser.add_argument("--swiftc", default="swiftc")
    parser.add_argument("--root", type=Path, default=ROOT)
    parser.add_argument("--candidate-source", type=Path, help="Substitute only the module under experiment, in the lab")
    parser.add_argument("--driver", type=Path)
    opt = parser.parse_args()
    root = opt.root.resolve()
    candidate = (opt.candidate_source or root/"Sources/LumiereWindows/WindowsGDIRowConversion.swift").resolve()
    driver = (opt.driver or root/"scripts/tests/fixtures/lumiere-gdi-rows-r12.swift.in").read_text()
    if driver.count("// INJECT_R11_ROWCOPY") != 1:
        raise ValueError("Fixture source changed")
    production = (root/SCREEN).read_text()
    raw = production.split("    private func captureRawRect(", 1)[1].split("    /// Draws the system cursor", 1)[0]
    guard_start = raw.index("        guard WindowsGDIRowConversion.makeTopDownOpaqueRGBA(")
    # The R12 fenced renderer checks caller lifetime between conversion and
    # RawCapture publication. Extract exactly the conversion guard, not that
    # surrounding worker-specific check, for the pure byte fixture.
    guard_end = raw.index("        }\n", guard_start) + len("        }\n")
    guard = raw[guard_start:guard_end]
    pos = 0
    for term in ["var rgba = try WindowsCaptureLifetime.renderAndRead(", "PrintWindow(",
                 "info.bmiHeader.biHeight = Int32(height)", "info.bmiHeader.biBitCount = 32",
                 "info.bmiHeader.biCompression = DWORD(BI_RGB)", "var bgra = [UInt8](repeating: 0",
                 "GetDIBits(", "guard lines == UINT(height)", "return bgra",
                 "guard WindowsGDIRowConversion.makeTopDownOpaqueRGBA(&rgba, width: width, height: height)",
                 "throw WindowsCaptureGate.unavailable", "return RawCapture(", "rgba: rgba"]:
        pos = raw.index(term, pos) + len(term)
    if "var rgba = [UInt8](repeating: 0" in raw or "sourceRow = height - 1 - row" in raw:
        raise ValueError("Redundant full image conversion buffer reappeared")
    driver = driver.replace("// INJECT_PRODUCTION_GUARD", guard)
    old = reference(opt.baseline)
    swift = Path(shutil.which(str(opt.swiftc)) or str(opt.swiftc)).absolute()
    with tempfile.TemporaryDirectory(prefix="lumiere-gdi-rows-r12-") as temp:
        t = Path(temp)
        env = os.environ.copy()
        env.update(HOME=str(t), XDG_CACHE_HOME=str(t / "cache"), CLANG_MODULE_CACHE_PATH=str(t/"clang-cache"),
                   LD_LIBRARY_PATH=str(t)+os.pathsep+env.get("LD_LIBRARY_PATH",""))
        (t/"main.swift").write_text(driver.replace("// INJECT_R11_ROWCOPY",old))
        common = [str(swift),"-O","-swift-version","6","-module-cache-path",str(t/"module-cache")]
        def run(*args, output=False):
            return subprocess.run([str(x) for x in args],cwd=t,env=env,check=True,
                                  text=True,stdout=subprocess.PIPE if output else None)
        run(*common,"-emit-library","-emit-module","-module-name","LumiereCore","-emit-module-path",
            t/"LumiereCore.swiftmodule","-o",t/"libLumiereCore.so",root/"Sources/LumiereCore/Model/Geometry.swift")
        run(*common,"-I",t,"-L",t,"-lLumiereCore",candidate,root/"Sources/LumiereWindows/WindowsPixelPrivacy.swift",
            root/"Sources/LumiereWindows/PNGEncoder.swift",root/"Sources/LumiereWindows/WindowsCaptureLifetime.swift",t/"main.swift","-o",t/"fixture")
        report = json.loads(run(t/"fixture",output=True).stdout)
        report["baseline_screen_source_sha256"] = R11_RAW_SHA256
        report["candidate_module_sha256"] = hashlib.sha256(candidate.read_bytes()).hexdigest()
        report["swift"] = run(swift,"--version",output=True).stdout.strip()
        print(json.dumps(report,indent=2,sort_keys=True))


if __name__ == "__main__":
    main()
