"""Compile the production checkbox reading/mutation code and cache against fake COM/Win32.

This exercises only typed, cache-bound effect bookkeeping. Windows UIA isn't connected.
"""
import shutil, subprocess, tempfile
from pathlib import Path
root = Path(__file__).resolve().parents[2]
src = (root / "Sources/CWinUIA/uia.cpp").read_text()
chunks = [
    src[src.index("template <typename T>\nstruct ComPtr"):src.index("// Swift calls in from arbitrary cooperative threads")],
    src[src.index("class ElementHandleCache {"):src.index("// Names must match the SDK constants")],
    src[src.index("bool explicitBooleanProperty("):src.index("bool cachedInt(", src.index("bool explicitBooleanProperty("))],
    src[src.index("template <class Dispatch>\nint checkedMutation"):src.index("// Private checkbox state only.")],
    src[src.index("// Private checkbox state only."):src.index("} // namespace\n\nextern \"C\" {", src.index("// Private checkbox state only."))],
    # Media RangeValue is a separate typed receipt with its own native/ABI fixture.
    src[src.index("int lumiere_uia_checkbox_state("):src.index("// Scoped media slider receipt.")],
]
with tempfile.TemporaryDirectory() as tmp:
    folder = Path(tmp)
    (folder / "production.inc").write_text("\n".join(chunks))
    cxx = shutil.which("g++") or shutil.which("clang++")
    if not cxx:
        raise SystemExit("Portable C++17 compiler required")
    exe = folder / "test"
    subprocess.run([cxx, "-std=c++17", "-Wall", "-Wextra", "-Werror", "-I"+tmp,
                    str(root/"Tests/Fixtures/r11_checkbox_synthetic.cpp"), "-o", str(exe)], check=True)
    subprocess.run([str(exe)], check=True, timeout=15)

# A second, optional check compiles the actual decision helper extracted from
# ActionExecutor and the actual new receipt interface, then substitutes inert
# platform primitives. The full runtime regression is BoundCheckboxReceiptTests.
import os, sys
if "--swift" in sys.argv:
    swiftc = shutil.which("swiftc")
    if not swiftc:
        raise SystemExit("swiftc required on PATH")
    platform = (root / "Sources/LumierePlatform/ScreenAndAccessibility.swift").read_text()
    # The media state has real geometry and numeric contracts, not the lightweight
    # checkbox/selection/value fixture's synthetic platform. Exercise it separately.
    contract = platform[platform.index("public struct BoundCheckboxState:"):platform.index("/// Numeric state of the exact approved media slider")]
    runtime = (root/"Sources/LumiereRuntime/Execution/ActionExecutor.swift").read_text()
    method = runtime[runtime.index("    private func performWithCheckboxReceipt("):runtime.index("    private func clickElement(")]
    selection = runtime[runtime.index("    private func performSelectionReceipt("):runtime.index("    /// Only a native typed checkbox reader")]
    # J's optional admission wrapper invokes the exact old helper contract when
    # the fixture reader does not implement a native input lease. Include the
    # actual wrapper, not a local bypass. The conditional preserves replay of I.
    admission = ""
    if "    private func withTypedReceiptAdmission<" in runtime:
        start = runtime.index("    private func withTypedReceiptAdmission<")
        admission = runtime[start:runtime.index("    /// The action says set the WHOLE field", start)]
    whole = runtime[runtime.index("    private func performBoundWholeValue("):runtime.index("    private func performWithStateReceipt(")]

    with tempfile.TemporaryDirectory() as tmp:
        folder=Path(tmp)
        # Keep the actual helper private; the fixture provides one calling seam.
        (folder/"Production.swift").write_text("import Foundation\n"+contract+"\nstruct Harness {\n"
            "let accessibility: any AccessibilityReader\n"+admission+method+selection+whole+
            "func whole(_ desired:String, field:ScreenElement, tracker:StepMetadataTracker) async throws -> Bool? {try await performBoundWholeValue(desired,into:field,tracker:tracker)}\n"+
            "func selection(_ item: ScreenElement, tracker:StepMetadataTracker, fallback:Bool) async throws -> Bool? {try await performSelectionReceipt(on:item,tracker:tracker,allowUnsupported:fallback)}\n"+
            "func go(_ action: String, on element: ScreenElement) async throws {try await performWithCheckboxReceipt(action,on: element)}\n}\n")
        exe=folder/"test-swift"
        subprocess.run([swiftc,"-swift-version","6","-module-cache-path",str(folder/"modules"),
                        "-parse-as-library",str(root/"Tests/Fixtures/r11_checkbox_synthetic.swift"),str(folder/"Production.swift"),
                        "-o",str(exe)],check=True)
        subprocess.run([str(exe)],check=True,timeout=15)
