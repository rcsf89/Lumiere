"""Portable, inert R12 menu regressions. No desktop, app, shell input or network.

Builds production UIA C++ functions against fake COM; Swift compiles the actual
menu search engine and bounded reader/host ABI against small host stand-ins.
This does not qualify MSVC, WinSDK, real menu providers or physical consent.
"""
from pathlib import Path
import os, shutil, subprocess, tempfile
ROOT=Path(__file__).resolve().parents[2]
def section(text,start,end):
    a=text.index(start)
    return text[a:text.index(end,a+len(start))]
def tool(value):
    path=shutil.which(value)
    if not path: raise SystemExit(f"Required offline tool is missing: {value}")
    return path
def run(args, **kw):
    subprocess.run([str(x) for x in args],check=True,timeout=90,**kw)
def src(name): return (ROOT/name).read_text()
def main():
    cxx=tool(os.environ.get("CXX","clang++")); cc=tool(os.environ.get("CC","clang")); swift=tool(os.environ.get("SWIFTC","swiftc"))
    with tempfile.TemporaryDirectory(prefix="lumiere-menu-r12-") as tmp:
        tmp=Path(tmp)
        # Reuse the R11 cache/strict SAFEARRAY fixture. Copy production bodies,
        # not imitations. Fail if an anchor is missing.
        cpp=src("Sources/CWinUIA/uia.cpp")
        parts=[
            section(cpp,"template <typename T>\nstruct ComPtr","// Swift calls in from arbitrary cooperative threads"),
            section(cpp,"class ElementHandleCache {","// Names must match the SDK constants"),
            section(cpp,"bool explicitBooleanProperty(","bool cachedInt("),
            section(cpp,"template <class Dispatch>\nint checkedMutation","// Private checkbox state only."),
            section(cpp,"// Private checkbox state only.",'} // namespace\n\nextern "C" {'),
            section(cpp,"int lumiere_uia_checkbox_state(","// Scoped media slider receipt."),
        ]
        (tmp/"production.inc").write_text("\n".join(parts))
        run([cxx,"-std=c++17","-Wall","-Wextra","-Werror","-DLUMIERE_TEST_MENU","-I",tmp,ROOT/"Tests/Fixtures/r11_checkbox_synthetic.cpp","-o",tmp/"fake"])
        run([tmp/"fake"])
        hdr=ROOT/"Sources/CWinUIA/include"
        run([cc,"-std=c11","-Wall","-Wextra","-Werror","-x","c","-fsyntax-only","-I",hdr,"-"],
            input=b'#include "lumiere_uia.h"\n_Static_assert(sizeof(lumiere_uia_menu_child_binding)==24, "three UInt64 generations");\n')
        core=src("Sources/LumierePlatform/BoundMenuExpansion.swift").replace("import LumiereCore","")
        port=src("Sources/LumiereRuntime/Execution/ScreenIntentResolver.swift")
        menu=src("Sources/LumiereWindows/WindowsMenuCommand.swift")
        swiftProd=(section(port,"public enum MenuCommandOutcome:","/// Presses an item of an app")+
                   "struct WindowsMenuCommand {\n"+section(menu,"    public func pressMenuItem(","    /// Clamps timeout")+
                   section(menu,"    /// Diagnostic result of one closed-menu command lookup.","/// Live Windows UIA implementation"))
        (tmp/"Engine.swift").write_text("import Foundation\n"+core+"\n"+swiftProd)
        common=[swift,"-swift-version","6","-warnings-as-errors","-parse-as-library"]
        ticket=ROOT/"Sources/LumiereWindows/WindowsMenuDispatchTicket.swift"
        run(common+[ticket,tmp/"Engine.swift",ROOT/"Tests/Fixtures/r12_menu_search.swift","-o",tmp/"engine"])
        run([tmp/"engine"])
        # Type-check live Swift calls across the real C importer. OS symbols not
        # under test are inert stand-ins; the admission, lane and ticket are real.
        module=tmp/"abi";module.mkdir()
        (module/"module.modulemap").write_text('module CWinUIA { header "lumiere_uia.h" header "fixture.h" export * }\n')
        (module/"fixture.h").write_text('void menu_fixture_reset(int,int); int menu_fixture_reads(void); int menu_fixture_sends(void); int menu_fixture_bindings(void);\n')
        shutil.copyfile(hdr/"lumiere_uia.h",module/"lumiere_uia.h")
        reader=src("Sources/LumiereWindows/WindowsAccessibilityReader.swift"); p=src("Sources/LumierePlatform/ScreenAndAccessibility.swift")
        methods=(section(reader,"    private struct TypedScope:","    private final class TypedMutationContext")+
                 section(reader,"    static func finalMutationPermitted(","    private func checkedDispatch(")+
                 section(reader,"    /// Fixed monotonic total wait.","    private func checkCheckboxScope"))
        fields="""    let typedReaderIdentity = UUID()
    let requireWindowScopedSnapshots = true
    let inputHostPolicy = WindowsInputHostPolicy()
    let mutationAllowed: @Sendable () -> Bool = { true }
    let typedActionLease: (@Sendable () throws -> WindowsInputActionLease)? = { WindowsInputActionLease() }
    let pinReadLane: WindowsSnapshotReadLane
    init(lane: WindowsSnapshotReadLane = WindowsSnapshotReadLane()) { self.pinReadLane = lane }
    func isOwnWindow(pid: Int32) -> Bool { false }
"""
        probe="""
    func probeDeferred(menu: ScreenElement, window: WindowCaptureIdentity, gate: Latch, after: Bool,
                       until deadline: ContinuousClock.Instant) async -> Int32 {
        do {
            return try await withTypedActionAdmission(kind: .menuExpansion, element: menu, within: window) {
                let fence = try self.typedAdmissionFence(kind: .menuExpansion, element: menu.id, within: window)
                return await self.dispatchMenu(within: window, until: deadline, fence: fence) { raw in
                    defer { gate.finish() }
                    guard Self.checkMenuHost(raw) != 0 else { return 4 }
                    if !after { gate.park() }
                    guard Self.commitMenuDispatch(raw) != 0 else { return 4 }
                    if after { gate.park() }
                    gate.sent()
                    return 0
                }
            }
        } catch { return 4 }
    }
"""
        (tmp/"Bridge.swift").write_text("import Foundation\nimport CWinUIA\n"+core+section(p,"public enum BoundTypedActionKind:","public protocol WindowBoundCheckboxReader:")+"\npublic final class Bridge: WindowBoundVisibleMenuInvoking, WindowBoundMenuExpanding, @unchecked Sendable {\n"+fields+methods+probe+"\n}\n")
        liveMenu="\n".join(line for line in menu.splitlines() if not line.startswith("import "))
        (tmp/"LiveMenu.swift").write_text("import Foundation\n"+section(port,"public enum MenuCommandOutcome:","/// Resolves a screen command")+liveMenu+"\n")
        run([cc,"-std=c11","-Wall","-Wextra","-Werror","-I",module,"-c",ROOT/"Tests/Fixtures/r12_menu_adapter_abi.c","-o",tmp/"abi.o"])
        pfile=ROOT/"Sources/LumierePlatform/WindowBoundVisibleMenuInvoking.swift"
        (tmp/"VisiblePort.swift").write_text(pfile.read_text().replace("import LumiereCore",""))
        run(common+["-package-name","LumiereMenuFixture","-I",module,tmp/"Bridge.swift",tmp/"LiveMenu.swift",
                    ROOT/"Sources/LumiereCore/Model/LocalVisibleMenuPurpose.swift",ROOT/"Sources/LumiereCore/Safety/ShortcutHint.swift",
                    tmp/"VisiblePort.swift",ROOT/"Tests/Fixtures/r12_menu_bridge_typecheck.swift",
                    ROOT/"Tests/Fixtures/r12_menu_adapter_runtime.swift",ticket,ROOT/"Sources/LumiereWindows/WindowsTypedActionLifetime.swift",
                    ROOT/"Sources/LumiereWindows/WindowsSnapshotReadLane.swift",tmp/"abi.o","-o",tmp/"adapter"])
        run([tmp/"adapter"])
        print("R12: C11 ABI and live Swift menu bridge (Swift 6, warnings as errors, inert host) type-checked.")
if __name__=="__main__": main()
