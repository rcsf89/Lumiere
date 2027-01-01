#!/usr/bin/env python3
"""Compile actual typed reader admission/callback and C ABI with synthetic desktop witnesses."""
from pathlib import Path
import argparse, os, shutil, subprocess, tempfile, zipfile

ROOT=Path(__file__).resolve().parents[2]
def section(path,start,end):
    s=(ROOT/path).read_text(encoding='utf-8');i=s.index(start);return s[i:s.index(end,i+len(start))]

def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--swiftc',type=Path,required=True);p.add_argument('--baseline-j',type=Path);a=p.parse_args();swift=a.swiftc.absolute()
    if a.baseline_j:
        route='Sources/LumiereRuntime/Execution/ActionExecutor.swift'
        begin='    private func moveVerifiedMedia(';end='    /// The place of the bar nearest'
        original=section(route,begin,end)
        anchor='        return try await withTypedReceiptAdmission(kind: .mediaSlider, element: bar, within: scope.identity) {\n'
        assert original.count(anchor)==1
        head,body=original.split(anchor,1)
        suffix='        }\n    }\n\n'
        assert body.endswith(suffix)
        inner=body[:-len(suffix)]
        restored=head+''.join(line[4:] if line.strip() else line for line in inner.splitlines(keepends=True))+'    }\n\n'
        with zipfile.ZipFile(a.baseline_j) as z:
            j=z.read(route).decode('utf-8').replace('\r\n','\n');start=j.index(begin)
            assert restored==j[start:j.index(end,start)],'Media route changed beyond wrapper'
            policy='Sources/LumiereRuntime/Execution/BoundMediaProgressPolicy.swift'
            assert z.read(policy)==(ROOT/policy).read_bytes(),'Media numerical policy changed'
        print('PASS exact J media body after removing single outer typed wrapper; numerical policy unchanged',flush=True)
    reader='Sources/LumiereWindows/WindowsAccessibilityReader.swift'
    admission=section(reader,'    private let typedActionLease:', '    // The native bridge borrows this receiver')
    final=section(reader,'    static func finalMutationPermitted(', '    private func checkedDispatch(')
    generic=section(reader,'    private static let checkMutation:', '    static func finalMutationPermitted(')
    media=section(reader,'    private final class MediaMutationDeadline {', '    public func stepBoundMediaSlider(')
    contract=section('Sources/LumierePlatform/ScreenAndAccessibility.swift','public enum BoundTypedActionKind:', 'public protocol WindowBoundCheckboxReader:')
    context=section('Sources/LumierePlatform/InputAndApplications.swift','public struct ActionWindowEvidence:', '/// Visual marks are presentation only:')
    lease=section('Sources/LumiereWindows/WindowsInputDriver.swift','final class WindowsInputActionLease:', '/// Broadcast genuine input only.')
    # Actual C ABI and exact Swift methods/types; the physical window/host/lease
    # witnesses below are stand-ins, not a WindSDK or UIA compile.
    with tempfile.TemporaryDirectory(prefix='r11-typed-bridge-') as name:
        d=Path(name);h=d/'include';h.mkdir();shutil.copy(ROOT/'Sources/CWinUIA/include/lumiere_uia.h',h)
        (h/'module.modulemap').write_text('module CWinUIA { header "lumiere_uia.h" export * }\n')
        shutil.copy(ROOT/'Sources/LumiereWindows/WindowsTypedActionLifetime.swift',d)
        stubs='''import Foundation
import CWinUIA
public struct ElementID: Equatable, Sendable { public let id: Int }
public struct WindowCaptureIdentity: Equatable, Sendable { public let pid: Int32; public let token: Int; public let frame: Int }
struct AppRef: Sendable { let pid: Int32 }
public struct ScreenElement: Sendable { let id: ElementID; let app: AppRef? }
enum InputDispatchRefusal: Error { case windowChanged, hostUnavailable }
enum WindowsInteractiveDesktop {
    static func isCurrent() -> Bool { true }
    static func requireCurrent() throws {}
}
struct FakeHost: Sendable {
    let checking: @Sendable () -> Void
    func validateActionWindow() throws {}
    func authorize(pointer: Bool) throws { checking() }
}
func isExactForegroundWindow(_ identity: WindowCaptureIdentity) -> Bool { identity.token > 0 }
'''
        wrapper='''
public final class WindowsAccessibilityReader: WindowBoundTypedActionAdmitting, @unchecked Sendable {
    private let requireWindowScopedSnapshots = true
    private let mutationAllowed: @Sendable () -> Bool = { true }
    private let inputHostPolicy: FakeHost
    private func isOwnWindow(pid: Int32) -> Bool { false }
'''+admission+generic+final+media+'''
    init(lease: (@Sendable () throws -> WindowsInputActionLease)?, host: FakeHost = FakeHost(checking: {})) {
        typedActionLease = lease; inputHostPolicy = host
    }
    func fakeDispatch(kind: BoundTypedActionKind, element: ElementID, within window: WindowCaptureIdentity,
                      deadline: ContinuousClock.Instant = .now + .seconds(2),
                      beforeCheck: () -> Void, dispatch: () -> Int32) throws -> Int32 {
        let fence = try typedAdmissionFence(kind: kind, element: element, within: window)
        if kind == .mediaSlider {
            return checkedMediaDispatch(fence: fence, deadline: deadline) { raw in
                beforeCheck()
                guard Self.checkMediaMutation(raw) != 0 else { return 4 }
                return dispatch()
            }
        }
        return checkedTypedDispatch(fence: fence) { raw in
            beforeCheck() // held synthetic provider resolution before the native callback
            guard Self.checkTypedMutation(raw) != 0 else { return 4 }
            return dispatch()
        }
    }
}
'''
        checks='''
final class FakeGate: @unchecked Sendable {
    private let lock = NSLock(); private var valid = true; private var releases = 0; private var sent = 0
    func revoke() { lock.withLock { valid = false } }
    func lease() -> WindowsInputActionLease { WindowsInputActionLease(check: { [self] in
        guard lock.withLock({ valid }) else { throw CancellationError() }
    }, release: { [self] in lock.withLock { releases += 1 } }) }
    func dispatched() -> Int32 { lock.withLock { sent += 1 }; return 0 }
    var counters: (Int, Int) { lock.withLock { (releases,sent) } }
}
@main enum Fixture {
    static func main() async throws {
        let window = WindowCaptureIdentity(pid: 8, token: 9, frame: 3), root = ElementID(id: 1)
        let item = ScreenElement(id: ElementID(id: 2), app: AppRef(pid: 8))
        let evidence = ActionWindowEvidence(identity: window, rootElement: root)
        for kind in [BoundTypedActionKind.checkbox,.selection,.wholeValue,.mediaSlider] {
            let valid = FakeGate(), reader = WindowsAccessibilityReader(lease: { valid.lease() })
            let other = WindowsAccessibilityReader(lease: { valid.lease() })
            let admitting: any WindowBoundTypedActionAdmitting = reader
            do { let _ = try reader.typedAdmissionFence(kind: kind, element: item.id, within: window); fatalError("unscoped") }
            catch InputDispatchRefusal.windowChanged {}
            let late = try await ActionWindowContext.$current.withValue(evidence) {
                try await admitting.withTypedActionAdmission(kind: kind, element: item, within: window) {
                    let fence = try reader.typedAdmissionFence(kind: kind, element: item.id, within: window)
                    precondition(fence())
                    do { _ = try await reader.withTypedActionAdmission(kind: kind, element: item, within: window) { 0 }; fatalError("nested scope") }
                    catch InputDispatchRefusal.windowChanged {}
                    for altered in [ElementID(id: 7), ElementID(id: 8)] {
                        do { let _ = try reader.typedAdmissionFence(kind: kind, element: altered, within: window); fatalError("target reuse") }
                        catch InputDispatchRefusal.windowChanged {}
                    }
                    do { let _ = try other.typedAdmissionFence(kind: kind, element: item.id, within: window); fatalError("reader reuse") }
                    catch InputDispatchRefusal.windowChanged {}
                    let wrongKind: BoundTypedActionKind = kind == .checkbox ? .selection : .checkbox
                    do { let _ = try reader.typedAdmissionFence(kind: wrongKind, element: item.id, within: window); fatalError("route reuse") }
                    catch InputDispatchRefusal.windowChanged {}
                    let changed = WindowCaptureIdentity(pid: 8, token: 9, frame: 4)
                    do { let _ = try reader.typedAdmissionFence(kind: kind, element: item.id, within: changed); fatalError("window reuse") }
                    catch InputDispatchRefusal.windowChanged {}
                    let status = try reader.fakeDispatch(kind: kind, element: item.id, within: window, beforeCheck: {}, dispatch: { valid.dispatched() })
                    precondition(status == 0)
                    return fence
                }
            }
            precondition(!late() && valid.counters == (1,1))
            let before = FakeGate(), blocked = WindowsAccessibilityReader(lease: { before.lease() })
            let status = try await ActionWindowContext.$current.withValue(evidence) {
                try await blocked.withTypedActionAdmission(kind: kind, element: item, within: window) {
                    try blocked.fakeDispatch(kind: kind, element: item.id, within: window, beforeCheck: { before.revoke() }, dispatch: { before.dispatched() })
                }
            }
            precondition(status == 4 && before.counters == (1,0))
            let after = FakeGate(), uncertain = WindowsAccessibilityReader(lease: { after.lease() })
            let unknown = try await ActionWindowContext.$current.withValue(evidence) {
                try await uncertain.withTypedActionAdmission(kind: kind, element: item, within: window) {
                    try uncertain.fakeDispatch(kind: kind, element: item.id, within: window, beforeCheck: {}, dispatch: {
                        let result = after.dispatched(); after.revoke(); return result
                    })
                }
            }
            precondition(unknown == 3 && after.counters == (1,1))
            let duringHost = FakeGate(), host = WindowsAccessibilityReader(lease: { duringHost.lease() }, host: FakeHost(checking: { duringHost.revoke() }))
            let refused = try await ActionWindowContext.$current.withValue(evidence) {
                try await host.withTypedActionAdmission(kind: kind, element: item, within: window) {
                    try host.fakeDispatch(kind: kind, element: item.id, within: window, beforeCheck: {}, dispatch: { duringHost.dispatched() })
                }
            }
            precondition(refused == 4 && duringHost.counters == (1,0))
        }
        // The entire existing bounded sequence uses the same original scope.
        // After one confirmed step, takeover cannot obtain a fresh lease for step 2.
        let steps = FakeGate(), slider = WindowsAccessibilityReader(lease: { steps.lease() })
        do { _ = try await ActionWindowContext.$current.withValue(evidence) {
            try await slider.withTypedActionAdmission(kind: .mediaSlider, element: item, within: window) {
                let first = try slider.fakeDispatch(kind: .mediaSlider, element: item.id, within: window, beforeCheck: {}, dispatch: { steps.dispatched() })
                precondition(first == 0)
                steps.revoke()
                return try slider.fakeDispatch(kind: .mediaSlider, element: item.id, within: window, beforeCheck: {}, dispatch: { steps.dispatched() })
            }
        }; fatalError("second step") } catch is CancellationError {}
        precondition(steps.counters == (1,1))
        // Existing deadline still rejects before native dispatch; a late S_OK
        // after the callback is unknown, never another advance or inverse.
        let expired = FakeGate(), noStep = WindowsAccessibilityReader(lease: { expired.lease() })
        let pre = try await ActionWindowContext.$current.withValue(evidence) {
            try await noStep.withTypedActionAdmission(kind: .mediaSlider, element: item, within: window) {
                try noStep.fakeDispatch(kind: .mediaSlider, element: item.id, within: window,
                    deadline: .now - .milliseconds(1), beforeCheck: {}, dispatch: { expired.dispatched() })
            }
        }
        precondition(pre == 4 && expired.counters == (1,0))
        let overdue = FakeGate(), lateSlider = WindowsAccessibilityReader(lease: { overdue.lease() })
        let post = try await ActionWindowContext.$current.withValue(evidence) {
            try await lateSlider.withTypedActionAdmission(kind: .mediaSlider, element: item, within: window) {
                try lateSlider.fakeDispatch(kind: .mediaSlider, element: item.id, within: window,
                    deadline: .now + .seconds(1), beforeCheck: {}, dispatch: {
                        let result = overdue.dispatched(); Thread.sleep(forTimeInterval: 1.05); return result
                    })
            }
        }
        precondition(post == 3 && overdue.counters == (1,1))
        let missing = WindowsAccessibilityReader(lease: nil)
        do { _ = try await ActionWindowContext.$current.withValue(evidence) {
            try await missing.withTypedActionAdmission(kind: .checkbox, element: item, within: window) { 0 }
        }; fatalError("no provider") } catch InputDispatchRefusal.windowChanged {}
        print("PASS actual extracted scoped reader + imported native callback ABI: 4 typed routes, positive/absent scope, wrong key/reader/geometry, takeover before/during host and after dispatch; media shared revision and deadline checks")
    }
}
'''
        (d/'Fixture.swift').write_text(stubs+contract+context+lease+wrapper+checks)
        env=dict(os.environ, HOME=name, XDG_CACHE_HOME=str(d/'cache'),CLANG_MODULE_CACHE_PATH=str(d/'modules'))
        subprocess.run([str(swift),'-swift-version','6','-parse-as-library','-I',str(h),'-module-cache-path',str(d/'modules'),str(d/'Fixture.swift'),str(d/'WindowsTypedActionLifetime.swift'),'-o',str(d/'fixture')],cwd=d,env=env,check=True)
        subprocess.run([str(d/'fixture')],cwd=d,check=True,timeout=20)
if __name__=='__main__':main()
