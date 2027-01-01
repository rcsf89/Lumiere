"""Compile actual typed identity receipt readers against the C ABI and real portable modules.

Pass built LumiereCore/Platform products. The native/desktop/lease functions of
this Swift harness are inert synthetic fixtures; the C++ fake COM suite separately
exercises the actual native property/cache checks. No desktop or provider is used.
"""
import shutil, subprocess, sys, tempfile
from pathlib import Path
if len(sys.argv) != 2:
    raise SystemExit("Usage: lumiere-selected-identity-r11.py <portable build products>")
products = Path(sys.argv[1]).resolve()
root = Path(__file__).resolve().parents[2]
source = (root / "Sources/LumiereWindows/WindowsAccessibilityReader.swift").read_text()
guard = source[source.index("    static func verifyTypedMutationIdentity("):source.index("    private func authorizeMutation(")]
checkbox = source[source.index("    static func checkboxIdentityInputs("):source.index("    private func selectionKind(")]
selected = source[source.index("    static func selectedIdentityInputs("):source.index("    public func selectBoundItem(")]
whole = source[source.index("    static func wholeValueIdentityInputs("):source.index("    public func replaceBoundWholeValue(")]
swiftc, cc = shutil.which("swiftc"), shutil.which("clang") or shutil.which("cc")
if not swiftc or not cc:
    raise SystemExit("Swift and C compilers required")
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp)
    header = root / "Sources/CWinUIA/include/lumiere_uia.h"
    (path / "fixture.h").write_text(f'#include "{header}"\nvoid fixture_selected_mode(int32_t mode);\nint32_t fixture_selected_calls(void);\nint32_t fixture_selected_fence(void);\nvoid fixture_selected_expect_whole_unit(uint16_t unit);\nvoid fixture_selected_expect_checkbox_before(int32_t before);\n')
    (path / "module.modulemap").write_text('module CWinUIA { header "fixture.h" export * }\n')
    (path / "fixture.c").write_text(r'''
#include "fixture.h"
#include <assert.h>
#include <stdatomic.h>
#include <string.h>
static _Atomic int mode, calls, fence, whole_unit, checkbox_before;
void fixture_selected_mode(int32_t m) { atomic_store(&mode,m); atomic_store(&calls,0); atomic_store(&fence,m!=5); atomic_store(&whole_unit,'A'); atomic_store(&checkbox_before,0); }
void fixture_selected_expect_whole_unit(uint16_t unit) { atomic_store(&whole_unit,unit); }
void fixture_selected_expect_checkbox_before(int32_t before) { atomic_store(&checkbox_before,before); }
int32_t fixture_selected_calls(void) { return atomic_load(&calls); }
int32_t fixture_selected_fence(void) { return atomic_load(&fence); }
int lumiere_uia_checkbox_confirm_toggled(const char* id, uintptr_t window, int32_t pid, int before, uint64_t generation,
        const uint16_t* name, size_t name_length, int compare_help, const uint16_t* help, size_t help_length,
        lumiere_uia_checkbox_identity* identity) {
    (void)help;
    assert(strcmp(id,"checkbox")==0 && window==9 && pid==7 && before==atomic_load(&checkbox_before) && generation==20);
    assert(name_length==6 && name[0]=='C' && name[5]=='e' && compare_help==0 && help_length==0);
    assert(atomic_load(&fence)); atomic_fetch_add(&calls,1);
    if (atomic_load(&mode)==1) return -1;
    *identity = (lumiere_uia_checkbox_identity){10,10,110,35,0};
    if (atomic_load(&mode)==2) identity->subrole=2;
    if (atomic_load(&mode)==3) atomic_store(&fence,0);
    if (atomic_load(&mode)==4) identity->right=0;
    return 0;
}
int lumiere_uia_selection_confirm_selected(const char* id, uintptr_t window, int32_t pid, int kind,
        uint64_t generation, int32_t type, const uint16_t* name, size_t name_length,
        int compare_help, const uint16_t* help, size_t help_length,
        int compare_value, const uint16_t* value, size_t value_length, lumiere_uia_selected_identity* identity) {
    (void)name; (void)help;
    assert(strcmp(id,"cell")==0 && window==9 && pid==7 && kind==2 && generation==18 && type==16);
    assert(name_length==0 && compare_help==1 && help_length==0 && compare_value==1 && value_length==1 && value[0]=='A');
    assert(atomic_load(&fence)); atomic_fetch_add(&calls,1);
    if (atomic_load(&mode)==1) return -1;
    *identity = (lumiere_uia_selected_identity){10,10,110,35,1,0};
    if (atomic_load(&mode)==2) identity->raw_role=99;
    if (atomic_load(&mode)==3) atomic_store(&fence,0);
    if (atomic_load(&mode)==4) identity->right=0;
    return 0;
}
int lumiere_uia_whole_value_confirm_equal(const char* id, uintptr_t window, int32_t pid, int kind,
        uint64_t generation, int32_t type, const uint16_t* name, size_t name_length,
        int compare_help, const uint16_t* help, size_t help_length,
        const uint16_t* value, size_t value_length, lumiere_uia_whole_identity* identity) {
    (void)help;
    assert(strcmp(id,"field")==0 && window==9 && pid==7 && kind==0 && generation==19 && type==24);
    assert(name_length==5 && name[0]=='F' && name[4]=='d' && compare_help==0 && help_length==0 && value_length==1 && value[0]==atomic_load(&whole_unit));
    assert(atomic_load(&fence)); atomic_fetch_add(&calls,1);
    if (atomic_load(&mode)==1) return -1;
    *identity = (lumiere_uia_whole_identity){10,10,110,35,0,0};
    if (atomic_load(&mode)==2) identity->raw_role=1;
    if (atomic_load(&mode)==3) atomic_store(&fence,0);
    if (atomic_load(&mode)==4) identity->right=0;
    return 0;
}
''')
    subprocess.run([cc,"-std=c11","-Wall","-Wextra","-Werror","-c",str(path/"fixture.c"),"-o",str(path/"fixture.o")],check=True)
    (path / "Reader.swift").write_text('''import Foundation
import LumiereCore
import LumierePlatform
import CWinUIA
private enum SyntheticKind { case checkbox, selection, wholeValue }
enum WindowsInteractiveDesktop { static func isCurrent() -> Bool { true } }
func isExactForegroundWindow(_ window: WindowCaptureIdentity) -> Bool { window.token == 9 }
final class ReaderIdentity: @unchecked Sendable {
    private let pinReadLane = WindowsSnapshotReadLane()
    private func checkCheckboxScope(_ element: ScreenElement, within window: WindowCaptureIdentity) throws {}
    private func selectionKind(_ item: ScreenElement, within window: WindowCaptureIdentity) throws -> Int32 { 2 }
    private func wholeValueKind(_ field: ScreenElement, within window: WindowCaptureIdentity) throws -> Int32 { 0 }
    private func typedAdmissionFence(kind: SyntheticKind, element: ElementID, within window: WindowCaptureIdentity) throws -> @Sendable () -> Bool { { fixture_selected_fence() == 1 } }
'''+guard+"\n"+checkbox+"\n"+selected+"\n"+whole+"\n}\n")
    exe=path/"test"
    subprocess.run([swiftc,"-swift-version","6","-module-cache-path",str(path/"modules"),"-parse-as-library","-I",str(products),"-I",str(path),
        str(path/"Reader.swift"),str(root/"Sources/LumiereWindows/WindowsSnapshotReadLane.swift"),
        str(root/"Tests/Fixtures/r11_selected_identity.swift"),str(path/"fixture.o"),
        str(products/"libLumiereCore.a"),str(products/"libLumierePlatform.a"),"-o",str(exe)],check=True)
    subprocess.run([str(exe)],check=True,timeout=15)
