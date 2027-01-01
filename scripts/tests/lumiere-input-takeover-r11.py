"""Portable stand-ins test hook lifetime and classification, never a desktop."""
from pathlib import Path
import tempfile, subprocess, shutil
root = Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory() as tmp:
    base=Path(tmp); (base/"winsqlite").mkdir()
    for header in ["windows.h","winsqlite/winsqlite3.h"]:
        (base/header).write_text("// Synthetic types provided by the test translation unit.\n")
    compiler = shutil.which("g++") or shutil.which("clang++")
    if not compiler:
        raise SystemExit("Portable C++17 compiler required")
    fixture = root/"Tests/Fixtures/r11_input_hooks_synthetic.cpp"
    exe=base/"input-takeover"
    subprocess.run([compiler,"-std=c++17","-pthread","-Wall","-Wextra","-Werror",
                    "-I"+str(base),"-I"+str(root/"Sources/CWinNative/include"),str(fixture),"-o",str(exe)],check=True)
    subprocess.run([str(exe)],check=True,timeout=15)

# Optional: run the Swift Testing cases with the real gate and hub isolated,
# a fake ABI and no OS hooks. This does not compile the Windows driver.
import os, sys, textwrap
if "--swift" in sys.argv:
    swift = shutil.which("swift")
    if not swift:
        raise SystemExit("swift (6.4+) required on PATH for --swift")
    with tempfile.TemporaryDirectory() as tmp:
        base=Path(tmp); src=base/"Sources/LumiereWindows"; tests=base/"Tests/Checks"
        src.mkdir(parents=True); tests.mkdir(parents=True)
        (base/"Package.swift").write_text('// swift-tools-version: 6.4\nimport PackageDescription\n'
            'let package = Package(name: "Takeover", targets: [.target(name: "LumiereWindows"), '
            '.testTarget(name: "Checks", dependencies: ["LumiereWindows"])])\n')
        directory=root/"Sources/LumiereWindows"
        hub=(directory/"WindowsInputDriver.swift").read_text().split("/// Input injection on Windows via")[0]
        for module in ["WinSDK","LumiereCore","LumierePlatform","CWinNative"]:
            hub=hub.replace("import "+module+"\n","")
        (src/"Hub.swift").write_text(hub)
        gate=(directory/"WindowsTrainingAdmission.swift").read_text()
        # Presentation is intentionally outside this verification.
        gate=gate.split("public enum WindowsTrainingPresentation")[0]+"\npublic actor WindowsLazySessionSlot"+gate.split("public actor WindowsLazySessionSlot")[1]
        (src/"Gate.swift").write_text(gate.replace("import LumiereCore\n","").replace("import LumiereRuntime\n",""))
        shutil.copy(directory/"WindowsExplicitActivationTicket.swift",src)
        shutil.copy(directory/"WindowsSnapshotReadLane.swift",src)
        shutil.copy(directory/"WindowsTypedActionLifetime.swift",src)
        # Admission now uses the real portable latency control contract. Copy the
        # original source rather than stubbing its public result or protocol.
        shutil.copy(root/"Sources/LumiereRuntime/Loop/SessionLatencyWindow.swift",src)
        (src/"FakeABI.swift").write_text(textwrap.dedent("""
            import Foundation
            struct Point: Sendable { let x,y: Double }
            enum UserInputEvent: Sendable { case escapePressed(Date), mouseMoved, mouseClicked, keyPressed }
            enum InputDispatchRefusal: Error, Equatable { case hostUnavailable }
            typealias lumiere_win_input_callback = @convention(c) (Int32, Double, Double, Int64, UnsafeMutableRawPointer?) -> Void
            func lumiere_win_hooks_start(_ tag: UInt, _ cb: lumiere_win_input_callback, _ ctx: UnsafeMutableRawPointer) -> UnsafeMutableRawPointer? { fatalError("no Windows available") }
            func lumiere_win_hooks_is_live(_ h: UnsafeMutableRawPointer) -> Int32 { fatalError("no Windows available") }
            func lumiere_win_hooks_stop(_ h: UnsafeMutableRawPointer) { fatalError("no Windows available") }
        """))
        for name in ["WindowsInputTakeoverTests.swift","WindowsQueuedStopTests.swift","WindowsKnownFolderReadAdmissionTests.swift","WindowsTypedActionLifetimeTests.swift"]:
            (tests/name).write_text((root/"Tests/LumiereWindowsTests"/name).read_text().replace("import LumierePlatform\n",""))
        env = dict(os.environ, HOME=tmp, XDG_CACHE_HOME=str(base/"cache"),
                   CLANG_MODULE_CACHE_PATH=str(base/"modules"), SWIFTPM_MODULECACHE_OVERRIDE=str(base/"modules"))
        subprocess.run([swift,"test","--cache-path",str(base/"cache"),"--config-path",str(base/"config"),
                        "--security-path",str(base/"security"),"--disable-xctest","--enable-swift-testing","-j","2"],
                       cwd=base,env=env,check=True)
