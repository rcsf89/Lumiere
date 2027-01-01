#!/usr/bin/env python3
"""Compile actual portable media policy, native helper, and C/Swift receipt ABI.

Usage: python3 scripts/tests/lumiere-media-slider-r11.py PATH_TO_SWIFTC
The standalone fixture extracts the exact Core and Platform types used by the
production policy, not synthetic substitutes, and uses no previous build.
The native fixture exercises the actual pure policy header. The ABI check
imports the actual public header; no native Windows COM call is linked or run.
"""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[2]
if len(sys.argv) != 2:
    raise SystemExit(__doc__)
swiftc = shutil.which(sys.argv[1]) or str(Path(sys.argv[1]).absolute())
cxx = shutil.which("g++") or shutil.which("clang++")
cc = shutil.which("cc") or shutil.which("clang") or shutil.which("gcc")
if not cxx or not cc:
    raise SystemExit("Portable C11 and C++17 compilers required")


def run(args, **options):
    subprocess.run(args, check=True, timeout=90, **options)


def declaration(source, name, kind="struct"):
    start = source.index("public " + kind + " " + name + ":")
    end = source.index("\n}", start) + len("\n}")
    return source[start:end]


def local_source(path):
    # Only module import lines are omitted. All tested production/fixture logic
    # remains unchanged; the actual declarations are in the same tiny module.
    return "\n".join(line for line in path.read_text().splitlines()
                     if line not in {"import LumiereCore", "import LumierePlatform"}) + "\n"


with tempfile.TemporaryDirectory(prefix="lumiere-r11-media-slider-") as temporary:
    folder = Path(temporary)
    native = root / "Sources/CWinUIA"
    header = native / "include/lumiere_uia.h"
    run([cxx, "-std=c++17", "-Wall", "-Wextra", "-Werror", "-I", str(native),
         "-I", str(header.parent), str(root / "Tests/Fixtures/r11_media_slider_receipt.cpp"),
         "-o", str(folder / "native")])
    run([str(folder / "native")])
    bridge = (native / "uia.cpp").read_text()
    runtime_id_start = bridge.index("// Typed cache-bound receipts need")
    runtime_id_end = bridge.index("// Private checkbox state only.", runtime_id_start)
    (folder / "exact_runtime_id.inc").write_text(bridge[runtime_id_start:runtime_id_end])
    run([cxx, "-std=c++17", "-Wall", "-Wextra", "-Werror", "-I", str(folder),
         str(root / "Tests/Fixtures/r11_exact_runtime_id_synthetic.cpp"), "-o", str(folder / "runtime-id")])
    run([str(folder / "runtime-id")])
    # Compile the actual media native exports and shared scoped proof helpers
    # against the same fake COM infrastructure as the checkbox fixture. Unlike
    # the checkbox-only harness, this extraction intentionally includes media.
    chunks = [
        bridge[bridge.index("template <typename T>\nstruct ComPtr"):bridge.index("// Swift calls in from arbitrary cooperative threads")],
        bridge[bridge.index("class ElementHandleCache {"):bridge.index("// Names must match the SDK constants")],
        bridge[bridge.index("bool explicitBooleanProperty("):bridge.index("bool cachedInt(", bridge.index("bool explicitBooleanProperty("))],
        bridge[bridge.index("template <class Dispatch>\nint checkedMutation"):bridge.index("// Private checkbox state only.")],
        bridge[bridge.index("// Private checkbox state only."):bridge.index('} // namespace\n\nextern "C" {', bridge.index("// Private checkbox state only."))],
        bridge[bridge.index("int lumiere_uia_checkbox_state("):bridge.index("int lumiere_uia_perform(const char* runtime_id")],
    ]
    (folder / "production.inc").write_text("\n".join(chunks))
    run([cxx, "-std=c++17", "-Wall", "-Wextra", "-Werror", "-DLUMIERE_TEST_MEDIA",
         "-I", str(folder), "-I", str(header.parent), str(root / "Tests/Fixtures/r11_checkbox_synthetic.cpp"),
         "-o", str(folder / "media-com")])
    run([str(folder / "media-com")])
    run([cc, "-std=c11", "-I", str(header.parent), "-x", "c", "-fsyntax-only", "-"],
        input=b'#include "lumiere_uia.h"\n')
    core = (root / "Sources/LumiereCore/Model/Geometry.swift").read_text()
    platform = (root / "Sources/LumierePlatform/ScreenAndAccessibility.swift").read_text()
    (folder / "Contract.swift").write_text("import Foundation\n" + "\n".join(
        declaration(core, name) for name in ("Point", "Size", "Rect", "ElementID", "WindowCaptureIdentity", "AppRef", "ScreenElement")
    ) + "\n" + declaration(core, "ElementRole", "enum") + "\n" + declaration(platform, "BoundMediaSliderState") + "\n")
    reader = (root / "Sources/LumiereWindows/WindowsAccessibilityReader.swift").read_text()
    identity_start = reader.index("    static func mediaIdentityInputs(")
    identity_end = reader.index("    private static func withNativeMediaIdentity", identity_start)
    (folder / "Identity.swift").write_text("import Foundation\nstruct ActualMediaIdentityInputs {\n" +
                                          reader[identity_start:identity_end] + "}\n")
    marshal_end = reader.index("    private static func mediaSliderIdentity", identity_end)
    marshal = reader[identity_end:marshal_end]
    (folder / "Policy.swift").write_text(local_source(root / "Sources/LumiereRuntime/Execution/BoundMediaProgressPolicy.swift"))
    # Compile the actual clock parser + existing local number normalizer, not
    # a duplicate parser, to prove adjacent overflow cases alongside the policy.
    resolver = (root / "Sources/LumiereRuntime/Execution/ScreenIntentResolver.swift").read_text()
    clock_start = resolver.index("    static func timePair(")
    clock_end = resolver.index("    /// The seconds a button named", clock_start)
    seconds_start = resolver.index("    private static func seconds(")
    seconds_end = resolver.index("    private enum SliderChoice", seconds_start)
    (folder / "Clock.swift").write_text("import Foundation\nstruct ActualMediaClock {\n" +
                                        resolver[clock_start:clock_end] + resolver[seconds_start:seconds_end] + "}\n")
    (folder / "Normalizer.swift").write_text((root / "Sources/LumiereCore/FastPath/Normalizer.swift").read_text())
    (folder / "Fixture.swift").write_text(local_source(root / "Tests/Fixtures/r11_media_slider_policy.swift"))
    flags = [swiftc, "-swift-version", "6", "-module-cache-path", str(folder / "modules")]
    run(flags + ["-parse-as-library", str(folder / "Contract.swift"), str(folder / "Policy.swift"),
                 str(folder / "Identity.swift"), str(folder / "Clock.swift"), str(folder / "Normalizer.swift"),
                 str(folder / "Fixture.swift"), "-o", str(folder / "policy")])
    run([str(folder / "policy")])

    escaped_header = str(header).replace("\\", "\\\\").replace('"', '\\"')
    (folder / "module.modulemap").write_text(f'module CWinUIA {{ header "{escaped_header}" export * }}\n')
    # The fixture checks the actual C-imported struct layout field types and
    # both function/callback signatures. It never links or executes COM.
    (folder / "ABI.swift").write_text('''import CWinUIA
private final class Reader {
''' + marshal + '''    private static let checkMutation: lumiere_uia_mutation_check = { _ in 1 }
    private final class Deadline {
        let reader: Reader
        let deadline: ContinuousClock.Instant
        init(_ reader: Reader) { self.reader = reader; self.deadline = ContinuousClock.now + .seconds(1) }
    }
    private static let checkMediaMutation: @convention(c) (UnsafeMutableRawPointer?) -> Int32 = { raw in
        guard let raw else { return 0 }
        let context = Unmanaged<Deadline>.fromOpaque(raw).takeUnretainedValue()
        guard ContinuousClock.now < context.deadline,
              Reader.checkMutation(Unmanaged.passUnretained(context.reader).toOpaque()) != 0,
              ContinuousClock.now < context.deadline else { return 0 }
        return 1
    }
    func read(id: String, token: Int, pid: Int32) -> Int32 {
        var raw = lumiere_uia_media_slider_reading()
        let fields = (name: Array("Seek".utf16), help: Array("".utf16), compareHelp: Int32(0))
        let status = Self.withNativeMediaIdentity(fields) { identity in
            lumiere_uia_media_slider_read(id, UInt(bitPattern: token), pid, identity, &raw)
        }
        raw.value = 60; raw.minimum = 0; raw.maximum = 300; raw.small_change = 5
        raw.left = 1; raw.top = 2; raw.right = 3; raw.bottom = 4; raw.handle_generation = 1
        let admission = Deadline(self)
        return status + withExtendedLifetime(admission) {
            Self.withNativeMediaIdentity(fields) { identity in
                withUnsafePointer(to: &raw) { before in
                    lumiere_uia_media_slider_step_checked(id, UInt(bitPattern: token), pid, identity, before, 1, 65, 70,
                        Self.checkMediaMutation, Unmanaged.passUnretained(admission).toOpaque())
                }
            }
        }
    }
}
''')
    run(flags + ["-typecheck", "-I", str(folder), str(folder / "ABI.swift")])
    print("Media slider C11 header and Swift Clang ABI typecheck passed (no Windows COM link)")
